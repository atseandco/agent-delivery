#!/usr/bin/env bash
# Tests technology.sh (atseandco/agent-delivery#82, ADR-ORG-021): which technologies a change touches, what a run is given of them and when, what comes
# back after a compaction, and what both reviewers get. The product and its packages are invented, in a temporary directory; the plugin is a
# copy that knows a second technology, `other`; nothing reaches GitHub, whose `gh` is a stub.
#
#   bash plugins/agent-delivery/skills/fix-issue/technology.test.sh      # from the repository root
set -u
HERE="$(cd "$(dirname "$(realpath "$0")")" && pwd)"
W="$(mktemp -d)"; trap 'chmod -R u+rwX "$W"; rm -rf "$W"' EXIT
# The parts run side by side, each in a process and a product of its own; one alone: technology.test.sh <part>
if [ $# -eq 0 ]; then
  parts="profile guide install select changes state restore reviewers accounting"
  for p in $parts; do bash "$0" "$p" > "$W/$p.out" 2>&1 & done; wait
  for p in $parts; do grep -v '^== ' "$W/$p.out"; tail -n 1 "$W/$p.out" | grep -q '^== ' || echo "FAIL the part $p did not end"; done > "$W/all"
  cat "$W/all"; passed="$(grep -c '^PASS' "$W/all")"; failed="$(grep -c '^FAIL' "$W/all")"
  echo "== $passed passed, $failed failed"; [ "$failed" -eq 0 ]; exit
fi
part() { [ "$PART" = "$1" ]; }; PART="$1"
pass=0; fail=0
ok() { if eval "$2"; then echo "PASS $1"; pass=$((pass+1)); else echo "FAIL $1"; fail=$((fail+1)); tail -n 4 "$W/log" 2> /dev/null | cut -c1-240 | sed 's/^/    /'; fi; }
expect() { ok "$1 (exit $2)" "[ $2 = $3 ]"; }
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.invalid GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.invalid
unset AGENT_PROFILE CLAUDE_PROJECT_DIR RUN_LOG_DIR
export CLAUDE_CODE_SESSION_ID=s1 AGENT_WITHHELD_DIR="$W/withheld"

# ---- the plugin, with a second technology ----------------------------------------------------------------------------------
PLUG="$W/plugin"; mkdir -p "$PLUG/skills"; cp -a "$HERE/../../hooks" "$PLUG/hooks"; cp -a "$HERE" "$PLUG/skills/fix-issue"
FX="$PLUG/skills/fix-issue"; T="$FX/technology.sh"; R="$FX/review.sh"; GUIDE="$FX/technologies/nextjs.md"
mkdir -p "$FX/technologies"
sed -i 's/\["nextjs"\]/["nextjs","other"]/' "$FX/profile.sh"
printf '%s\n' "package: other-kit" "documentation: docs" "from: 2.0" "" "# Other" "" "- Pages: \`guide/start.md\`" "The other guide says otter." "" "## For the reviewers" "" "Look at the other thing: badger." > "$FX/technologies/other.md"

# ---- the product: a web application in web/, another in site/, an interface in api/, and what is common ----------------------
P="$W/product"; D="$W/d"; mkdir -p "$D"; RUNS="$P/.claude/logs/runs"; STATE="$RUNS/s1.technologies.json"
ENTRIES='[{"name":"nextjs","root":"web","paths":["web/**"],"measure":"pnpm measure"}]'
profile() { jq -n --argjson t "$1" '{schema: "agent-profile/1", repository: "o/r", logins: {agent: "bot", maintainer: "maint"}, decisions_index: "docs/a.md",
  issues: {convention: "docs/a.md", classification: "labels", labels: []}, protected_paths: [{class: 9, patterns: ["infra/**"]}],
  verification: [{paths: ["**"], commands: ["true"]}],
  run_bounds: {attempts_per_issue: 3, main_moved_free_stops_per_issue: 2, minutes_per_run: 180, minutes_per_codex_review: 15}}
  + (if $t == null then {} else {technologies: $t} end)' > "$P/.claude/agent-profile.json"; }
g() { git -C "$P" "$@"; }
# package <root> <name> <version> [plain|numbered]: as pnpm installs it, a link to a store; its documentation holds the pages of its guide
package() {
  local store="$P/node_modules/.pnpm/$2@$3/node_modules/$2" docs f guide=nextjs dir=dist/docs
  [ "$2" = next ] || { guide=other; dir=docs; }
  docs="$store/$dir"; mkdir -p "$docs" "$P/$1/node_modules"; jq -n --arg n "$2" --arg v "$3" '{name: $n, version: $v}' > "$store/package.json"
  while IFS= read -r f; do
    if [ "${4:-plain}" = numbered ]; then f="$(sed -E 's#^app/#01-app/#; s#/guides/#/02-guides/#; s#/getting-started/([a-z])#/01-getting-started/07-\1#; s#\.md$#.mdx#' <<< "$f")"; fi
    mkdir -p "$docs/$(dirname "$f")"; echo "page" > "$docs/$f"
  done < <(grep -oE '`[a-z0-9-]+(/[A-Za-z0-9_-]+)+\.md`' "$FX/technologies/$guide.md" | tr -d '`' | sort -u)
  ln -sfn "$store" "$P/$1/node_modules/$2"; DOCS="$docs"
}
git init -q -b main "$P"; mkdir -p "$P"/{web/src/new,site/src,api/src,docs,shared,.claude,empty}
printf 'node_modules/\n.claude/logs/\n' > "$P/.gitignore"; echo a > "$P/docs/a.md"; echo x > "$P/shared/x.ts"
for f in web/src/page.tsx web/src/old.tsx web/readme.md site/src/page.tsx api/src/a.cs api/src/b.cs; do seq -f "$f line %g" 12 > "$P/$f"; done
profile "$ENTRIES"; g add -A; g commit -qm one; g update-ref refs/remotes/origin/main main; g switch -qc work
package web next 16.5.3

t() { (cd "$P" && bash "$T" "$@") > "$W/log" 2>&1; }
says() { grep -qF -- "$1" "$W/log"; }
list() { printf '%s\n' "$@" > "$D/list"; }
places() { list "$@"; cp "$D/list" "$D/plan-places.txt"; t select "$D" places "$D/plan-places.txt"; }
plan() { list "$@"; cp "$D/list" "$D/plan-files.txt"; t select "$D" plan "$D/plan-files.txt"; }
again() { t select "$D" again; }
# record <session> <time> <open|recovered|next-run|session-end|broken>: the record of a run
record() { mkdir -p "$RUNS"; if [ "$3" = broken ]; then echo '{' > "$RUNS/run-$1-$2.json"; else
  jq -n --arg s "$1" --arg t "$2" --arg e "$3" '{schema: "run-record/1", run_id: "\($s)-\($t)", session_id: $s, issue: 7, started_epoch: ($t | tonumber), started_at: "2026-12-30T00:00:00Z", cost_baseline: "assumed-zero"}
    + (if $e == "open" then {status: "open"} else {status: "closed", end_source: $e} end)' > "$RUNS/run-$1-$2.json"; fi; }
fresh() { g checkout -q work -- . 2> /dev/null; g reset -q --hard work; g clean -qfd; rm -rf "$RUNS" "$D"; mkdir -p "$D"; record s1 100 open; profile "$ENTRIES"; g update-ref refs/remotes/origin/main main; }
given() { places web/ ; t give "$D"; }
hook() { (cd "$W" && jq -n --arg s "${2:-s1}" '{session_id: $s, hook_event_name: "SessionStart", source: "compact"}' | CLAUDE_PROJECT_DIR="$P" bash "$T" restore "$1") > "$W/log" 2>&1; }
silent() { [ ! -s "$W/log" ]; }
st() { jq -e "$1" "$STATE" > /dev/null 2>&1; }
KEPT="$D/technology-nextjs.md"; REV="$D/technology-reviewers.md"; END="End of the knowledge of nextjs"

if part reviewers; then
  # The state of the run is read before the profile: the maintainer's decision on the plan review
  input() { { echo "Review the diff."; [ "${2:-}" != with ] || cat "$REV"; echo "the end"; } > "$D/$1.in"; rm -f "$D/$1.in.markers"; }
  mark() { (cd "$P" && bash "$R" mark "$D/$1.in") > "$W/log" 2>&1; }
  loses() { # <what happened to the profile>
    input diff-c1-claude with; mark diff-c1-claude; expect "a technology is selected, then the profile $1: an input with the text is refused" 2 $?
    input diff-c1-claude; mark diff-c1-claude; expect "  without the text too" 2 $?
    ok "  and it is not marked" '[ ! -e "$D/diff-c1-claude.in.markers" ] && says profile'
    t reviewers "$D"; ok "  the text is not composed either" "[ $? -ne 0 ]"
  }
  fresh; given; rm "$P/.claude/agent-profile.json"; loses disappears
  echo '{' > "$P/.claude/agent-profile.json"; loses "can no longer be read"
  profile null; input diff-c1-claude; mark diff-c1-claude; expect "then the profile loses the key: an input without the text is refused" 2 $?
  input diff-c1-claude with; mark diff-c1-claude; expect "  with it, it passes" 0 $?
  profile "$ENTRIES"

  # Without a session, nothing can be looked up: a missing profile beside the state of a run is no product that declares nothing
  fresh; given; rm "$P/.claude/agent-profile.json"; (unset CLAUDE_CODE_SESSION_ID; input diff-c1-claude; mark diff-c1-claude); expect "no session, the profile lost, the state of a run there: refused" 2 $?
  rm "$STATE"; (unset CLAUDE_CODE_SESSION_ID; input diff-c1-claude; mark diff-c1-claude); expect "  no state either: nothing is asked" 0 $?
  # The key is lost: what the run selected is still given back, and a new selection asks for the key
  fresh; given; profile null; rm "$KEPT"; hook nextjs; t give "$D"; expect "the key is lost, then the text: given back from the state" 0 $?; ok "  whole" 'says "$END" || grep -qF "$END" "$KEPT"'
  echo '{' > "$STATE"; t reviewers "$D"; ok "  the state is lost too: refused" "[ $? != 0 ]"; list web/; t select "$D" places "$D/list"; expect "  the way back asks for the key" 3 $?; ok "  in words" 'says "put it back"'
  profile "$ENTRIES"; places web/; t give "$D"; input diff-c1-claude with; mark diff-c1-claude; expect "  put back: followed to its end" 0 $?

  # Without a state
  fresh; rm "$P/.claude/agent-profile.json"; input diff-c1-claude; mark diff-c1-claude; expect "no state, no profile: nothing is asked" 0 $?
  fresh; profile null; input diff-c1-claude; mark diff-c1-claude; expect "no state, nothing declared: nothing is asked" 0 $?
  fresh; sed -i '$d' "$P/.claude/agent-profile.json"; input diff-c1-claude; mark diff-c1-claude; expect "no state, a profile that names the key and cannot be read: refused" 2 $?
  fresh; profile null; sed -i '$d' "$P/.claude/agent-profile.json"; input diff-c1-claude; mark diff-c1-claude; expect "  one that does not name it: nothing is asked, as before" 0 $?
  fresh; input diff-c1-claude; mark diff-c1-claude; expect "declared, and nothing was selected: refused" 2 $?; ok "  it says what comes first" 'says "technology.sh select"'

  # The record of the run lets nothing pass
  for r in open recovered session-end missing; do
    fresh; [ $r != missing ] || rm -f "$RUNS"/run-*; given
    case $r in open|missing) ;; *) record s1 100 $r ;; esac
    input plan-c1-claude; mark plan-c1-claude; expect "record $r: an input without the text is refused" 2 $?
    input plan-c1-claude with; mark plan-c1-claude; expect "  with it, it passes" 0 $?
  done
  (unset CLAUDE_CODE_SESSION_ID; input plan-c1-claude; mark plan-c1-claude); expect "no session, declared: refused" 2 $?
  for n in plan-c2-codex diff-c2-claude diff2-c1-claude plan-targeted-claude; do input $n; mark $n; expect "checked by its name: $n" 2 $?; done
  for n in contract-c1-claude plan-c1-codex.next; do input $n; mark $n; expect "not one of these reviews: $n" 0 $?; done
  fresh; places api/; input diff-c1-claude; mark diff-c1-claude; expect "a selection that is verified and empty: passes" 0 $?
  fresh; places web/; input diff-c1-claude; mark diff-c1-claude; expect "selected and not given: refused" 2 $?
  # When in doubt, nothing is current: a list that is refused, for what it says (6) or for its form (2), takes back all that was given, until select, then give, succeed
  doubt() { # <what> <exit code of the refusal> <the exit code expected>
    expect "$1: refused" "$3" "$2"; ok "  what was given stays in the state, and is not current" 'st ".refused and all(.entries[]; .given | not)" && [ ! -e "$REV" ]'
    hook nextjs; ok "  a compaction gives no guide, counts nothing, and says what to run" '! says "## 1." && says "select $D again, then " && says "technology.sh give $D" && st "[.texts[].restorations] | add // 0 | . == 0"'
    input diff-c1-claude; mark diff-c1-claude; expect "  an input without the text is refused" 2 $?; ok "  it says why" 'says "refused"'
    { echo "Review."; cat "$W/old"; } > "$D/diff-c1-claude.in"; mark diff-c1-claude; expect "  one with the text of before too" 2 $?
    t give "$D"; expect "  nothing is given" 2 $?; t reviewers "$D"; expect "  the text is not composed" 2 $?
  }
  fresh; given; cp "$REV" "$W/old"
  for l in places plan; do for bad in empty/ ./web/src/page.tsx none; do
    [ $bad = empty/ ] && rc=6 || rc=2
    refuse() { if [ $bad = none ]; then t select "$D" $l "$D/no-such-list"; else $l $bad; fi; }
    fresh; given; refuse; doubt "$l, $bad, after a guide was given" $? $rc
    $l web/; expect "  corrected: to give" 4 $?; input diff-c1-claude; mark diff-c1-claude; expect "  not current before give" 2 $?
    t give "$D"; ok "  the whole guide again" 'says "$END"'; input diff-c1-claude with; mark diff-c1-claude; expect "  then marked with the text" 0 $?; hook nextjs; ok "  and restored" 'cmp -s "$W/log" "$KEPT"'
    fresh; places api/; refuse; doubt "$l, $bad, after a selection that was empty" $? $rc; $l api/; input diff-c1-claude; mark diff-c1-claude; expect "  corrected: verified and empty" 0 $?
  done; done
  fresh; given; t select "$D" edit ./docs/a.md; doubt "the path of an edit" $? 2; again; expect "  the way back" 4 $?; t give "$D"; ok "  followed to its end, and not late: the state was never lost" 'says "$END" && st ".entries[0].late == false"'
  fresh; given; echo x >> "$P/web/src/page.tsx"; plan empty/; plan web/src/page.tsx; t give "$D"; ok "a plan refused, then corrected, once code exists: what was on time still is" 'st ".entries[0].late == false" && ! grep -qF late "$REV"'
  fresh; given; cp "$REV" "$W/old"; package web next 16.5.1; places web/; t give "$D"; input diff-c1-claude with; cat "$W/old" >> "$D/diff-c1-claude.in"; mark diff-c1-claude; expect "the text of now and an older one: refused" 2 $?; package web next 16.5.3
  fresh; places empty/; expect "a first list that is refused" 6 $?; input diff-c1-claude; mark diff-c1-claude; expect "  is no selection that is verified and empty: refused" 2 $?
  given; echo x >> "$P/web/src/page.tsx"; echo '{' > "$STATE"; places empty/; places docs/a.md; expect "  nor does it hide, once code exists, what a lost state had" 4 $?
  fresh; given; echo '{' > "$STATE"; input diff-c1-claude with 2> /dev/null; mark diff-c1-claude; expect "a state that cannot be read: refused" 2 $?; ok "  with the way to recover" 'says "select $D again" && says "give"'

  # What the text holds, and when it is written
  fresh; package site next 16.2.0; profile '[{"name":"nextjs","root":"web","paths":["web/**"],"measure":"m"},{"name":"nextjs","root":"site","paths":["site/**"],"measure":"m"}]'
  given; ok "after a give: the technology, its root, its version" 'grep -qF "nextjs at \`web\`, installed version 16.5.3" "$REV" && ! grep -qF "site" "$REV"'
  ok "  the section of the guide, whole, and no other part" '[ "$(sed "1,/^## nextjs\$/d" "$REV")" = "$(sed "1,/^## For the reviewers\$/d" "$GUIDE")" ] && ! grep -qF "## 1." "$REV"'
  ok "  no path of this machine, no finding identifier, and what blocks is left to AGENTS.md" '! grep -qF "$W" "$REV" && ! grep -qwE "[CXO][0-9]+" "$REV" && grep -qF "never what blocks" "$REV"'
  t select "$D" edit site/src/page.tsx; t give "$D"; ok "after a late delivery: both, the late one said so, the section once" 'grep -qF "nextjs at \`web\`, installed version 16.5.3." "$REV" && grep -qE "at .site., installed version 16.2.0. It was found late, at step 4" "$REV" && [ "$(grep -c "^## nextjs$" "$REV")" = 1 ]'
  plan site/src/page.tsx; ok "after a plan that leaves one out: the other alone" '! grep -qF "\`web\`" "$REV" && grep -qF "\`site\`" "$REV"'
  rm "$REV"; t reviewers "$D"; expect "the file is lost: the command writes it again" 0 $?; ok "  the same" 'grep -qF "\`site\`" "$REV"'
  plan api/src/a.cs; ok "nothing left: no file" '[ ! -e "$REV" ]'
  fresh; given; rm "$REV"; mkdir "$REV"; t reviewers "$D"; ok "a file that cannot be written: an error" "[ $? = 2 ]"; rmdir "$REV"
  fresh; places web/; mkdir "$REV"; t give "$D"; expect "it cannot be written while the guide is given: refused" 2 $?; ok "  the guide is still to give" 'st ".entries[0].given == false"'
  rmdir "$REV"; t give "$D"; expect "  repaired: the same command" 0 $?; ok "  gives the whole guide, and the text of the reviewers" 'says "$END" && [ -s "$REV" ]'

  # The targeted check of a plan builds its own input
  out() { jq -n --argjson b "$1" --argjson r "$2" '{verdict: (if $b == [] and $r == [] then "approve" else "block" end), summary: "s", blocking_findings: [$b[] | {title: ., detail: "d", location: "input:3", evidence: {source: "input", quote: "a quote of the fixture"}, basis: {kind: "requirement", reference: "r"},
    priority: "P1", trigger: "t", consequence: "c", regression: false, recommendation: "the criterion", escalation: null}], verification_obligations: [], resolutions: [$r[] | {finding_id: ., status: "unresolved", evidence: "e"}], non_blocking_findings: [], read_markers: []}'; }
  prepare() { out '[]' '[]' > "$D/plan-c1-claude.json"; cp "$D/plan-c1-claude.json" "$D/plan-c2-claude.json"; : > "$D/plan-c2-claude.ids"; out '["A first title"]' '[]' > "$D/plan-c1-codex.json"; out '[]' '["X1"]' > "$D/plan-c2-codex.json"
    printf 'X1\tP1\tA first title\n' > "$D/plan-c2-codex.ids"; echo issue > "$D/issue"; echo "the revised plan" > "$D/plan"
    echo '[{"id":"X1","choice":"revise","change":"changed","reviewer_says":"a","author_says":"b","files":["web/a"],"revert_is_enough":true,"revert_because":"c","reused_elsewhere":false,"reuse_because":"d"}]' > "$D/points"; }
  targeted() { (cd "$P" && bash "$R" targeted "$D" codex "$D/issue" "$D/plan" "$D/points") > "$W/log" 2>&1; }
  fresh; package web next 16.5.3; package api other-kit 2.1.0
  profile '[{"name":"nextjs","root":"web","paths":["web/**"],"measure":"m"},{"name":"other","root":"api","paths":["api/**"],"measure":"m"}]'
  given; plan api/src/a.cs; t give "$D"; rm -f "$REV"; prepare; targeted; expect "targeted, after a revision that changes the selection" 0 $?
  ok "  it holds the current text, scanned and marked" 'grep -qF "other at \`api\`, installed version 2.1.0" "$D/plan-targeted-codex.in" && grep -qF badger "$D/plan-targeted-codex.in" && ! grep -qF nextjs "$D/plan-targeted-codex.in" && says "scan: clean" && [ -s "$D/plan-targeted-codex.in.markers" ]'
  targeted; expect "  one targeted check, no more" 12 $?
  rm -f "$D"/plan-targeted*; t select "$D" edit web/src/page.tsx; targeted; expect "targeted, a technology selected and not given" 2 $?; ok "  no input is built" '[ -z "$(ls "$D" | grep plan-targeted)" ]'
  t give "$D"; targeted; expect "  given: the one targeted check is still there" 0 $?
  rm -f "$D"/plan-targeted*; echo '{' > "$STATE"; targeted; expect "targeted, the text cannot be had" 2 $?; ok "  no input is built" '[ ! -e "$D/plan-targeted-codex.in" ]'
fi

if part profile; then
  valid() { profile "$1"; (cd "$P" && bash "$FX/profile.sh" check) > "$W/log" 2>&1; }
  fresh; t declared; expect "declared: the entries" 0 $?; ok "  named with their root" 'says "nextjs at web"'
  profile null; t declared; expect "declared: no key" 1 $?
  for c in "select $D places $D/list" "select $D work-tree" "give $D" "reviewers $D"; do t $c; expect "no key: ${c%% *} is skipped" 1 $?; done
  ok "  and nothing is written" '[ ! -e "$STATE" ] && [ -z "$(ls "$D")" ]'
  echo '{' > "$P/.claude/agent-profile.json"; t declared; expect "a profile that cannot be read is not an absent key" 3 $?
  rm "$P/.claude/agent-profile.json"; t declared; expect "nor is a missing one" 3 $?
fi

if part guide; then
  ok "the guide: 8,000 bytes at most" '[ "$(wc -c < "$GUIDE")" -le 8000 ]'
  ok "its last section is the reviewers', 1,500 bytes at most" '[ "$(grep "^## " "$GUIDE" | tail -n 1)" = "## For the reviewers" ] && [ "$(sed -n "/^## For the reviewers$/,\$p" "$GUIDE" | wc -c)" -le 1500 ]'
  ok "its head: the package, the directory, the first version" '[ "$(head -n 3 "$GUIDE" | paste -sd"|" -)" = "package: next|documentation: dist/docs|from: 16.2" ]'
  ok "nine kinds of choice, each with its question, its pages and what to observe" '[ "$(grep -cE "^## [1-9]\. " "$GUIDE")" = 9 ] && [ "$(grep -c "^- Question: " "$GUIDE")" = 9 ] && [ "$(grep -c "^- Pages: " "$GUIDE")" = 9 ] && [ "$(grep -c "^- Observe: " "$GUIDE")" = 9 ]'
  ok "no ceiling, no address, no code copied" '! grep -nE "https?://|\`\`\`|[0-9]+ ?(KB|kB|ko|ms|seconds|%)" "$GUIDE"'
  # Every page is in the documentation of 16.5.0 and of 16.5.3, whose lists of files were read on 2026-12-30
  known="api-reference/components/image api-reference/components/link api-reference/directives/use-client api-reference/file-conventions/error api-reference/file-conventions/loading api-reference/functions/not-found
    getting-started/caching getting-started/error-handling getting-started/fetching-data getting-started/fonts getting-started/images getting-started/linking-and-navigating getting-started/proxy getting-started/revalidating
    getting-started/route-handlers getting-started/server-and-client-components guides/authentication guides/caching-without-cache-components guides/data-security guides/environment-variables guides/lazy-loading guides/mcp
    guides/package-bundling guides/prefetching guides/scripts guides/server-actions guides/streaming"
  ok "each page it names is one that the package holds" '[ -z "$(grep -oE "\`app/[^\`]+\`" "$GUIDE" | tr -d "\`" | sort -u | grep -vxF -f <(printf "app/%s.md\n" $known))" ]'
  # The whole text, as rendered: with long real paths and three installations
  long="web/$(printf 'a-long-directory-name-%s/' 1 2 3 4 5 6)"; mkdir -p "$P/$long"
  fresh; package site next 16.4.1 numbered; package "${long%/}" next 16.5.3
  profile "$(jq -nc --arg l "${long%/}" '[{name:"nextjs",root:"web",paths:["web/**"],measure:"m"},{name:"nextjs",root:"site",paths:["site/**"],measure:"m"},{name:"nextjs",root:$l,paths:["shared/**"],measure:"m"}]')"
  places web/src/page.tsx site/src/page.tsx shared/x.ts; t give "$D"; expect "three installations, long paths" 0 $?
  ok "under the 10,000 characters of a hook: $(wc -m < "$KEPT")" '[ "$(wc -m < "$KEPT")" -lt 10000 ]'
  cp "$W/log" "$W/printed"; ok "each version, and the guide once" 'grep -qF "next 16.5.3" "$KEPT" && grep -qF "next 16.4.1" "$KEPT" && [ "$(grep -c "^## 1\. " "$KEPT")" = 1 ]'
  ok "each page by its real path" 'grep -qF "$(realpath "$P/site/node_modules/next")/dist/docs" "$KEPT" && grep -qF "01-app/02-guides/streaming.mdx" "$KEPT" && grep -qF "app/guides/streaming.md" "$KEPT"'
  hook nextjs; ok "what comes back is what was kept, to its last line" 'cmp -s "$W/log" "$KEPT" && tail -n 1 "$W/log" | grep -qF "$END"'
  ok "that line is nowhere else in it" '[ "$(grep -cF "$(tail -n 1 "$KEPT")" "$KEPT")" = 1 ]'
  if [ "$(wc -l < "$KEPT")" -le 100 ]; then ok "100 lines or fewer: printed whole" 'cmp -s "$W/printed" "$KEPT"'; else ok "over 100 lines: by the file" 'grep -qF "read all of $KEPT" "$W/printed"'; fi
  unprinted() { fresh; places web/; (cd "$P" && bash "$T" give "$D") > /dev/full 2> "$W/log"; expect "$1, which cannot be printed: refused" 2 $?; ok "  it is still to give" 'st ".entries[0].given == false"'
    input() { :; }; t give "$D"; expect "  the same command" 0 $?; ok "  delivers it" '[ -s "$W/log" ] && st ".entries[0] | .given and .gives == 1"'; }
  unprinted "the guide"
  # A guide of more than 100 lines goes through the file; one over the limit is not delivered at all
  cp "$GUIDE" "$W/guide"; fresh; package web next 16.5.3; sed -i "/^## For the reviewers/i $(printf 'l\\n%.0s' $(seq 110))" "$GUIDE"
  unprinted "the line that asks to read a file"; ok "  that line" 'says "read all of $KEPT"'
  fresh; given; expect "a text of more than 100 lines" 0 $?; ok "  the conversation gets one line, that asks to read the file whole" '[ "$(wc -l < "$W/log")" = 1 ] && says "read all of $KEPT" && [ "$(wc -m < "$KEPT")" -lt 10000 ] && grep -qF "$END" "$KEPT"'
  hook nextjs; ok "  after a compaction it comes back whole" 'cmp -s "$W/log" "$KEPT"'
  fresh; cp "$W/guide" "$GUIDE"; sed -i "/^## For the reviewers/i $(printf 'x%.0s' $(seq 4500))" "$GUIDE"
  given; expect "a text over the limit of a hook" 7 $?; ok "  delivers nothing: neither printed, nor kept, nor recorded" '! says "## 1." && [ ! -e "$KEPT" ] && [ ! -e "$REV" ] && st ".entries[0].given == false" && ! says "install the dependencies"'
fi

if part install; then
  try() { fresh; package web next "$1" "${2:-plain}"; given; }
  try 16.5.3; expect "a package that is a link" 0 $?
  ok "its version, its real directory, each page under it" 'says "next 16.5.3, its documentation in $(realpath "$P/web/node_modules/next")/dist/docs" && says "app/guides/data-security.md" && ! says "NOT FOUND"'
  try 16.2.0 numbered; expect "the first version supported, its directories numbered" 0 $?; ok "  the same pages, by their real names" 'says "01-app/02-guides/data-security.mdx" && ! says "NOT FOUND"'
  try 16.5.3; mkdir "$DOCS/app/guides/streaming"; mv "$DOCS/app/guides/streaming.md" "$DOCS/app/guides/streaming/index.md"; fresh; given; ok "a page that became a directory is found" 'says "app/guides/streaming/index.md" && ! says "NOT FOUND"'; rm -r "$DOCS/app/guides/streaming"
  try 16.5.3; mv "$DOCS/app/guides/streaming.md" "$DOCS/app/guides/flowing.md"; fresh; given; expect "a page renamed" 0 $?
  ok "  is named as not found, and is not relied on without another" 'grep -qF "NOT FOUND in this version: app/guides/streaming.md" "$KEPT" && grep -qF "name it in the plan" "$KEPT"'
  ok "  both reviewers are told" 'grep -F "app/guides/streaming.md" "$REV" | grep -qF "what was opened in their place"'; rm "$DOCS/app/guides/flowing.md"
  refused() { local rc="$2" version="$3" where="$4"; expect "$1" 5 "$rc"; ok "  it names the technology, the version and the path, and gives nothing" "says 'nextjs at web' && says '$version' && says '$where' && [ ! -e '$KEPT' ] && [ ! -e '$REV' ] && st '.entries[0].given == false'"; }
  try 15.4.2; refused "an older major version" $? 15.4.2 next@15.4.2
  try 16.1.9; refused "an older minor version" $? 16.1.9 next@16.1.9
  try 16.5.3; echo '{' > "$P/web/node_modules/next/package.json"; fresh; given; refused "a package.json that is no JSON" $? unknown next@16.5.3
  echo '{"name":"next","version":"latest"}' > "$P/web/node_modules/next/package.json"; fresh; given; refused "a version that is none" $? unknown next@16.5.3
  echo '{"name":"else","version":"16.5.3"}' > "$P/web/node_modules/next/package.json"; fresh; given; refused "another package" $? unknown next@16.5.3
  try 16.5.3; mv "$DOCS" "$DOCS.away"; fresh; given; refused "no documentation" $? 16.5.3 dist/docs
  mkdir "$DOCS"; fresh; given; refused "an empty documentation" $? 16.5.3 dist/docs; rmdir "$DOCS"; mv "$DOCS.away" "$DOCS"
  if [ "$(id -u)" -ne 0 ]; then
    chmod 000 "$DOCS/app/guides"; fresh; given; refused "a documentation that cannot be read" $? 16.5.3 dist/docs; chmod 755 "$DOCS/app/guides"
    chmod 000 "$DOCS/app/guides/streaming.md"; fresh; given; refused "a page that cannot be read" $? 16.5.3 streaming.md; chmod 644 "$DOCS/app/guides/streaming.md"
  fi
  rm "$P/web/node_modules/next"; fresh; given; refused "nothing installed" $? unknown web/node_modules/next
  package web next 16.5.3; t give "$D"; expect "  installed, then given by the same command" 0 $?
  rm "$P/web/node_modules/next"; package . next 16.4.0; fresh; given; ok "a package installed above the root, as Node.js finds it" 'says "next 16.4.0"'; rm "$P/node_modules/next"
  # Two technologies, one of them unreadable: neither is given
  package web next 16.5.3; fresh; profile '[{"name":"nextjs","root":"web","paths":["web/**"],"measure":"m"},{"name":"other","root":"api","paths":["api/**"],"measure":"m"}]'
  places web/ api/; t give "$D"; expect "one of two cannot be read" 5 $?; ok "  nothing is given of the other" '! says "## 1." && [ ! -e "$KEPT" ]'
fi

if part select; then
  two='[{"name":"nextjs","root":"web","paths":["web/**"],"measure":"m"},{"name":"other","root":"site","paths":["site/**","web/**/*.tsx"],"measure":"m"}]'
  fresh; places web/src/page.tsx; expect "a change of one file, without any forecast" 4 $?; ok "  named, with the command that gives it" 'says "to give: nextjs at web" && says "technology.sh give"'
  t give "$D"; ok "  its guide is given before anything else is done" 'says "## 1." && says "$END"'
  plan web/src/page.tsx; expect "given already" 0 $?; t give "$D"; ok "  it is not given twice" '! says "## 1."'
  places web/src/page.tsx; expect "a selection begun anew, as another run does: to give" 4 $?
  fresh; places 'web/app/(shop)/[id]/page.tsx' 'web/app/@side/[[...all]]/page.tsx'; expect "the names of a route group, a segment and a slot" 4 $?; t give "$D"; plan 'web/app/(shop)/[id]/page.tsx'; expect "  in the plan too" 0 $?
  fresh; places docs/a.md; mkdir -p "$P/web/app/(shop)/[id]"; echo x > "$P/web/app/(shop)/[id]/page.tsx"; t select "$D" work-tree; expect "  and in the work tree" 4 $?
  fresh; places api/; expect "the interface alone" 0 $?; ok "  selects nothing" 'says "none of those"'; t give "$D"; ok "  and nothing is given" '[ ! -e "$KEPT" ] && ! says "## 1."'
  fresh; places api/ web/src/page.tsx docs/a.md; expect "mixed work" 4 $?
  fresh; places .claude web; ok "a directory is known without its last slash" "[ $? = 4 ]"
  printf 'api/src/a.cs\r\n\nweb/src/page.tsx' > "$D/list"; fresh; mkdir -p "$D"; printf 'api/src/a.cs\r\n\nweb/src/page.tsx' > "$D/list"; t select "$D" places "$D/list"; expect "a list with an empty line and no last line break" 4 $?
  mixed() { expect "$1" 6 "$2"; ok "  named, and nothing is given" "says '$3' && { t give '$D'; ! says '## 1.'; } && [ ! -e '$KEPT' ]"; }
  fresh; profile '[{"name":"nextjs","root":"web","paths":["web/src/**"],"measure":"m"}]'; places web/; mixed "a directory whose files do not answer alike" $? "web/ is mixed, 2 of its 3 files"
  places web/src/; expect "  narrowed" 4 $?
  fresh; places web/src/page.tsx empty/; mixed "a directory without tracked files" $? "empty/ holds no tracked file"
  fresh; places web/src/page.tsx coming/; mixed "a directory that is not there" $? "coming/ holds no tracked file"
  fresh; places web/src/coming.tsx; expect "a file to come" 4 $?
  fresh; profile '[{"name":"nextjs","root":"web","paths":["**/*.css"],"measure":"m"}]'; places web/src/; expect "a directory none of whose files matches" 0 $?
  places web/src/coming.css; expect "  a file to come there, that matches all the same" 4 $?
  package site other-kit 2.0.1; fresh; profile "$two"; places web/src/page.tsx; ok "two patterns over the same file: both" 'says "nextjs at web" && says "other at site"'
  t give "$D"; ok "  both are given" 'says otter && says "## 1." && [ -s "$D/technology-other.md" ]'
  fresh; profile "$two"; places web/readme.md; ok "  one where one matches" 'says "nextjs at web" && ! says "other at site"'
  rm "$P/site/node_modules/other-kit"; package site next 16.4.0; both='[{"name":"nextjs","root":"web","paths":["web/**"],"measure":"m"},{"name":"nextjs","root":"site","paths":["site/**"],"measure":"m"}]'
  fresh; profile "$both"; places site/; t give "$D"; ok "two installations, one touched: that one" 'says "next 16.4.0" && ! says "16.5.3"'
  WD="$P/web/node_modules/next/dist/docs/app/guides/streaming.md"; mv "$WD" "$W/page"; t select "$D" edit web/src/page.tsx; t give "$D"; ok "the other, found later: its lines alone, the guide is there already" 'says "next 16.5.3" && ! says "## 1."'
  ok "  with what to do of a page that is not found" 'says "NOT FOUND" && says "Do not rely on a page that is not found"'; mv "$W/page" "$WD"
  ok "  the text kept for a compaction holds both" 'grep -qF "next 16.4.0" "$KEPT" && grep -qF "next 16.5.3" "$KEPT" && grep -qF "## 1." "$KEPT"'
  fresh; places docs/a.md; t select "$D" edit web/src/page.tsx; t select "$D" edit .claude; echo x > "$P/web/.keep"; t select "$D" edit coming/; expect "an edit refused, after one that found a technology" 6 $?; rm "$P/web/.keep"
  again; t give "$D"; ok "  what the first one found is still given" 'grep -qF "$END" "$KEPT"'
  for bad in /etc/x ../x 'web/*.tsx' './web/x' 'web//x' '- `web/x`' 'web/x (new)'; do fresh; places "$bad"; expect "not a plain path: $bad" 2 $?; done
  fresh; : > "$D/list"; t select "$D" places "$D/list"; expect "an empty list" 2 $?
  (unset CLAUDE_CODE_SESSION_ID; places web/); expect "no session" 2 $?
  mkdir "$P/web/scratch"; (list web/; t select "$P/web/scratch" places "$D/list"); expect "a scratch directory in the work tree" 2 $?; rmdir "$P/web/scratch"
fi

if part changes; then
  seen() { fresh; places docs/a.md; eval "$2"; t select "$D" work-tree; expect "$1" 4 $?; }
  fresh; places docs/a.md; echo x >> "$P/api/src/a.cs"; t select "$D" work-tree; expect "the work tree: nothing of the technology" 0 $?
  seen "a file changed" 'echo x >> "$P/web/src/page.tsx"'
  ok "  late, at step 6" 'st ".entries[0] | .late and .step == 6 and .found == \"work-tree\""'
  t give "$D"; t select "$D" work-tree; expect "  given, then nothing is left" 0 $?; ok "  still late, and the reviewers are told" 'st ".entries[0].late" && grep -qF "found late, at step 6" "$REV" && grep -qF "verification output" "$REV"'
  seen "a file changed and staged" 'echo x >> "$P/web/src/page.tsx"; g add -A'
  seen "a new file, not tracked" 'mkdir -p "$P/web/src/new"; echo x > "$P/web/src/new/a b.tsx"'
  seen "a file deleted" 'rm "$P/web/src/old.tsx"'
  seen "a file that leaves by a rename" 'g mv web/src/old.tsx api/src/old.tsx'
  seen "a file that comes by a rename" 'g mv api/src/a.cs web/src/a.cs'
  fresh; places docs/a.md; (echo x >> "$P/web/src/page.tsx"; g commit -qam c); t select "$D" work-tree; expect "a file committed on the branch" 4 $?; g reset -q --hard main
  fresh; places web/src/page.tsx; t give "$D"; plan web/src/page.tsx docs/a.md; expect "the files of the plan, given already" 0 $?
  plan docs/a.md; ok "a plan that no longer touches it: out of the selection, still in the state" 'st ".entries[0] | .active == false and .gives == 1" && says "left out"'
  # Selected again after it left, whether a compaction came between or not
  for how in "plan $D/list" "edit web/src/page.tsx" work-tree; do for c in "" "after a compaction, "; do
    fresh; given; plan docs/a.md; [ -z "$c" ] || { hook nextjs; ok "  nothing comes back of what was left out" silent; }
    echo x >> "$P/web/src/page.tsx"; list web/src/page.tsx; t select "$D" $how; expect "left out, ${c}then touched again, by ${how%% *}" 4 $?
    t give "$D"; ok "  the guide is given again, its first delivery kept" 'says "## 1." && st ".entries[0] | .gives == 2 and .step == 2 and .found == \"places\""'
    case "$how" in plan*) n="" ;; edit*) n=4 ;; *) n=6 ;; esac
    ok "  the reviewers are told of the step where it came back${n:+, $n}" '[ "$(grep -o "found late, at step [0-9]" "$REV" | tail -c 2)" = "$n" ]'
  done; done
  fresh; places docs/a.md; plan docs/a.md web/src/page.tsx; expect "a file that a finding of the last plan review adds" 4 $?; t give "$D"; ok "  given with the plan, not late" 'st ".entries[0] | .late == false and .step == 2" && ! grep -qF late "$REV"'
  fresh; places docs/a.md; t select "$D" edit web/src/page.tsx; expect "a file outside the plan, before its edit" 4 $?; ok "  late, at step 4" 'st ".entries[0] | .late and .step == 4"'
  fresh; given; t select "$D" edit api/src/a.cs; ok "an edit elsewhere takes nothing out" 'st ".entries[0].active"'

  # main moves: its own files are not the run's; a name that it gave to a changed file is
  moved() { g switch -q main; eval "$1"; g add -A; g commit -qm moved; g update-ref refs/remotes/origin/main main; g switch -q work; }
  M="$(g rev-parse main)"; unmoved() { g switch -q work; g reset -q --hard "$M"; g update-ref refs/heads/main "$M"; g update-ref refs/remotes/origin/main "$M"; }
  fresh; places docs/a.md; moved 'echo x >> "$P/web/src/page.tsx"'; echo x >> "$P/api/src/a.cs"; t select "$D" work-tree; expect "main changed the web, the run did not" 0 $?
  g commit -qam c; g rebase -q main; t select "$D" work-tree; expect "  nor after a rebase" 0 $?; t select "$D" rebased; expect "  which brings nothing" 0 $?; unmoved
  fresh; places api/src/b.cs; moved 'g mv api/src/b.cs web/src/b.cs'; echo last >> "$P/api/src/b.cs"; t select "$D" work-tree; expect "main moved into the web a file that the run changes: found before the rebase" 4 $?
  fresh; places api/src/b.cs; echo last >> "$P/api/src/b.cs"; g commit -qam c; g rebase -q main > /dev/null 2>&1; ok "  a clean rebase carries the change there" 'grep -qx last "$P/web/src/b.cs"'
  before="$(cat "$STATE")"; t select "$D" rebased; expect "  found only then: too late for the reviews" 8 $?
  ok "  it says to push nothing, names the reason, and changes nothing" 'says "too late: nextjs at web" && says "push nothing" && says "main-moved" && [ "$(cat "$STATE")" = "$before" ]'
  # The rebase brings the first declaration of all
  unmoved; fresh; g switch -q main; profile null; g commit -qam none; M="$(g rev-parse main)"; g switch -q work; g reset -q --hard main; rm -f "$STATE"
  t declared; expect "a product that declares nothing when the run begins" 1 $?; echo x >> "$P/web/src/page.tsx"; g commit -qam c; moved 'profile "$ENTRIES"'; g rebase -q main > /dev/null 2>&1
  t select "$D" rebased; expect "  the rebase brings the first declaration, and the run changed its files" 8 $?; ok "  it says main-moved" 'says "too late: nextjs at web" && says "main-moved" && [ ! -e "$STATE" ]'
  g reset -q --hard main; echo x >> "$P/docs/a.md"; g commit -qam d; g reset -q --hard "$M"; echo x >> "$P/docs/a.md"; g commit -qam d; g rebase -q main > /dev/null 2>&1; t select "$D" rebased; expect "  and it did not" 0 $?
  unmoved; echo x >> "$P/web/src/page.tsx"; g commit -qam c; moved 'echo z >> "$P/docs/a.md"'; g rebase -q main > /dev/null 2>&1; t select "$D" rebased; expect "  no declaration at all" 1 $?
  unmoved; g switch -q main; profile "$ENTRIES"; g commit -qam back; M="$(g rev-parse main)"; g switch -q work
  unmoved; fresh; given; echo x >> "$P/web/src/page.tsx"; t select "$D" rebased; expect "after the rebase, what was given is no surprise" 0 $?
fi

if part state; then
  hooked() { (cd "$P" && CLAUDE_PROJECT_DIR="$P" PATH="$W/bin:$PATH" bash "$PLUG/hooks/run-record.sh" "$@") > "$W/log" 2>&1; }
  mkdir -p "$W/bin"; printf '#!/usr/bin/env bash\nexit 1\n' > "$W/bin/gh"; chmod +x "$W/bin/gh"
  begin() { hooked expansion <<< '{"session_id":"s1","command_name":"fix-issue","command_args":"7"}'; }
  # Two runs of one session
  fresh; rm -f "$RUNS"/run-*; begin; given; ok "a first run" 'st ".run_id | startswith(\"s1-\")"'; sleep 1
  begin; ok "a second run begins without the state of the first" '[ ! -e "$STATE" ]'; hook nextjs; ok "  nothing comes back" silent
  # Another session closes the record under this one, which goes on
  fresh; given; hooked session-start <<< '{"session_id":"s2","source":"startup"}'; ok "another session starts: the record is closed" '! grep -q "\"open\"" "$RUNS"/run-s1-100*.json'
  hook nextjs; ok "  the text is neither printed nor counted, and it is said" '! says "## 1." && says "not in the conversation" && says "technology.sh give" && st ".texts.nextjs.restorations == 0"'
  t select "$D" plan "$D/list"; ok "  work does not go on without it" "[ $? = 4 ]"; t give "$D"; ok "  the way that is named gives it back" 'says "## 1." && says "$END"'
  hook nextjs s2; ok "  the other session gets nothing" silent
  # No record at all, and a second run that has none
  fresh; rm "$RUNS"/run-*; given; expect "no record at all: the technology is given" 0 $?; hook nextjs
  ok "  after a compaction: said, with the way back, neither printed nor counted" '! says "## 1." && says "again" && says "technology.sh give" && st ".texts.nextjs.restorations == 0"'
  again; expect "  the way back: selected anew" 4 $?; t give "$D"; ok "  and given" 'says "$END"'
  fresh; given; record s1 100 next-run; hook nextjs; ok "a second run without a record nor cleaning: no text of the first" '! says "## 1." && says "again"'
  t select "$D" edit docs/a.md; expect "  the state of the first is not used" 2 $?
  places docs/a.md; expect "  the selection begins anew" 0 $?; ok "  empty" 'st ".entries == [] and .run_id == \"unknown\""'
  fresh; given; record s1 100 broken; hook nextjs; ok "a record that cannot be read: said" '! says "## 1." && says "again"'
  # A state that is lost once code exists: what the work tree changes is found again, late, whatever the first list said
  fresh; places docs/a.md; t select "$D" edit web/src/page.tsx; t give "$D"; echo x >> "$P/web/src/page.tsx"; echo '{' > "$STATE"
  again; expect "the state is lost after a late technology: the way back finds it again" 4 $?; t give "$D"; ok "  late, and the reviewers are told" 'st ".entries[0].late" && grep -qF "counts as late" "$REV"'
  echo '{' > "$STATE"; t select "$D" rebased; expect "the state is lost at step 9, when the reviews have ended" 2 $?; ok "  no way back is offered: nothing leaves, the run stops" 'says "push nothing" && says "reason failure" && ! says "again"'
  # Found late, then its file is added to the list of the plan, as step 4 asks, and the state is lost
  fresh; places docs/a.md; plan docs/a.md; t select "$D" edit web/src/page.tsx; t give "$D"; echo web/src/page.tsx >> "$D/plan-files.txt"; echo x >> "$P/web/src/page.tsx"; echo '{' > "$STATE"
  again; t give "$D"; ok "late, in the plan since, and the state lost: still late, and the reviewers are told" 'st ".entries[0].late" && grep -qF "counts as late" "$REV" && grep -qF "verification output" "$REV"'
  fresh; given; echo '{' > "$STATE"; places web/; ok "a lost state begun again by the first list: late too" 'st ".entries[0].late"'
  fresh; places docs/a.md; t select "$D" edit web/src/page.tsx; places web/; ok "a first list over a state that holds something: late, whatever it said" 'st ".entries[0].late"'
  fresh; places empty/; places web/; ok "a first list refused, then corrected: on time, nothing was lost" 'st ".entries[0].late == false"'
  # A technology that only the plan holds, before its first edit
  for how in broken none; do fresh; [ $how = broken ] || rm "$RUNS"/run-*; places docs/a.md; plan docs/a.md web/src/page.tsx; t give "$D"; [ $how = none ] || echo '{' > "$STATE"
    hook nextjs; ok "$how: the plan alone names it, and the state is lost: said" '! says "## 1." && says " again, then "'
    again; expect "  the way back finds it" 4 $?; input() { { echo "Review."; [ "${2:-}" != with ] || cat "$REV"; } > "$D/$1.in"; rm -f "$D/$1.in.markers"; }
    input plan-c2-claude; (cd "$P" && bash "$R" mark "$D/plan-c2-claude.in") > "$W/log" 2>&1; expect "  no input is marked before it is given" 2 $?
    t give "$D"; ok "  given, and late: nothing proves the contrary" 'says "$END" && st ".entries[0] | .late and .late_step == null" && grep -qF "counts as late" "$REV"'; input plan-c2-claude with; (cd "$P" && bash "$R" mark "$D/plan-c2-claude.in") > "$W/log" 2>&1; expect "  then marked" 0 $?; done
  # Two runs in one session, neither of which has a record; then one whose hook stops after its first line, the record of the first still open
  fresh; rm "$RUNS"/run-*; given; hook nextjs; ok "two runs without a record: nothing of the first is printed" '! says "## 1." && st ".texts.nextjs.restorations == 0"'
  places docs/a.md; hook nextjs; ok "  the second begins without it" silent; input diff-c1-claude; (cd "$P" && bash "$R" mark "$D/diff-c1-claude.in") > "$W/log" 2>&1; expect "  and asks nothing for it" 0 $?
  fresh; given; mkdir -p "$W/dies"; printf '#!/usr/bin/env bash\np=$PPID; while grep -qa run-record "/proc/$p/cmdline"; do n="$(cut -d" " -f4 "/proc/$p/stat")"; kill -9 "$p"; p="$n"; done\n' > "$W/dies/date"; chmod +x "$W/dies/date"
  (cd "$P" && jq -n '{session_id: "s1", command_name: "fix-issue", command_args: "7"}' | CLAUDE_PROJECT_DIR="$P" PATH="$W/dies:$PATH" bash "$PLUG/hooks/run-record.sh" expansion) > "$W/log" 2>&1
  ok "the hook of a second run dies, the first record still open" 'grep -q "\"open\"" "$RUNS/run-s1-100.json"'; hook nextjs; ok "  nothing of the first comes back" 'silent && [ ! -e "$STATE" ]'
  # A state that is JSON and incomplete is not an empty one
  while IFS= read -r c; do fresh; given; jq "$c" "$STATE" > "$W/s" && cp "$W/s" "$STATE"; input diff-c1-claude; (cd "$P" && bash "$R" mark "$D/diff-c1-claude.in") > "$W/log" 2>&1; expect "incomplete, $c: refused" 2 $?
    hook nextjs; ok "  and said after a compaction" '! says "## 1." && says " again, then "'; done <<'CASES'
del(.entries[0].active)
.entries[0].active = null
del(.entries[0].given)
.entries[0].given = "true"
del(.entries[0].version)
.entries[0].gives = 0
del(.texts.nextjs)
del(.entries[0].missing)
del(.entries)
CASES
  # The watch file only observes: that of a closed run may still name it
  for e in recovered session-end next-run; do fresh; given; record s1 100 $e; echo '{"run_id":"s1-100"}' > "$RUNS/s1.watch.json"; hook nextjs; ok "closed, $e, and the watch file still matches: nothing restored nor counted, the way back said" '! says "## 1." && says "technology.sh give" && st ".texts.nextjs.restorations == 0"'
    [ $e != next-run ] || again; t give "$D"; expect "  followed" 0 $?; ok "  to a delivery" 'says "$END"'; done
  # The hook of the next run wrote its record and never cleaned
  fresh; given; record s1 200 open; hook nextjs; ok "the state is of another run than the open record: nothing of it comes back" '! says "## 1." && st ".texts.nextjs.restorations == 0"'
  t give "$D"; expect "  give refuses it" 2 $?; t reviewers "$D"; expect "  reviewers too" 2 $?
  for w in missing '{' '{"run_id":"s1-9"}'; do fresh; given; rm -f "$RUNS/s1.watch.json"; [ "$w" = missing ] || echo "$w" > "$RUNS/s1.watch.json"; hook nextjs; ok "the watch file is $w: the text comes back" 'cmp -s "$W/log" "$KEPT"'; done
  fresh; given; ok "no command and no text of the guide in the state" '! grep -qE "measure|## " "$STATE"'
fi

if part restore; then
  fresh; hook nextjs; ok "nothing was selected: nothing" silent
  given; hook nextjs; ok "given: the whole text, as it was printed" 'cmp -s "$W/log" "$KEPT" && says "$END"'; hook nextjs; ok "  counted each time" 'st ".texts.nextjs.restorations == 2"'
  hook other; ok "another technology, not given: nothing" silent; hook nextjs s3; ok "a session without a run: nothing" silent
  hook nextjs '../s1'; ok "a session's name that is none: nothing" silent
  lost() { hook nextjs; ok "$1: said, with the way back, no text" '! says "## 1." && says "Do no other work without it" && says "technology.sh give $D" && st ".texts.nextjs.restorations == 0"'
    list web/; t select "$D" plan "$D/list"; expect "  work does not go on" 4 $?; hook nextjs; ok "  said again at another compaction" 'says "Do no other work"'
    t give "$D"; ok "  given back" 'says "## 1." && says "$END"'; hook nextjs; ok "  and restored from then on" 'cmp -s "$W/log" "$KEPT"'; }
  fresh; given; rm "$KEPT"; lost "the file is missing"
  fresh; given; echo "one more line" >> "$KEPT"; lost "the file was changed"
  fresh; given; echo '{"schema":"technologies/1"' > "$STATE"; hook nextjs; ok "a state that is no JSON: said, with the way back" '! says "## 1." && says "Do no other work" && says "select" && says "again"'
  t select "$D" edit web/src/page.tsx; expect "  another command refuses it" 2 $?; ok "  and names the way" 'says "select $D again"'
  t give "$D"; expect "  give too" 2 $?; again; t give "$D"; hook nextjs; ok "  followed: given, then restored" 'cmp -s "$W/log" "$KEPT"'
  fresh; places web/; hook nextjs; ok "selected, not given yet: said" 'says "not given yet"'
  # The hook itself
  H="$PLUG/hooks/hooks.json"
  ok "the hook: one command a guide, on compact alone" '[ "$(jq -r ".hooks.SessionStart[] | select(.matcher == \"compact\") | .hooks[].command" "$H")" = "\"\${CLAUDE_PLUGIN_ROOT}/skills/fix-issue/technology.sh\" restore nextjs" ]'
  ok "  not run aside, or its text would come too late" '[ "$(jq "[.hooks.SessionStart[] | select(.matcher == \"compact\") | .hooks[] | select(.async)] | length" "$H")" = 0 ]'
fi

if part accounting; then
  mkdir -p "$W/bin"; echo '[]' > "$W/comments"
  cat > "$W/bin/gh" <<STUB
#!/usr/bin/env bash
a="\$*"; case "\$a" in *"-F body=@"*) f="\${a#*body=@}"; f="\${f%% *}"; jq --rawfile b "\$f" '. + [{body: \$b, user: {login: "bot"}, created_at: "2026-12-30T00:00:00Z", html_url: "u"}]' "$W/comments" > "$W/c" && mv "$W/c" "$W/comments"; echo u ;;
  *timeline*) echo '[[]]' ;; *comments*) jq -c '[.]' "$W/comments" ;; *full_name*) echo o/r ;; *) echo public ;; esac
STUB
  chmod +x "$W/bin/gh"
  s() { (cd "$P" && PATH="$W/bin:$PATH" bash "$FX/$1" "${@:2}") > "$W/log" 2>&1; }
  count() { s attempts.sh 7; sed -n 's/^attempts: \([0-9]*\) on.*/\1/p' "$W/log"; }
  fresh; profile '[{"name":"cobol","root":"web","paths":["web/**"],"measure":"m"}]'; s profile.sh check; expect "an unknown technology: refused at step 1" 3 $?; ok "  by its name" 'says cobol'
  s declare-stop.sh 7 setup - - "step 1, unknown technology cobol"; expect "  its stop, setup" 0 $?
  profile "$ENTRIES"; ok "  is not an attempt" '[ "$(count)" = 0 ]'
  rm "$P/web/node_modules/next"; given; expect "a package that cannot be read" 5 $?; ok "  the message says to install once" 'says "install the dependencies as the product says, once"'
  t give "$D"; expect "  still so after it" 5 $?; s declare-stop.sh 7 failure - - "step 2, nextjs cannot be read"; ok "  its stop, failure, is an attempt" '[ "$(count)" = 1 ]'
fi

echo "== $pass passed, $fail failed"
[ "$fail" -eq 0 ]
