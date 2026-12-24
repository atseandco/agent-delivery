#!/usr/bin/env bash
# Tests issue-areas.sh (issue #19): the code areas and the shared resources that an issue names, their check, and the
# pairs of issues that overlap. The product, its profile and its issues are invented, under mktemp -d. Nothing reaches GitHub.
#
#   bash plugins/agent-delivery/skills/fix-issue/issue-areas.test.sh   # from the repository root
set -u
HERE="$(cd "$(dirname "$(realpath "$0")")" && pwd)"
S="$HERE/issue-areas.sh"
W="$(mktemp -d)"; trap 'rm -rf "$W"' EXIT
pass=0; fail=0
ok() { if eval "$2"; then echo "PASS $1"; pass=$((pass+1)); else echo "FAIL $1"; sed 's/^/    /' "$W/out" "$W/err" 2> /dev/null | head -12; fail=$((fail+1)); fi; }
expect() { ok "$1 (exit $2, got $3)" "[ $2 = $3 ]"; }

P="$W/product"; git init -q -b main "$P"
( cd "$P" && mkdir -p .claude src/orders src/billing "src/web/[id]" db/scripts docs clients
  touch src/app.cs src/orders/{create,cancel,list}.cs src/billing/{pay,refund}.cs "src/web/[id]/page.tsx" db/scripts/0001_init.sql \
    docs/index.md docs/guide.md clients/orders.gen.ts lock.yaml )
cat > "$W/profile.json" <<'JSON'
{ "schema": "agent-profile/1", "repository": "acme/shop",
  "logins": { "agent": "a", "maintainer": "m" }, "decisions_index": "docs/index.md",
  "issues": { "convention": "docs/guide.md", "classification": "labels", "labels": [] },
  "protected_paths": [ { "class": 6, "patterns": [".claude/**"] } ],
  "verification": [ { "paths": ["**"], "commands": ["true"] } ],
  "run_bounds": { "attempts_per_issue": 3, "main_moved_free_stops_per_issue": 2, "minutes_per_run": 1, "minutes_per_codex_review": 1 },
  "shared_resources": [
    { "name": "migration-number", "what": "the next number of a script", "paths": ["db/scripts/**"] },
    { "name": "orders-client", "what": "the generated client", "paths": ["clients/*.gen.ts"] },
    { "name": "staging", "what": "the one test environment" } ] }
JSON
cp "$W/profile.json" "$P/.claude/agent-profile.json"
git -C "$P" add -A; git -C "$P" -c user.name=t -c user.email=t@example.invalid commit -q -m one

# A body whose Scope ends with the given lines
body() { printf '## Goal\nG.\n\n## Context\nC.\n\n## Scope\n- Something.\n%s\n\n## Out of scope\nO.\n\n## Done when\nD.\n\n## Proof\nP.\n' "$1"; }
lines() { printf -- '- Code areas (forecast): %s\n- Shared resources (forecast): %s' "$1" "$2"; }
# An issue of a file: number, body, its blockers' numbers, state
issue() { jq -n --argjson n "$1" --arg b "$2" --argjson w "${3:-[]}" --arg s "${4:-open}" \
  '{number: $n, title: "Issue \($n)", state: $s, repository: "acme/shop", body: $b, blocked_by: [$w[] | {repository: "acme/shop", number: ., state: "open"}]}'; }
file() { jq -s . > "$W/issues.json"; }
run() { local rc=0; ( cd "$P/src" && env -u AGENT_PROFILE bash "$S" "$@" ) > "$W/out" 2> "$W/err" || rc=$?; echo "$rc"; }
has() { grep -qF -- "$1" "$W/out"; }
one() { issue 1 "$(body "$1")" | file; run check "$W/issues.json"; }
good() { local rc; rc="$(one "$2")"; expect "valid: $1" 0 "$rc"; }
bad() { local rc; rc="$(one "$2")"; ok "refused: $1" "[ $rc = 8 ] && has '#1: ' && has \"$3\""; }

# 1. The form
good "a path, a glob, a new area"    "$(lines '`src/orders/create.cs`, `src/billing/*.cs`, `src/returns/**` (new)' none)"
good "the resource of an area"       "$(lines '`db/scripts/0002_x.sql` (new)' migration-number)"
good "several resources"             "$(lines '`src/orders/create.cs`' 'staging, orders-client')"
good "no file at all"                "$(lines none staging)"
good "a directory is what it holds"  "$(lines '`src/orders`, `src/billing/`' none)"
good "brackets are plain characters" "$(lines '`src/web/[id]/page.tsx`' none)"
good "lines that end with CR"        "$(lines '`src/orders/create.cs`' none | sed 's/$/\r/')"
bad "no resources line"   '- Code areas (forecast): `src/orders/create.cs`'          'no line \"- Shared resources (forecast): '
bad "no areas line"       '- Shared resources (forecast): none'                      'no line \"- Code areas (forecast): '
bad "an empty line"       "$(lines '' none)"                                         'Code areas (forecast)'
bad "an area without backquotes" "$(lines 'src/orders/create.cs' none)"              'written'
bad "the word forecast left out" "$(lines '`src/orders/create.cs`' none | sed 's/Code areas (forecast)/Code areas/')" 'written'
bad "a label in bold"     "$(lines '`src/orders/create.cs`' none | sed 's/- Code areas (forecast):/- **Code areas (forecast):**/')" 'written'
bad "a note after an area" "$(lines '`src/orders/create.cs` (maybe)' none)"          'written'
bad "none beside an area" "$(lines '`src/orders/create.cs`' 'none, staging')"        'none'
bad "a line twice"        "$(lines '`src/orders/create.cs`' none)"$'\n''- Code areas (forecast): none' 'twice'
bad "a line that goes on" "$(lines '`src/orders/create.cs`,'$'\n''  `src/billing/pay.cs`' none)" 'written'
bad "an absolute path"    "$(lines '`/src/orders/create.cs`' none)"                  'from the root'
bad "a path through .."   "$(lines '`src/../docs/index.md`' none)"                   'from the root'
bad "a glob that the profile does not have" "$(lines '`src/{orders,billing}/**`' none)" 'glob'
issue 1 "$(body 'x' | sed 's/^P\.$/- Code areas (forecast): none\n- Shared resources (forecast): none/')" | file
rc="$(run check "$W/issues.json")"; ok "refused: lines outside Scope" '[ "$rc" = 8 ] && has "outside ## Scope"'
issue 1 "$(body '```'$'\n'"$(lines '`src/orders/create.cs`' none)"$'\n''```')" | file
rc="$(run check "$W/issues.json")"; ok "lines in a code block are an example, not a statement" '[ "$rc" = 0 ] && has "unknown #1"'

# 2. The areas against the repository
bad "an area that covers most of the repository" "$(lines '`src/**`' none)"          'most of the repository'
bad "every file"                     "$(lines '`**`' none)"                           'most of the repository'
bad "a path that does not exist"     "$(lines '`src/orders/crate.cs`' none)"          'does not exist'
bad "a glob that finds nothing"      "$(lines '`src/returns/**`' none)"               'does not exist'
bad "an existing path said new"      "$(lines '`src/orders/create.cs` (new)' none)"   'exists already'
bad "an existing directory said new" "$(lines '`src/orders` (new)' none)"             'exists already'

# 3. The resources against the profile
bad "a resource that is not declared"          "$(lines '`src/orders/create.cs`' deploy-slot)" 'deploy-slot'
bad "a declared resource that an area covers"  "$(lines '`db/scripts/0001_init.sql`' none)"    'migration-number'
bad "the same, for a file that does not exist yet" "$(lines '`db/scripts/0002_x.sql` (new)' none)" 'migration-number'
bad "the same, through a directory"            "$(lines '`clients`' staging)"                  'orders-client'
jq '.shared_resources[2].paths = ["src/Registration.cs"]' "$W/profile.json" > "$P/.claude/agent-profile.json"
good "a resource that is a file, not there yet, is no directory" "$(lines '`src/**/*Refund*.cs` (new)' none)"
bad "a resource that is a file, not there yet, and is covered" "$(lines '`src/*.cs`' none)" 'staging'
jq 'del(.shared_resources)' "$W/profile.json" > "$P/.claude/agent-profile.json"
rc="$(one "$(lines '`db/scripts/0001_init.sql`' deploy-slot)")"
ok "without the key: the form and the areas alone, and it says so" '[ "$rc" = 0 ] && has "declares no shared resource"'
bad "without the key: a wrong area is refused all the same" "$(lines '`src/none.cs`' none)" 'does not exist'
bad "without the key: a wrong form is refused all the same" "$(lines '`src/orders/create.cs`' 'Two Words')" 'written'
jq '.shared_resources = []' "$W/profile.json" > "$P/.claude/agent-profile.json"
expect "an invalid profile" 3 "$(one "$(lines none none)")"
cp "$W/profile.json" "$P/.claude/agent-profile.json"

# 4. A breakdown of deliver-bp: a manifest, one body per issue, and the graph of an extension
B="$W/breakdown"; mkdir -p "$B"
jq -n '{bp: "BP-001", parent: {title: "P", labels: [], body: "parent.md"},
  features: [{key: "f", title: "F", labels: [], body: "f.md", covers: [], clients: []}, {key: "g", title: "G", labels: [], body: "f.md", covers: [], clients: [], blocked_by: ["f"]}],
  sub_issues: [{key: "one", title: "One", labels: [], body: "one.md", covers: [], blocked_by: []},
               {key: "two", title: "Two", labels: [], body: "two.md", covers: [], blocked_by: [184]}]}' > "$B/manifest.json"
body x > "$B/parent.md"; body x > "$B/f.md"
body "$(lines '`src/orders/**`' none)" > "$B/one.md"; body "$(lines '`src/orders/create.cs`' staging)" > "$B/two.md"
expect "breakdown: valid; the parent and the features need no line" 0 "$(run check "$B")"
body x > "$B/two.md"; rc="$(run check "$B")"
ok "breakdown: a new sub-issue without lines is refused" '[ "$rc" = 8 ] && has "two: " && ! has "one: no"'
rm "$B/two.md"; rc="$(run check "$B")"; ok "breakdown: a body that is not there" '[ "$rc" = 8 ] && has "two: " && has "two.md"'
body "$(lines '`src/orders/create.cs`' staging)" > "$B/two.md"
jq -n --argjson a "$(issue 7 "$(body x)")" --argjson b "$(issue 8 "$(body "$(lines 'bad' none)")")" '{parent: {number: 5}, features: [], sub_issues: [$a, $b]}' > "$B/graph.json"
jq '.parent = {number: 5, body: "parent.md"} | .existing = [{number: 7, covers: []}, {number: 8, covers: [], blocked_by: ["one"]}]' "$B/manifest.json" > "$W/m" && mv "$W/m" "$B/manifest.json"
rc="$(run check "$B")"
ok "extension: an issue that exists is unknown without its lines, and never refused" '[ "$rc" = 0 ] && has "unknown #7" && has "unknown #8"'
expect "no source" 2 "$(run check)"
expect "a source that is not there" 2 "$(run check "$W/none.json")"
echo '{"a": 1}' > "$W/x.json"; expect "a file that holds no issue" 2 "$(run check "$W/x.json")"
expect "two breakdowns" 2 "$(run conflicts "$B" "$B")"

# 5. Conflicts
A="$(body "$(lines '`src/orders/create.cs`, `docs/new.md` (new)' none)")"
G="$(body "$(lines '`src/orders/**`' none)")"
M1="$(body "$(lines '`db/scripts/0002_a.sql` (new)' migration-number)")"
M2="$(body "$(lines '`db/scripts/0002_b.sql` (new)' migration-number)")"
con() { file; run conflicts "$W/issues.json"; }
js() { ( cd "$P" && bash "$S" conflicts --json "$W/issues.json" ) 2> /dev/null | jq -r "$1"; }
rc="$( { issue 1 "$A"; issue 2 "$A"; } | con)"
ok "the same area: named, and not refused" '[ "$rc" = 0 ] && has "overlap: #1 and #2" && has "src/orders/create.cs" && has "docs/new.md"'
rc="$( { issue 1 "$A"; issue 2 "$G"; } | con)"
ok "an area within the glob of another" '[ "$rc" = 0 ] && has "overlap: #1 and #2" && has "src/orders/**" && has "1 file"'
ok "the form for a program" '[ "$(js "[.schema, .overlaps[0].a, .overlaps[0].b, .overlaps[0].areas[0].files, (.overlaps | length), (.unknown | length)] | join(\" \")")" = "issue-areas/1 #1 #2 1 1 0" ]'
{ issue 1 "$(body "$(lines '`src/returns/**` (new)' none)")"; issue 2 "$(body "$(lines '`src/returns/a/*.cs` (new)' none)")"; } | con > /dev/null
ok "two globs with no file yet" 'has "overlap: #1 and #2" && has "no file yet"'
{ issue 1 "$M1"; issue 2 "$M2"; } | con > /dev/null
ok "a resource, though the areas differ" 'has "overlap: #1 and #2" && has "resource: migration-number" && ! has "area:"'
{ issue 1 "$M1"; issue 2 "$G"; } | con > /dev/null
ok "nothing shared" 'has " 0 pair(s) overlap" && has "no overlap"'
{ issue 1 "$M1"; issue 2 "$M2" "[1]"; } | con > /dev/null
ok "one waits for the other" 'has " 0 pair(s) overlap"'
{ issue 1 "$M1"; issue 2 "$M2" "[3]"; issue 3 "$(body "$(lines none none)")" "[1]"; } | con > /dev/null
ok "one waits for the other through a third" 'has " 0 pair(s) overlap"'
{ issue 1 "$M1"; issue 2 "$M2" "[3]"; issue 3 "$(body x)" "[1]"; } | con > /dev/null
ok "through a third whose lines are unknown" 'has " 0 pair(s) overlap" && has "unknown #3"'
{ issue 1 "$M1"; issue 2 "$M2" "[3]"; issue 3 "$(body x)" "[1]" closed; } | con > /dev/null
ok "a closed blocker holds nothing back" 'has "overlap: #1 and #2"'
{ issue 1 "$M1"; issue 2 "$M2" "[]" closed; } | con > /dev/null
ok "a closed issue is left out, and it is said" 'has " 0 pair(s) overlap" && has "closed, left out: #2"'
{ issue 1 "$M1"; issue 2 "$(body x)"; } | con > /dev/null
ok "an issue without lines is unknown, never without conflict" 'has "unknown #2" && ! has "no overlap" && [ "$(js "[.unknown[].id] | join(\" \")")" = "#2" ]'
{ issue 1 "$M1"; issue 2 "$(body "$(lines 'bad' none)")"; } | con > /dev/null
ok "lines that cannot be read: unknown, with the reason" 'has "unknown #2" && has "written"'
{ issue 1 "$M1"; issue 2 "$M2" | jq 'del(.blocked_by)'; } | con > /dev/null
ok "an issue whose blockers are not given: said" 'has "overlap: #1 and #2" && has "blockers not given: #2"'
{ issue 1 "$M1" | jq 'del(.blocked_by) | .blockedBy = {nodes: []}'; issue 2 "$M2" | jq 'del(.blocked_by) | .blockedBy = {nodes: [{number: 1, state: "OPEN", url: "https://github.com/acme/shop/issues/1"}]}'; } | con > /dev/null
ok "the JSON of gh issue list: its blockers" 'has " 0 pair(s) overlap" && ! has "not given"'
{ issue 1 "$M1"; issue 2 "$M2" | jq '.blocked_by = [{repository: "other/place", number: 1, state: "open"}]'; } | con > /dev/null
ok "a blocker with that number in another repository is another issue" 'has "overlap: #1 and #2"'

pair() { { issue 1 "$(body "$(lines "$1" none)")"; issue 2 "$(body "$(lines "$2" none)")"; } | con > /dev/null; }
pair '`src/returns.cs` (new)' '`src/**/*Refund*.cs`'; ok "a new file is no directory" 'has " 0 pair(s) overlap"'
pair '`src/returns` (new)' '`src/returns/a.cs` (new)'; ok "a new directory" 'has "overlap: #1 and #2"'
pair '`src/Shop.Returns/` (new)' '`src/Shop.Returns/a.cs` (new)'; ok "a new directory with a point in its name, ended by /" 'has "overlap: #1 and #2"'

# A breakdown: the pairs of new and existing issues
body "$(lines '`src/orders/**`' none)" > "$B/one.md"; run conflicts "$B" > /dev/null
ok "breakdown: its pair" 'has "overlap: one and two"'
jq '.sub_issues[1].blocked_by = ["one"]' "$B/manifest.json" > "$W/m" && cp "$W/m" "$B/manifest.json"; run conflicts "$B" > /dev/null
ok "breakdown: one waits for the other, by its key" 'has " 0 pair(s) overlap"'
jq '.sub_issues[1].blocked_by = [] | .sub_issues[0].feature = "f" | .sub_issues[1].feature = "g"' "$W/m" > "$B/manifest.json"; run conflicts "$B" > /dev/null
ok "breakdown: a feature that waits for another holds no pair back: their sub-issues are run together in truth" 'has "overlap: one and two"'
issue 9 "$G" | file; run conflicts "$B" "$W/issues.json" > /dev/null
ok "a breakdown beside issues that exist" 'has "overlap: one and #9"'
jq -n --argjson a "$(issue 1 "$M1")" --argjson b "$(issue 2 "$M2")" \
  '{parent: {number: 5}, features: [{number: 10, state: "open", blocked_by: []}, {number: 11, state: "open", blocked_by: [{repository: "acme/shop", number: 10, state: "open"}]}], sub_issues: [$a + {feature: 10}, $b + {feature: 11}]}' > "$W/graph.json"
run conflicts "$W/graph.json" > /dev/null
ok "a graph of deliver-bp: the same" 'has "overlap: #1 and #2"'

# 6. An overlap of patterns agrees with profile.sh's reading of a glob, on a tracked file
( cd "$P" && mkdir -p a/b/c 'a/[id]' a/i ab && touch a/b.cs a/b/c.cs ab/c.cs x.cs a/x.cs a/b/x.cs a/yx.cs a/b/c/x.cs a/xbyc a/xcyb 'a/[id]/p.ts' a/i/p.ts a/b/d && git add -A )
{ while IFS=' ' read -r glob path; do
  re="$(bash "$HERE/profile.sh" regex "$glob")"; [[ "$path" =~ $re ]] && want=1 || want=0
  { issue 1 "$(body "$(lines "\`$glob\`" none)")"; issue 2 "$(body "$(lines "\`$path\`" none)")"; } | file
  got="$( ( cd "$P" && bash "$S" conflicts --json "$W/issues.json" ) 2> /dev/null | jq '.overlaps | length')"
  [ "$got" = "$want" ] || echo "$glob $path: $got, profile.sh says $want"
done <<'PAIRS'
** a/b.cs
a/** a/b/c.cs
a/** ab/c.cs
**/x.cs x.cs
**/x.cs a/b/x.cs
**/x.cs a/yx.cs
a/**/x.cs a/x.cs
a/**/x.cs a/b/c/x.cs
a/*.cs a/b.cs
a/*.cs a/b/c.cs
a/*b*c a/xbyc
a/*b*c a/xcyb
a/[id]/*.ts a/[id]/p.ts
a/[id]/*.ts a/i/p.ts
a/*/d a/b/d
PAIRS
} > "$W/diff"
ok "patterns: read as profile.sh reads them" '[ ! -s "$W/diff" ]'
cat "$W/diff"

echo "== $pass passed, $fail failed"
[ "$fail" -eq 0 ]
