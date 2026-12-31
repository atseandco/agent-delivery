#!/usr/bin/env bash
# Tests plugins/agent-delivery/skills/fix-issue/profile.sh (issue #460): the repository profile the agent tooling
# reads, checked before step 1 of /fix-issue. Every profile lives under mktemp -d: this
# repository has none, each product keeps and checks its own.
#
#   bash plugins/agent-delivery/skills/fix-issue/profile.test.sh   # from the repository root
set -u
HERE="$(cd "$(dirname "$(realpath "$0")")" && pwd)"
P="$HERE/profile.sh"
W="$(mktemp -d)"; trap 'rm -rf "$W"' EXIT
pass=0; fail=0
expect() { if [ "$2" = "$3" ]; then echo "PASS $1 (exit $3)"; pass=$((pass+1)); else echo "FAIL $1 (expected $2, got $3)"; fail=$((fail+1)); fi; }
ok() { if eval "$2"; then echo "PASS $1"; pass=$((pass+1)); else echo "FAIL $1"; fail=$((fail+1)); fi; }
run() { local rc=0; AGENT_PROFILE="$W/p.json" bash "$P" "$@" > "$W/out" 2> "$W/err" || rc=$?; echo "$rc"; }

cat > "$W/valid.json" <<'EOF'
{
  "schema": "agent-profile/1",
  "$comment": "test",
  "repository": "atseandco/cloud-platform",
  "logins": { "agent": "atseandco-dev-agents[bot]", "maintainer": "michaelatsey" },
  "decisions_index": "docs/decisions/index.md",
  "issues": { "convention": "docs/issues-convention.md", "classification": "native-types", "labels": [] },
  "protected_paths": [
    { "class": 9, "patterns": ["**"] },
    { "class": 6, "patterns": [".claude/**", ".github/**"], "$comment": "kept" }
  ],
  "verification": [
    { "paths": ["**/*.tf"], "commands": ["tofu fmt -check -recursive", "tofu init -backend=false", "tofu validate"] },
    { "paths": ["apps/api/**"], "instructions": "apps/api/CLAUDE.md" }
  ],
  "run_bounds": { "attempts_per_issue": 3, "main_moved_free_stops_per_issue": 2, "minutes_per_run": 180, "minutes_per_codex_review": 15 }
}
EOF
variant() { jq "$1" "$W/valid.json" > "$W/p.json"; }

# 1. a valid profile
cp "$W/valid.json" "$W/p.json"
expect "check: valid" 0 "$(run check)"
ok "check: says valid" 'grep -qF "profile: valid" "$W/out"'
# 2. without AGENT_PROFILE, the profile is the one at the work tree's root, from any directory
T="$W/tree"; git init -q "$T"; mkdir -p "$T/.claude" "$T/sub"
rc=0; ( cd "$T/sub" && env -u AGENT_PROFILE bash "$P" check ) >/dev/null 2>&1 || rc=$?
expect "check: a work tree without a profile" 3 "$rc"
cp "$W/valid.json" "$T/.claude/agent-profile.json"
rc=0; ( cd "$T/sub" && env -u AGENT_PROFILE bash "$P" check ) >/dev/null 2>&1 || rc=$?
expect "check: found at the work tree's root by default" 0 "$rc"
# 3. each invalid case stops with 3 and names the key
bad() { # name jq-filter key-named
  variant "$2"; local rc; rc="$(run check)"
  if [ "$rc" = 3 ] && grep -qF -- "$3" "$W/err"; then echo "PASS invalid: $1"; pass=$((pass+1))
  else echo "FAIL invalid: $1 (exit $rc, $(head -c 200 "$W/err"))"; fail=$((fail+1)); fi
}
bad "unknown key"            '.extra = 1'                                  'extra'
bad "missing key"            'del(.decisions_index)'                       'decisions_index'
bad "schema version"         '.schema = "agent-profile/2"'                 'schema'
bad "repository shape"       '.repository = "cloud-platform"'              'repository'
bad "empty agent login"      '.logins.agent = ""'                          'logins.agent'
bad "unknown logins key"     '.logins.owner = "x"'                         'logins.owner'
bad "absolute path"          '.decisions_index = "/etc/passwd"'            'decisions_index'
bad "path escaping the root" '.issues.convention = "../x.md"'              'issues.convention'
bad "classification"         '.issues.classification = "tags"'             'issues.classification'
bad "labels not strings"     '.issues.labels = [1]'                        'issues.labels'
bad "class out of range"     '.protected_paths[0].class = 10'              'protected_paths[0].class'
bad "no protected pattern"   '.protected_paths = []'                       'protected_paths'
bad "empty pattern list"     '.protected_paths[1].patterns = []'           'protected_paths[1].patterns'
bad "verification empty"     '.verification = []'                          'verification'
bad "rule with both"         '.verification[1].commands = ["x"]'           'verification[1]'
bad "rule with neither"      '.verification[0] |= del(.commands)'          'verification[0]'
bad "rule without paths"     '.verification[0].paths = []'                 'verification[0].paths'
bad "bound negative"         '.run_bounds.minutes_per_run = -1'            'run_bounds.minutes_per_run'
bad "bound not integer"      '.run_bounds.attempts_per_issue = 2.5'        'run_bounds.attempts_per_issue'
bad "bound missing"          '.run_bounds |= del(.minutes_per_codex_review)' 'run_bounds.minutes_per_codex_review'
bad "free stops missing"     '.run_bounds |= del(.main_moved_free_stops_per_issue)' 'run_bounds.main_moved_free_stops_per_issue'
bad "free stops not integer" '.run_bounds.main_moved_free_stops_per_issue = "2"' 'run_bounds.main_moved_free_stops_per_issue'
printf 'not json' > "$W/p.json"
expect "check: not JSON" 3 "$(run check)"
rm -f "$W/p.json"
expect "check: no profile" 3 "$(run check)"
ok "check: no profile, says where" 'grep -qF "$W/p.json" "$W/err"'
# 4. get: a value, raw for a string, JSON otherwise; a refused read of an invalid profile
cp "$W/valid.json" "$W/p.json"
expect "get repository" 0 "$(run get repository)"
ok "get repository: raw" '[ "$(cat "$W/out")" = "atseandco/cloud-platform" ]'
run get run_bounds.attempts_per_issue >/dev/null
ok "get a bound" '[ "$(cat "$W/out")" = 3 ]'
run get logins.agent >/dev/null
ok "get the agent login" '[ "$(cat "$W/out")" = "atseandco-dev-agents[bot]" ]'
expect "get an unknown key" 3 "$(run get nothing.here)"
variant '.extra = 1'
expect "get from an invalid profile" 3 "$(run get repository)"
# 5. patterns: one "class pattern" per line, in the profile's order
cp "$W/valid.json" "$W/p.json"
run patterns >/dev/null
ok "patterns" '[ "$(cat "$W/out")" = "$(printf "9 **\n6 .claude/**\n6 .github/**")" ]'
# 6. verify: the rules a list of changed paths triggers, one JSON object per line
printf 'main.tf\nmodules/dns/records.tf\nREADME.md\n' > "$W/changed"
rc=0; AGENT_PROFILE="$W/p.json" bash "$P" verify < "$W/changed" > "$W/out" 2>&1 || rc=$?
expect "verify" 0 "$rc"
ok "verify: the tofu rule once" '[ "$(wc -l < "$W/out")" = 1 ] && [ "$(jq -r ".commands[0]" "$W/out")" = "tofu fmt -check -recursive" ]'
printf 'apps/api/src/A.cs\n' | AGENT_PROFILE="$W/p.json" bash "$P" verify > "$W/out" 2>&1
ok "verify: an instructions rule" '[ "$(jq -r .instructions "$W/out")" = "apps/api/CLAUDE.md" ]'
printf 'docs/x.md\n' | AGENT_PROFILE="$W/p.json" bash "$P" verify > "$W/out" 2>&1
ok "verify: no rule, nothing printed" '[ ! -s "$W/out" ]'
expect "unknown command" 2 "$(run frobnicate)"
# 7. outside any git work tree, AGENT_PROFILE unset: each command that reads the profile stops with
#    3 and that reason alone on stderr, nothing on stdout
mkdir "$W/no-tree"
ok "outside a work tree: the directory is in none" '! git -C "$W/no-tree" rev-parse --show-toplevel >/dev/null 2>&1'
for c in check "get repository" patterns verify; do
  rc=0; ( cd "$W/no-tree" && env -u AGENT_PROFILE bash "$P" $c < /dev/null ) > "$W/out" 2> "$W/err" || rc=$?
  expect "outside a work tree: $c" 3 "$rc"
  ok "outside a work tree: $c, the reason alone on stderr, nothing on stdout" \
    '[ "$(cat "$W/err")" = "profile: not inside a git work tree, and AGENT_PROFILE is not set" ] && [ ! -s "$W/out" ]'
done

# 8. files: every file the skill reads exists in the work tree (issue #9); each missing one is named
F="$W/files"; git init -q "$F"; mkdir -p "$F/.claude" "$F/.github" "$F/docs/decisions" "$F/apps/api" "$F/sub"
cp "$W/valid.json" "$F/.claude/agent-profile.json"
for f in .github/pull_request_template.md docs/decisions/index.md docs/issues-convention.md apps/api/CLAUDE.md AGENTS.md CLAUDE.md; do
  echo x > "$F/$f"
done
TPL="$F/.github/pull_request_template.md"
printf '## Summary\n\n## Verification\n\n## Review\n\n## Closing\n' > "$TPL"
files() { local rc=0; ( cd "$F/sub" && env -u AGENT_PROFILE bash "$P" files ) > "$W/out" 2> "$W/err" || rc=$?; echo "$rc"; }
expect "files: all present" 0 "$(files)"
ok "files: says so" 'grep -qF "files: present" "$W/out"'
for f in .github/pull_request_template.md docs/decisions/index.md docs/issues-convention.md apps/api/CLAUDE.md AGENTS.md CLAUDE.md; do
  mv "$F/$f" "$F/$f.away"
  rc="$(files)"
  if [ "$rc" = 3 ] && grep -qF -- "files: missing $f" "$W/err"; then echo "PASS files: missing $f, named"; pass=$((pass+1))
  else echo "FAIL files: missing $f (exit $rc, $(head -c 200 "$W/err"))"; fail=$((fail+1)); fi
  mv "$F/$f.away" "$F/$f"
done
rm "$F/AGENTS.md" "$F/docs/decisions/index.md"
expect "files: two missing" 3 "$(files)"
ok "files: both named" 'grep -qF "files: missing docs/decisions/index.md" "$W/err" && grep -qF "files: missing AGENTS.md" "$W/err"'
echo x > "$F/AGENTS.md"; mkdir "$F/docs/decisions/index.md"
expect "files: a directory in place of a file" 3 "$(files)"
rmdir "$F/docs/decisions/index.md"; echo x > "$F/docs/decisions/index.md"
jq '.decisions_index = "docs/none.md"' "$W/valid.json" > "$F/.claude/agent-profile.json"
expect "files: the profile's own decisions index" 3 "$(files)"
ok "files: names the profile's path" 'grep -qF "files: missing docs/none.md" "$W/err"'
jq '.extra = 1' "$W/valid.json" > "$F/.claude/agent-profile.json"
expect "files: an invalid profile" 3 "$(files)"

# 9. files: the pull request template holds the headings the skill relies on (issue #17)
cp "$W/valid.json" "$F/.claude/agent-profile.json"; cp "$TPL" "$W/tpl.md"
expect "template: the three headings" 0 "$(files)"
for h in Verification Review Closing; do
  grep -vxF "## $h" "$W/tpl.md" > "$TPL"
  expect "template: without ## $h" 3 "$(files)"
  ok "template: ## $h named, and it alone" \
    '[ "$(grep -c "^files: " "$W/err")" = 1 ] && grep -qxF "files: missing heading \"## $h\" in .github/pull_request_template.md" "$W/err"'
done
printf '### Verification\n## Reviewers\nSee ## Closing\n' > "$TPL"
expect "template: headings that only look like them" 3 "$(files)"
ok "template: each of the three named" '[ "$(grep -c "^files: missing heading" "$W/err")" = 3 ]'
sed 's/$/  \r/' "$W/tpl.md" > "$TPL"
expect "template: CRLF and trailing spaces" 0 "$(files)"
rm "$TPL"
expect "template: missing" 3 "$(files)"
ok "template: missing, its headings not named too" '[ "$(grep -c "^files: " "$W/err")" = 1 ]'
REF="$HERE/../../templates/pull_request_template.md"
cp "$REF" "$TPL" 2>/dev/null
expect "template: the plugin's reference passes" 0 "$(files)"
ok "reference template: its headings, in order" \
  '[ "$(grep "^## " "$REF" 2>/dev/null | paste -sd"|" -)" = "## Summary|## To weigh before merging|## Problem solved|## Verification|## Review|## Closing" ]'
ok "reference template: one box, unticked, under Review" \
  '[ "$(grep -cE "^- \[.\]" "$REF" 2>/dev/null)" = 1 ] && sed -n "/^## Review/,/^## Closing/p" "$REF" | grep -qE "^- \[ \]"'

# 10. verify <ref>: the paths changed since a commit, without a pipe (issue #17)
V="$W/verify"; git init -q -b main "$V"; mkdir -p "$V/.claude" "$V/apps/api" "$V/sub"
cp "$W/valid.json" "$V/.claude/agent-profile.json"; echo a > "$V/apps/api/a.cs"
git -C "$V" add -A; git -C "$V" -c user.name=t -c user.email=t@example.invalid commit -q -m one
ver() { local rc=0; ( cd "$V/sub" && env -u AGENT_PROFILE bash "$P" verify "$@" < /dev/null ) > "$W/out" 2> "$W/err" || rc=$?; echo "$rc"; }
expect "verify main: nothing changed" 0 "$(ver main)"
ok "verify main: nothing changed, nothing printed" '[ ! -s "$W/out" ]'
echo b > "$V/apps/api/a.cs"
expect "verify main: a change of the work tree" 0 "$(ver main)"
ok "verify main: its rule" '[ "$(jq -r .instructions "$W/out")" = "apps/api/CLAUDE.md" ]'
expect "verify: an unknown commit" 2 "$(ver no-such-ref)"
expect "verify: an option in place of a commit" 2 "$(ver --stat)"
expect "verify: two arguments" 2 "$(ver main main)"

# 11. business_process: optional, and checked when it is there (issue #12)
BPK='.business_process = {"directory": "docs/business-processes", "domain": "docs/domain", "situations": ["no network"], "forbidden_terms": []}'
variant "$BPK"; expect "business_process: valid" 0 "$(run check)"
run get business_process.directory >/dev/null; ok "business_process: read" '[ "$(cat "$W/out")" = docs/business-processes ]'
cp "$W/valid.json" "$W/p.json"; expect "business_process: a profile without it stays valid" 0 "$(run check)"
expect "business_process: absent, get says so" 3 "$(run get business_process)"
bad "business_process: not an object"      '.business_process = "x"'                      'business_process'
bad "business_process: unknown key"        "$BPK | .business_process.owner = \"x\""       'business_process.owner'
bad "business_process: missing directory"  "$BPK | del(.business_process.directory)"      'business_process.directory'
bad "business_process: absolute domain"    "$BPK | .business_process.domain = \"/d\""     'business_process.domain'
bad "business_process: no situation"       "$BPK | .business_process.situations = []"     'business_process.situations'
bad "business_process: a term not a string" "$BPK | .business_process.forbidden_terms = [1]" 'business_process.forbidden_terms'
bad "an unknown key beside it"             "$BPK | .business_processes = {}"              'business_processes: unknown key'

# 12. sensitive_areas: optional, and checked when it is there (issue #13)
SAK='.sensitive_areas = [{"paths": ["src/auth/**"], "stake": "who may do what", "$comment": "kept"}, {"paths": ["billing/**", "*.pay"], "stake": "money"}]'
variant "$SAK"; expect "sensitive_areas: valid" 0 "$(run check)"
run get sensitive_areas >/dev/null; ok "sensitive_areas: read" '[ "$(jq -r ".[1].stake" "$W/out")" = money ]'
cp "$W/valid.json" "$W/p.json"; expect "sensitive_areas: a profile without it stays valid" 0 "$(run check)"
bad "sensitive_areas: not a list"        '.sensitive_areas = {}'                          'sensitive_areas'
bad "sensitive_areas: an empty list"     '.sensitive_areas = []'                          'sensitive_areas'
bad "sensitive_areas: not an object"     '.sensitive_areas = ["src/**"]'                  'sensitive_areas[0]'
bad "sensitive_areas: no path"           "$SAK | .sensitive_areas[1].paths = []"          'sensitive_areas[1].paths'
bad "sensitive_areas: paths missing"     "$SAK | del(.sensitive_areas[0].paths)"          'sensitive_areas[0].paths'
bad "sensitive_areas: stake missing"     "$SAK | del(.sensitive_areas[0].stake)"          'sensitive_areas[0].stake'
bad "sensitive_areas: a blank stake"     "$SAK | .sensitive_areas[0].stake = \" \""       'sensitive_areas[0].stake'
bad "sensitive_areas: an unknown key"    "$SAK | .sensitive_areas[0].severity = \"high\"" 'sensitive_areas[0].severity'

# 12b. critical_areas: optional, in the form of sensitive_areas (issue #41)
CAK='.critical_areas = [{"paths": ["src/auth/**"], "stake": "who may do what", "$comment": "kept"}]'
variant "$CAK"; expect "critical_areas: valid, without sensitive_areas" 0 "$(run check)"
variant "$CAK | $SAK"; expect "critical_areas: valid beside sensitive_areas" 0 "$(run check)"
bad "critical_areas: an empty list"     '.critical_areas = []'                       'critical_areas'
bad "critical_areas: paths missing"     "$CAK | del(.critical_areas[0].paths)"       'critical_areas[0].paths'
bad "critical_areas: a blank stake"     "$CAK | .critical_areas[0].stake = \" \""    'critical_areas[0].stake'
bad "critical_areas: never a model"     "$CAK | .critical_areas[0].model = \"m\""    'critical_areas[0].model'

# 13. shared_resources: optional, and checked when it is there (issue #19)
SRK='.shared_resources = [{"name": "migration-number", "what": "the next script", "paths": ["db/**"], "$comment": "kept"}, {"name": "staging", "what": "one environment"}]'
variant "$SRK"; expect "shared_resources: valid, with and without paths" 0 "$(run check)"
run get shared_resources >/dev/null; ok "shared_resources: read" '[ "$(jq -r ".[1].name" "$W/out")" = staging ]'
cp "$W/valid.json" "$W/p.json"; expect "shared_resources: a profile without it stays valid" 0 "$(run check)"
bad "shared_resources: not a list"       '.shared_resources = {}'                         'shared_resources'
bad "shared_resources: an empty list"    '.shared_resources = []'                         'shared_resources'
bad "shared_resources: not an object"    '.shared_resources = ["staging"]'                'shared_resources[0]'
bad "shared_resources: name missing"     "$SRK | del(.shared_resources[0].name)"          'shared_resources[0].name'
bad "shared_resources: a name in capitals" "$SRK | .shared_resources[0].name = \"Next number\"" 'shared_resources[0].name'
bad "shared_resources: named none"       "$SRK | .shared_resources[1].name = \"none\""    'shared_resources[1].name'
bad "shared_resources: a name twice"     "$SRK | .shared_resources[1].name = \"migration-number\"" 'shared_resources'
bad "shared_resources: a blank what"     "$SRK | .shared_resources[1].what = \" \""       'shared_resources[1].what'
bad "shared_resources: no path"          "$SRK | .shared_resources[0].paths = []"         'shared_resources[0].paths'
bad "shared_resources: an unknown key"   "$SRK | .shared_resources[0].owner = \"x\""      'shared_resources[0].owner'
# 14. review_topics: optional, and checked when it is there (issue #14)
RTK='.review_topics = {"$comment": "kept", "quality-rules": ["**/lint.config.js"], "silent-failures": ["src/**"], "tests": ["tests/**"], "database": ["db/**"], "accessibility": ["ui/**"]}'
variant "$RTK"; expect "review_topics: valid, with every topic" 0 "$(run check)"
run get review_topics >/dev/null; ok "review_topics: read" '[ "$(jq -r ".database[0]" "$W/out")" = "db/**" ]'
variant '.review_topics = {"tests": ["tests/**"]}'; expect "review_topics: one topic is enough" 0 "$(run check)"
cp "$W/valid.json" "$W/p.json"; expect "review_topics: a profile without it stays valid" 0 "$(run check)"
bad "review_topics: not an object"       '.review_topics = ["tests"]'                     'review_topics: not'
bad "review_topics: empty"               '.review_topics = {}'                            'review_topics: not'
bad "review_topics: only a comment"      '.review_topics = {"$comment": "x"}'             'review_topics: not'
bad "review_topics: an unknown topic"    '.review_topics = {"speed": ["**"]}'             'review_topics.speed: unknown topic'
bad "review_topics: no path"             "$RTK | .review_topics.tests = []"               'review_topics.tests'
bad "review_topics: paths not a list"    "$RTK | .review_topics.database = \"db/**\""     'review_topics.database'
bad "review_topics: a path not a string" "$RTK | .review_topics.accessibility = [1]"      'review_topics.accessibility'
# 15. board: optional, and checked when it is there
BDK='.board = {"$comment": "kept", "feature": "story", "priorities": ["urgent", "low"], "by_hand": "by-hand", "headings": ["Goal"]}'
variant "$BDK"; expect "board: valid, with every key" 0 "$(run check)"
variant '.board = {"priorities": ["urgent"]}'; expect "board: one key is enough" 0 "$(run check)"
bad "board: not an object"               '.board = ["story"]'                             'board: not'
bad "board: only a comment"              '.board = {"$comment": "x"}'                     'board: not'
bad "board: an unknown key"              "$BDK | .board.owner = \"x\""                    'board.owner'
bad "board: an empty mark"               "$BDK | .board.feature = \"\""                   'board.feature'
bad "board: no priority"                 "$BDK | .board.priorities = []"                  'board.priorities'
bad "board: headings not a list"         "$BDK | .board.headings = \"Goal\""              'board.headings'
cp "$W/valid.json" "$W/p.json"; run regex 'a/**' 'b/*.cs' > /dev/null
ok "regex: several globs, one per line" '[ "$(cat "$W/out")" = "^a/.*$"$'"'\\n'"'"^b/[^/]*\\.cs$" ]'

# 15b. launch_limits: optional, and checked when it is there (atseandco/agent-delivery#48)
LIM='.shared_resources = [{"name": "staging", "what": "the one staging"}] | .launch_limits = {"$comment": "kept", "in_progress": 3, "exclusive": ["staging"]}'
variant "$LIM"; expect "launch_limits: valid, with both keys" 0 "$(run check)"
variant '.launch_limits = {"in_progress": 1}'; expect "launch_limits: one key is enough" 0 "$(run check)"
bad "launch_limits: not an object"        '.launch_limits = 3'                              'launch_limits: not'
bad "launch_limits: only a comment"       '.launch_limits = {"$comment": "x"}'              'launch_limits: not'
bad "launch_limits: an unknown key"       "$LIM | .launch_limits.sessions = 2"              'launch_limits.sessions'
bad "launch_limits: no work at all"       "$LIM | .launch_limits.in_progress = 0"           'launch_limits.in_progress'
bad "launch_limits: exclusive, empty"     "$LIM | .launch_limits.exclusive = []"            'launch_limits.exclusive'
bad "launch_limits: a resource that the profile does not declare" "$LIM | .launch_limits.exclusive = [\"port\"]" 'launch_limits.exclusive: "port"'

# 16. risk_classes and deployments: optional, and checked when they are there (issue #47)
RC='.risk_classes = [{"class": 4, "patterns": ["db/**"]}, {"$comment": "kept", "class": 1, "patterns": ["docs/**"]}]'
variant "$RC"; expect "risk_classes: valid" 0 "$(run check)"
bad "risk_classes: not a list"           '.risk_classes = {}'                              'risk_classes: not'
bad "risk_classes: empty"                '.risk_classes = []'                              'risk_classes: not'
bad "risk_classes: an unknown class"     "$RC | .risk_classes[0].class = 10"               'risk_classes[0].class'
bad "risk_classes: no pattern"           "$RC | .risk_classes[1].patterns = []"            'risk_classes[1].patterns'
bad "risk_classes: an unknown key"       "$RC | .risk_classes[0].stake = \"x\""            'risk_classes[0].stake'
variant '.deployments = ["staging"]'; expect "deployments: valid" 0 "$(run check)"
bad "deployments: empty"                 '.deployments = []'                               'deployments: not'
bad "deployments: not names"             '.deployments = [1]'                              'deployments: not'

# ---- technologies (atseandco/agent-delivery#82) ----------------------------------------------------------------------
TE='.technologies = [{name: "nextjs", root: "web/app", paths: ["web/**"], measure: "pnpm measure"}]'
variant "$TE"; expect "technologies: valid" 0 "$(run check)"
variant "$TE | .technologies += [.technologies[0] | .root = \".\"]"; expect "technologies: the same name at another root, the work tree's own" 0 "$(run check)"
bad "technologies: not a list"           '.technologies = {}'                              'technologies: not'
bad "technologies: empty"                '.technologies = []'                              'technologies: not'
bad "technologies: not an object"        '.technologies = ["nextjs"]'                      'technologies[0]: not an object'
bad "technologies: unknown name"         "$TE | .technologies[0].name = \"cobol\""         'technologies[0].name: "cobol", unknown technology, expected one of nextjs'
for k in name root paths measure; do bad "technologies: no $k" "$TE | del(.technologies[0].$k)" "technologies[0].$k: missing"; done
bad "technologies: unknown key"          "$TE | .technologies[0].ceiling = 1"              'technologies[0].ceiling: unknown key'
for v in /etc ../x a/../b web/ ./web ""; do bad "technologies: root $v" "$TE | .technologies[0].root = \"$v\"" 'technologies[0].root: not'; done
bad "technologies: no glob"              "$TE | .technologies[0].paths = []"               'technologies[0].paths: not'
for v in '/web/**' '../web/**' 'web/../x/**' './web/**' 'web//**' 'web/' 'web/**\nx'; do bad "technologies: glob $v" "$TE | .technologies[0].paths = [\"docs/**\", \"$v\"]" 'technologies[0].paths: not'; done
bad "technologies: a blank measure"      "$TE | .technologies[0].measure = \"  \""         'technologies[0].measure: not'
bad "technologies: a measure on two lines" "$TE | .technologies[0].measure = \"a\\nb\""   'technologies[0].measure: not'
bad "technologies: twice at a root"      "$TE | .technologies += .technologies"            'technologies: nextjs at web/app twice'

echo "== $pass passed, $fail failed"
[ "$fail" -eq 0 ]
