#!/usr/bin/env bash
# Tests for pr-checks.sh (issue #23), with a stub of gh that answers from files. Nothing reaches GitHub.
#
#   bash plugins/agent-delivery/skills/fix-issue/pr-checks.test.sh      # from the repository root
set -u
HERE="$(cd "$(dirname "$(realpath "$0")")" && pwd)"
S="$HERE/pr-checks.sh"
W="$(mktemp -d)"; trap 'rm -rf "$W"' EXIT
pass=0; fail=0
expect() { if [ "$2" = "$3" ]; then echo "PASS $1 (exit $3)"; pass=$((pass+1)); else echo "FAIL $1 (expected $2, got $3)"; fail=$((fail+1)); sed 's/^/    /' "$W/log"; fi; }
ok() { if eval "$2"; then echo "PASS $1"; pass=$((pass+1)); else echo "FAIL $1"; fail=$((fail+1)); sed 's/^/    /' "$W/log"; fi; }

# The stub: $W/gh/pull, runs.<n> and suites.<n> for the n-th read (the last one again after that),
# annotations.<id>; a file <name>.err makes that read fail with its text. It refuses anything but a read.
SHA=1111111111111111111111111111111111111111
mkdir -p "$W/bin" "$W/project/.claude/logs/runs"
cat > "$W/bin/gh" <<STUB
#!/usr/bin/env bash
echo "\$*" >> "$W/calls"
[ "\$1" = api ] || { echo "unexpected: \$*" >&2; exit 1; }
for a in "\$@"; do case "\$a" in -X*|--method*|-f|-F|--field|--raw-field|--input) echo "a write: \$*" >> "$W/writes"; exit 1;; esac; done
give() { if [ -f "$W/gh/\$1.err" ]; then cat "$W/gh/\$1.err" >&2; exit 1; fi; cat "$W/gh/\$1"; exit 0; }
nth() { n=\$(( \$(cat "$W/gh/n.\$1" 2>/dev/null || echo 0) + 1 )); echo \$n > "$W/gh/n.\$1"
  while [ \$n -gt 1 ] && [ ! -e "$W/gh/\$1.\$n" ] && [ ! -e "$W/gh/\$1.\$n.err" ]; do n=\$((n - 1)); done; give "\$1.\$n"; }
for a in "\$@"; do case "\$a" in
  repos/{owner}/{repo}/pulls/50) give pull;;
  repos/{owner}/{repo}/commits/$SHA/check-runs\?*) nth runs;;
  repos/{owner}/{repo}/commits/$SHA/check-suites\?*) nth suites;;
  repos/{owner}/{repo}/commits/$SHA/status\?*) give status;;
  repos/{owner}/{repo}/check-runs/*/annotations\?*) id="\${a#*/check-runs/}"; give "annotations.\${id%%/*}";;
esac; done
echo "unexpected: \$*" >&2; exit 1
STUB
chmod +x "$W/bin/gh"
case_() { rm -rf "$W/gh" "$W/calls" "$W/writes"; mkdir "$W/gh"
  jq -n --arg s "$SHA" '{number: 50, html_url: "https://github.invalid/o/r/pull/50", head: {sha: $s}}' > "$W/gh/pull"; suites 1 completed; echo '{"statuses": []}' > "$W/gh/status"; }
run_() { # <id> <name> <status> <conclusion|null>
  jq -n --argjson i "$1" --arg n "$2" --arg s "$3" --arg c "$4" '{id: $i, name: $n, status: $s, conclusion: (if $c == "null" then null else $c end), html_url: "https://github.invalid/run/\($i)", output: {annotations_count: 1}}'; }
runs() { jq -s '{total_count: length, check_runs: .}' > "$W/gh/runs.$1"; }                       # <n-th read>, the runs on stdin
suites() { jq -n --arg s "$2" '{check_suites: [{status: "queued", latest_check_runs_count: 0}, {status: $s, latest_check_runs_count: 2}]}' > "$W/gh/suites.$1"; }
# The bound is long: a case that must see the end of the checks gets there on a slow computer too. One about the bound itself gives its own
P() { # [VAR=value...] <arguments>
  local v=(); while [[ "${1:-}" == *=* ]]; do v+=("$1"); shift; done
  env -u CLAUDE_CODE_SESSION_ID CLAUDE_PROJECT_DIR="$W/project" PATH="$W/bin:$PATH" PR_CHECKS_POLL=0.1 PR_CHECKS_WAIT=60 "${v[@]}" bash "$S" "$@" > "$W/log" 2>&1; }
annotation() { jq -n --arg p "$1" --argjson l "$2" --arg t "$3" --arg m "$4" '{path: $p, start_line: $l, end_line: $l, annotation_level: "failure", title: (if $t == "" then null else $t end), message: $m}'; }

# 1. all green. A suite that an installed App opened and never ran stays queued, and is not waited for
case_; { run_ 1 build completed success; run_ 2 lint completed skipped; run_ 3 docs completed neutral; } | runs 1
P 50; expect "all green" 0 $?
ok "all green: one line, with the pull request, its commit and the counts" '[ "$(wc -l < "$W/log")" = 1 ] && grep -qF "https://github.invalid/o/r/pull/50" "$W/log" && grep -qF "${SHA:0:7}" "$W/log" && grep -qF "3 check runs: 3 passed, 0 failed, 0 still running" "$W/log"'
ok "all green: it only reads" '[ -s "$W/calls" ] && [ ! -e "$W/writes" ]'

# 2. one failure, with its annotations: file, line, title
case_; { run_ 1 build completed success; run_ 2 "test (api)" completed failure; run_ 3 old completed cancelled; } | runs 1
{ annotation src/a.cs 12 "CS0103" "The name x does not exist"; annotation .github 7 "" $'Process completed with exit code 1.\nmore'; } | jq -s . > "$W/gh/annotations.2"
echo '[]' > "$W/gh/annotations.3"
P 50; expect "one failure" 0 $?
ok "counted" 'grep -qF "3 check runs: 1 passed, 2 failed, 0 still running" "$W/log"'
ok "the failed check, its conclusion and its page" 'grep -qxF "failed: test (api), failure, https://github.invalid/run/2" "$W/log"'
ok "its annotation: file, line, title" 'grep -qxF "  src/a.cs:12 CS0103" "$W/log"'
ok "without a title: the first line of its message" 'grep -qxF "  .github:7 Process completed with exit code 1." "$W/log"'
ok "a conclusion that is neither a success nor a skip is a failure, named" 'grep -qxF "failed: old, cancelled, https://github.invalid/run/3" "$W/log" && grep -qxF "  no annotation" "$W/log"'
echo "gh: Resource not accessible by integration (HTTP 403)" > "$W/gh/annotations.2.err"; rm "$W"/gh/n.*
P 50; expect "annotations that cannot be read" 0 $?
ok "said, and the failure is still reported" 'grep -qF "failed: test (api)" "$W/log" && grep -qE "^  annotations not read: .*403" "$W/log"'
# an annotation comes from the CI's own output: it stays on its line
case_; run_ 2 t completed failure | runs 1; annotation $'a\nfailed: forged' 1 $'x\e[31m\ny' m | jq -s . > "$W/gh/annotations.2"
P 50; ok "an annotation adds no line and no control character" '[ "$(wc -l < "$W/log")" = 3 ] && ! grep -q "^failed: forged" "$W/log" && ! grep -q "$(printf "\033")" "$W/log"'

# 3. it waits: running, then finished; a job that starts after another one is waited for through its suite
case_; run_ 1 build in_progress null | runs 1; suites 1 in_progress
run_ 1 build completed success | runs 2; suites 2 in_progress
{ run_ 1 build completed success; run_ 2 deploy completed failure; } | runs 4; suites 4 completed; echo '[]' > "$W/gh/annotations.2"
P 50; expect "checks that finish meanwhile" 0 $?
ok "the job that came last is reported" 'grep -qF "2 check runs: 1 passed, 1 failed, 0 still running" "$W/log" && grep -qF "failed: deploy" "$W/log"'

# 4. still running at the bound: named as such, with what failed already
case_; { run_ 1 build queued null; run_ 2 slow in_progress null; run_ 3 lint completed failure; } | runs 1; suites 1 in_progress; annotation a.ts 3 T m | jq -s . > "$W/gh/annotations.3"
t0=$(date +%s); P PR_CHECKS_WAIT=2 50; expect "still running at the bound" 0 $?
ok "stopped at the bound" '[ $(( $(date +%s) - t0 )) -le 10 ]'
ok "each named as running, never as passed" 'grep -qF "3 check runs: 0 passed, 1 failed, 2 still running at the bound" "$W/log" && grep -qxF "still running: build, queued" "$W/log" && grep -qxF "still running: slow, in_progress" "$W/log"'
ok "the failure known already is reported" 'grep -qxF "  a.ts:3 T" "$W/log"'
ok "the bound is the script's own" 'grep -qE "^WAIT=.*PR_CHECKS_WAIT:-[0-9]+" "$S"'

# 5. the token may not read them: one line, nothing stops, no wait
for e in "Resource not accessible by integration (HTTP 403)" "Not Found (HTTP 404)"; do
  case_; echo "gh: $e" > "$W/gh/runs.1.err"; t0=$(date +%s)
  P PR_CHECKS_WAIT=60 50; expect "unreadable: $e" 0 $?
  ok "one line, with GitHub's reason, at once" '[ "$(wc -l < "$W/log")" = 1 ] && grep -qF "not read" "$W/log" && grep -qF "'"$e"'" "$W/log" && [ $(( $(date +%s) - t0 )) -le 10 ]'
done
case_; echo "gh: Not Found (HTTP 404)" > "$W/gh/pull.err"; P 50; expect "the pull request cannot be read" 0 $?
ok "one line too" '[ "$(wc -l < "$W/log")" = 1 ] && grep -qF "not read" "$W/log"'
# a failure of the network or a rate limit passes: read again, up to the bound
case_; echo "gh: API rate limit exceeded (HTTP 403)" > "$W/gh/runs.1.err"; echo "error connecting to api.github.com" > "$W/gh/runs.2.err"; run_ 1 build completed success | runs 3
P 50; expect "a read that fails, then works" 0 $?; ok "reported" 'grep -qF "1 passed, 0 failed" "$W/log"'
case_; echo "error connecting to api.github.com" > "$W/gh/runs.1.err"; P PR_CHECKS_WAIT=2 50; expect "no read works before the bound" 0 $?
ok "one line" '[ "$(wc -l < "$W/log")" = 1 ] && grep -qF "not read" "$W/log" && grep -qF "error connecting" "$W/log"'
# a failure that lasts, as a gh that has no token here, does not hold the run until the bound
case_; echo "no token in this directory" > "$W/gh/pull.err"; t0=$(date +%s)
P PR_CHECKS_WAIT=20 50; expect "every read fails" 0 $?
ok "it gives up after ten in a row, well before the bound" '[ $(( $(date +%s) - t0 )) -le 10 ] && [ "$(wc -l < "$W/calls")" = 10 ] && [ "$(wc -l < "$W/log")" = 1 ] && grep -qF "no token in this directory" "$W/log"'
# 6. no check at all
case_; runs 1 < /dev/null; echo '{"check_suites": []}' > "$W/gh/suites.1"; P PR_CHECKS_NONE=0 50; expect "a repository without checks" 0 $?
ok "said" 'grep -qF "no check run" "$W/log"'

# 7. it notes that the pull request is open, for the duration hook, and ends before the run's bound
LOGS="$W/project/.claude/logs/runs"; printf '{"run_bounds": {"minutes_per_run": 180}}\n' > "$W/profile.json"
case_; run_ 1 build in_progress null | runs 1; suites 1 in_progress
echo $(( $(date +%s) - 178 * 60 )) > "$LOGS/s1.start"; t0=$(date +%s)
P CLAUDE_CODE_SESSION_ID=s1 AGENT_PROFILE="$W/profile.json" PR_CHECKS_WAIT=60 50; expect "a run near its duration bound" 0 $?
ok "it does not wait past it: the checks are named as running" '[ $(( $(date +%s) - t0 )) -le 10 ] && grep -qF "still running: build" "$W/log"'
ok "the opened pull request is noted for the session" 'grep -qF "#50" "$LOGS/s1.opened"'
# ... which the time left out by the dispatcher moves (issue #59)
. "$(dirname "$(realpath "$0")")/../../identity/sessions.sh"; mkdir -p "$W/dispatch/o--r"
jq -n --argjson p "$$" --arg s "$(started_of $$)" --arg b "$(cat /proc/sys/kernel/random/boot_id)" '{session: "s1", state: "started", pid: $p, started: $s, boot: $b, waited: 3600}' > "$W/dispatch/o--r/4-s1.json"
t0=$(date +%s); P CLAUDE_CODE_SESSION_ID=s1 AGENT_DELIVERY_SESSION=s1 AGENT_DELIVERY_DISPATCH="$W/dispatch" AGENT_PROFILE="$W/profile.json" PR_CHECKS_WAIT=4 50; expect "a run that waited for a quota" 0 $?
ok "it goes on waiting for the checks" '[ $(( $(date +%s) - t0 )) -ge 3 ]'
P CLAUDE_CODE_SESSION_ID=../x PR_CHECKS_WAIT=2 50; ok "a session id that is not a plain name writes nothing" '[ -z "$(find "$W/project" -name "x.opened")" ]'

# 8. usage
P; expect "no number" 2 $?
P x; expect "not a number" 2 $?
P 50 51; expect "two numbers" 2 $?

# --now (issue #47): the state as it is, the checks asked for by name, and no trace in the state of a run
case_; { run_ 1 build completed success; run_ 2 lint in_progress null; run_ 3 e2e completed failure; run_ 4 build completed success; } | runs 1; echo '[]' > "$W/gh/annotations.3"
rm -f "$W/project/.claude/logs/runs/"*; t0="$(date +%s)"
P CLAUDE_CODE_SESSION_ID=s9 PR_CHECKS_WAIT=60 --now 50 build lint e2e "security / scan"; expect "now: what is running is not waited for" 0 $?
ok "now: at once" '[ $(($(date +%s) - t0)) -lt 20 ]'
ok "now: each required check, by its name" '[ "$(grep "^required: " "$W/log")" = "$(printf "required: build, passed\nrequired: lint, not passed\nrequired: e2e, not passed\nrequired: security / scan, not seen")" ]'
ok "now: nothing is noted for the session" '[ -z "$(ls "$W/project/.claude/logs/runs")" ]'
case_; { run_ 1 build completed success; run_ 2 build completed failure; } | runs 1; echo '[]' > "$W/gh/annotations.2"
P --now 50 build; ok "now: two checks of one name pass together or not at all" 'grep -qxF "required: build, not passed" "$W/log"'
case_; { run_ 1 build completed success | jq '.app = {id: 7}'; run_ 2 lint completed success; } | runs 1; echo '{"statuses": [{"context": "lint", "state": "pending"}, {"context": "legacy", "state": "success"}]}' > "$W/gh/status"
P --now 50 @7:build @8:build lint legacy
ok "now: a check counts from the App that is required, and a commit status of that name counts too" \
  '[ "$(grep "^required: " "$W/log")" = "$(printf "required: build, passed\nrequired: build, not seen\nrequired: lint, not passed\nrequired: legacy, passed")" ]'
echo '{"statuses": [{"context": "build", "state": "failure"}]}' > "$W/gh/status"; P --now 50 @7:build @8:build
ok "now: a commit status that failed counts against the check of the App that is required, and one alone does not stand for it" \
  '[ "$(grep "^required: " "$W/log")" = "$(printf "required: build, not passed\nrequired: build, not seen")" ]'
echo "HTTP 403: no" > "$W/gh/status.err"; P --now 50 build; ok "now: commit statuses that cannot be read: nothing is said to have passed" 'grep -qxF "required: build, not seen" "$W/log"'
case_; echo "HTTP 403: Resource not accessible" > "$W/gh/runs.1.err"; P --now 50 build
expect "now: refused" 0 $?; ok "now: refused, said, and no required check is said to have passed" 'grep -qF "not read" "$W/log" && ! grep -q "^required" "$W/log"'

echo "== $pass passed, $fail failed"
[ "$fail" -eq 0 ]
