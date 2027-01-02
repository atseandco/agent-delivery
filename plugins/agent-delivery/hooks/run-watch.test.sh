#!/usr/bin/env bash
# Tests for what the maintainer sees of a run while it runs (issue #14): the step and the loops that run-watch.sh
# observes, and the status line that shows them (run-record.sh statusline). Each event goes through the commands that
# hooks.json gives it. A stub `gh` stands in for GitHub; nothing leaves the temporary directory.
#
#   bash plugins/agent-delivery/hooks/run-watch.test.sh      # from the repository root
set -u
PLUG="$(cd "$(dirname "$(realpath "$0")")/.." && pwd)"
W="$(mktemp -d)"; trap 'rm -rf "$W"' EXIT
export AGENT_WITHHELD_DIR="$W/withheld" GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.invalid GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.invalid
pass=0; fail=0
is() { if [ "$2" = "$3" ]; then echo "PASS $1"; pass=$((pass+1)); else printf 'FAIL %s\n  expected: %s\n  got:      %s\n' "$1" "$2" "$3"; fail=$((fail+1)); fi; }
ok() { if eval "$2"; then echo "PASS $1"; pass=$((pass+1)); else echo "FAIL $1"; fail=$((fail+1)); fi; }

P="$W/product"; L="$W/runs"; F="$PLUG/skills/fix-issue"; S="$W/scratch"; mkdir -p "$L" "$W/bin" "$S" "$P"
git init -q -b main "$P"; echo one > "$P/a.txt"; echo one > "$P/b.txt"; git -C "$P" add .; git -C "$P" commit -qm one
printf '{"logins": {"agent": "bot", "maintainer": "maint"}, "run_bounds": {"attempts_per_issue": 3, "main_moved_free_stops_per_issue": 2, "minutes_per_run": 180, "minutes_per_codex_review": 15}}\n' > "$W/profile.json"
cat > "$W/bin/gh" <<'STUB'
#!/usr/bin/env bash
case "$*" in *--jq*full_name*) echo o/r ;; *--slurp*) echo '[[]]' ;; *) echo '{}' ;; esac
STUB
chmod +x "$W/bin/gh"

# fired <event> <json>: runs each command that hooks.json gives this event, as Claude Code does
fired() {
  local cmd
  while IFS= read -r cmd; do
    env CLAUDE_PLUGIN_ROOT="$PLUG" CLAUDE_PROJECT_DIR="$P" RUN_LOG_DIR="$L" AGENT_PROFILE="$W/profile.json" PATH="${STUBS:-$W/bin}:$PATH" bash -c "$cmd" <<<"$2"
  done < <(jq -r --arg e "$1" '.hooks[$e][]?.hooks[].command | select(test("run-(record|watch)\\.sh"))' "$PLUG/hooks/hooks.json")
}
start() { fired UserPromptExpansion "$(jq -cn --arg s "$1" --arg n "$2" '{session_id: $s, command_name: "agent-delivery:fix-issue", command_args: $n}')"; }
batch() { # <session> <calls, a JSON list> [<agent_id>]
  fired PostToolBatch "$(jq -cn --arg s "$1" --argjson c "$2" --arg a "${3:-}" '{session_id: $s, hook_event_name: "PostToolBatch", tool_calls: $c} + (if $a == "" then {} else {agent_id: $a, agent_type: "Explore"} end)')"; }
one() { jq -cn --arg c "$1" --arg o "${2:-ok}" '[{tool_name: "Bash", tool_input: {command: $c}, tool_response: $o, tool_use_id: "t"}]'; }
run() { batch s1 "$(one "$@")"; }                                     # a Bash call of session s1, and what it answered
edit() { # <file> <new content>: an Edit of session s1, done before its event as it is in a session
  printf '%s\n' "$2" > "$1"; batch s1 "$(jq -cn --arg f "$1" '[{tool_name: "Edit", tool_input: {file_path: $f, old_string: "x", new_string: "y"}, tool_response: "The file has been updated"}]')"; }
line() { # <session> [<model> [<tokens of the context>]]
  env CLAUDE_PROJECT_DIR="$P" RUN_LOG_DIR="$L" "$PLUG/hooks/run-record.sh" statusline <<<"{\"session_id\":\"$1\",\"model\":{\"display_name\":\"${2:-Opus}\"},\"cost\":{\"total_cost_usd\":1.5,\"total_duration_ms\":3600000}${3:+,\"context_window\":{\"total_input_tokens\":$3\}}}"; }
TODAY='Opus · est. $1.5 · 60 min'
ago() { jq -c --argjson m "$2" '.steps[-1].began -= $m * 60' "$L/$1.watch.json" > "$W/ago" && cp "$W/ago" "$L/$1.watch.json"; }
fresh() { rm -f "$L"/*; git -C "$P" switch -q main; git -C "$P" checkout -q .; start s1 289; }

# 1. Each step from its event, in order
is "outside a run: the line of today" "$TODAY" "$(line s1)"
start s1 289
is "step 1: /fix-issue was typed" "#289 · 1 read 0 min · attempt 1/3 · $TODAY" "$(line s1)"
run "$F/profile.sh check"; run "gh issue view 289"
is "  the rest of step 1 stays there" "#289 · 1 read 0 min · attempt 1/3 · $TODAY" "$(line s1)"
step() { is "$1" "#289 · $2 0 min · attempt 1/3 · $TODAY" "$(line s1)"; }
run "$F/run-plan.sh latest 289" $'Exit code 1\nrun-plan: no Run plan comment'; step "step 2: the earlier plan is looked for, whatever its exit" "2 plan"
run "S=$S; $F/review.sh mark \$S/plan-c1-codex.in"; step "step 2: a plan review has its cycle" "2 plan c1"
run "$F/review.sh idsfile $S/plan-c2-claude.ids C --previous $S/plan-c1-claude.json"; step "step 2: the second cycle" "2 plan c2"
run "$F/review.sh pending $S/x.json $S/plan-c1-claude.json"; step "  a file of the first cycle read again does not go back" "2 plan c2"
run "$F/review.sh targeted $S claude i p $S/plan-points.json"; run "$F/review.sh scan $S/plan-targeted-claude.in"; step "step 2: a targeted check" "2 plan-targeted"
run "$F/run-plan.sh post 289 continue $S/plan.md"; step "  posting the plan is no other step" "2 plan-targeted"
git -C "$P" switch -qc feat/x; run "git fetch origin main && git switch -c feat/x origin/main"; step "step 3: the branch" "3 branch"
run "cat a.txt"; step "  a command that leaves the work tree clean is no change" "3 branch"
edit "$S/notes.md" "x"; step "  nor is a file of the scratch directory" "3 branch"
edit "$P/a.txt" "two"; step "step 4: the first change in the work tree" "4 change"
run "$F/profile.sh verify main"; step "step 6: the verification rules" "6 verify"
edit "$P/a.txt" "three"; step "  a fix while verifying stays there" "6 verify"
batch s1 '[{"tool_name":"Skill","tool_input":{"skill":"code-review"},"tool_response":"ok"}]'; step "step 7: /code-review" "7 review"
run "$F/verified-diff.sh record $S/out.txt"; step "step 6 again, by what it records" "6 verify"
run "$F/security-pass.sh prepare $S"; step "step 7: the security pass" "7 review"
run "$F/review.sh codex $S/diff-c1-codex.in $S/diff-c1-codex.json $S/diff-c1-codex $S/diff-c1-codex.ids"; step "step 7: the diff review has its cycle" "7 review c1"
run "$F/profile.sh verify main"; step "step 6 again, before the second cycle" "6 verify"
run "$F/review.sh mark $S/diff-c2-claude.in"; step "step 7: the second cycle" "7 review c2"
run "$F/profile.sh verify main"; step "step 6 seen again after the second cycle" "6 verify"
run 'git commit -F msg.txt && git push -u origin feat/x'; step "steps 8 and 9 in one command: the last one" "9 push"
is "  and both are kept" "8 commit,9 push" "$(jq -r '.steps[-2:] | map("\(.step) \(.name)") | join(",")' "$L/s1.watch.json")"
run "$F/pr-checks.sh --now 51"; step "  reading the checks is no step" "9 push"
run "$F/pr-checks.sh --opened 51" "opened: #51"; step "step 10: the pull request is noted as open" "10 opened"
run "$F/pr-checks.sh --now 51"; step "  reading its checks later moves nothing" "10 opened"
run "$F/declare-stop.sh 289 review - - \"x\"" $'Exit code 3\nnot posted'; step "a stop that was not posted is no stop" "10 opened"
run "$F/declare-stop.sh 289 reviewer-unavailable - - \"step 7; git push later\"" "declared: https://example.invalid/1"; step "a declared stop, with its reason" "10 stopped (reviewer-unavailable)"
run "$F/review.sh codex $S/diff-c2-codex.in $S/diff-c2-codex.json $S/diff-c2-codex"; step "a run that goes on after its stop" "7 review c2"

# 1b. The check of the protected paths (issue #35): each form belongs to its own step, and a run stopped on it goes on
fresh; PP="$F/protected-paths.sh approved 289"; DECLARED="declared: https://example.invalid/1"
run "$PP --file $S/plan-files.txt" "not open: infra/a.tf"; step "the check on the plan's files: step 2" "2 plan"
run "$F/declare-stop.sh 289 decision - - \"step 2\"" "$DECLARED"; step "  its stop" "10 stopped (decision)"
run "$PP --file $S/plan-files.txt" "open: infra/a.tf u"; step "  the same session goes on from the check" "2 plan"
run "git switch -c feat/w"; step "  then to the branch, without a review of the plan" "3 branch"
run "$PP --work-tree"; step "the check on the work tree: step 7" "7 review"
run "$PP --file $S/plan-files.txt"; step "  the plan's files checked again there are no step back" "7 review"
run "$F/declare-stop.sh 289 decision - - \"step 7\"" "$DECLARED"; run "$PP --work-tree"; step "  after its stop, step 7 again" "7 review"
run "$PP --base origin/main"; step "the check on the branch: step 9" "9 push"
run "$F/declare-stop.sh 289 decision - - \"step 9\"" "$DECLARED"; run "$PP --base origin/main"; step "  after its stop, step 9 again" "9 push"

# 1c. pr-checks.sh (issue #90): the form that waited, in the transcripts of earlier versions, is step 10 too; the one that reads changes nothing
fresh; git -C "$P" switch -q feat/x; run "git switch -c feat/v"; run "$F/pr-checks.sh 51" "Command running in background with ID: b1"; step "the former form: step 10" "10 opened"
is "  --now is a command that only reads" true "$(jq -nr -L "$PLUG/hooks" 'include "run-watch"; "/p/pr-checks.sh --now 51 build" | segments | reads')"
is "  and waits for nothing" false "$(jq -nr -L "$PLUG/hooks" 'include "run-watch"; "/p/pr-checks.sh --now 51" | segments | waits')"

# 2. What is no step
fresh; git -C "$P" switch -q feat/x
run "$F/run-plan.sh latest 289"
run "$(printf 'cat > %s/plan.md <<'"'EOF'"'\ngit switch -c feat/y\ngit commit -m z\nEOF\n' "$S")"; step "a command inside a here-document" "2 plan"
run "cat $F/protected-paths.sh $F/pr-checks.sh"; step "a script that is read, not run" "2 plan"
run "echo 'then git switch -c feat/y; git push'"; step "a command inside a quoted text" "2 plan"
batch s1 "$(one "$F/review.sh mark $S/diff-c1-claude.in")" agent-7; step "a subagent's call" "2 plan"
run "git switch -c feat/z"; echo changed > "$P/b.txt"; run "python3 fix.py"; step "step 4: a change made by a command, which leaves the work tree dirty" "4 change"
ago s1 12; is "the minutes since the step began, the cost and time of the session after them" "#289 · 4 change 12 min · attempt 1/3 · $TODAY" "$(line s1)"

# 3. Two sessions, a session resumed, a new run
start s2 300; batch s2 "$(one "$F/run-plan.sh latest 300")"
is "two sessions side by side: the second" "#300 · 2 plan 0 min · attempt 1/3 · $TODAY" "$(line s2)"
is "  the first is not moved" "#289 · 4 change 12 min · attempt 1/3 · $TODAY" "$(line s1)"
is "  a third, without a run, shows none" "$TODAY" "$(line s3)"
fired SessionEnd '{"session_id":"s1","reason":"other"}' 2>/dev/null; fired SessionStart '{"session_id":"s1","source":"resume"}' 2>/dev/null
is "a resumed session finds its run at its last step" "#289 · 4 change 12 min · attempt 1/3 · $TODAY" "$(line s1)"
run "$F/profile.sh verify main"; step "  and goes on from there" "6 verify"
start s1 290; is "a new run of the same session starts anew" "#290 · 1 read 0 min · attempt 1/3 · $TODAY" "$(line s1)"

# 4. The loops: each one, the ordinary case next to it, and the alert that goes away
T='cd /p; dotnet test --project X'; KO=$'Exit code 1\nboom'
fresh; run "$T | tail -5" "$KO"; run "cat log.txt"; run "$T | tail -20" "$KO"; step "a command that failed twice: no alert yet" "1 read"
run "$T > $S/log 2>&1" "$KO"
is "the same command failing a third time, nothing changed between" "LOOP 3x fails: dotnet test · #289 · 1 read 0 min · attempt 1/3 · $TODAY" "$(line s1)"
run "$T" "$KO"; ok "  the count goes on" '[[ "$(line s1)" == "LOOP 4x fails: dotnet test · "* ]]'
edit "$P/a.txt" "fixed"; step "  it goes away with an edit" "1 read"
for i in 1 2 3 4; do run "$T" "$KO"; edit "$P/a.txt" "try $i"; done; step "ordinary: a suite run again after each fix" "1 read"
for i in 1 2 3 4; do run "$T" "$KO"; run "python3 - <<'PY'
fix $i
PY"; done; step "ordinary: the same, fixed by a command" "1 read"
run "$T" "$KO"; run "$T" "$KO"; run "$T"; run "$T" "$KO"; run "$T" "$KO"; step "ordinary: it passed in between" "1 read"
fresh; for i in 1 2 3; do run "$T" "$KO"; run "pnpm lint" "$KO"; done; run "$T" "$KO"; ok "two commands that fail in turn are a loop" '[[ "$(line s1)" == "LOOP 3x fails: "* ]]'
run "$T"; run "pnpm lint"; step "  it goes away when they pass" "1 read"
for i in 1 2 3 4; do run "$T > o; echo \"exit=\$?\"" "exit=1"; done; ok "a failure that the command itself prints" '[[ "$(line s1)" == "LOOP 4x fails: dotnet test"* ]]'
run "$F/profile.sh verify main"; run "$F/verified-diff.sh record x"; ok "it goes away when another step begins" '[[ "$(line s1)" == "#289 · 6 verify"* ]]'
fresh; for i in 1 2 3 4 5; do run "gh pr checks 5" "$KO"; run "sleep 30; test -f done" "$KO"; run "flock -n l dotnet test" "$KO"; done; step "ordinary: waiting for the CI, a file or a lock" "1 read"
for i in 1 2 3 4; do run "cat log.txt" $'the log\nexit=1'; done; step "ordinary: reading a log that tells of a failure" "1 read"
for i in 1 2 3; do batch s1 "$(one "$T" "$KO")" agent-7; done; step "a subagent's failures" "1 read"

REF='PreToolUse:Bash hook error: Run guard: push. `abc` does not contain origin/main (1a2b3c4d, fetched just now). Rebase.'
fresh; run "git push" "$REF"; run "git push -u origin x" "${REF/1a2b3c4d/99887766}"; step "a guard that refused twice: no alert, and no step" "1 read"
run "git push" "$REF"; is "the same refusal a third time" "LOOP 3x refused: push · #289 · 1 read 0 min · attempt 1/3 · $TODAY" "$(line s1)"
run "git status"; ok "  a command that only reads does not end it" '[[ "$(line s1)" == "LOOP 3x"* ]]'
run "git rebase origin/main"; step "  it goes away when a command goes through" "1 read"
fresh; run "x" "$REF"; run "y" "PreToolUse:Bash hook error: Run guard: Git hooks. No."; run "z" "PreToolUse:Edit hook error: Run guard: review in progress (the reviewer subagent). No."; step "ordinary: three refusals, each for its own reason" "1 read"
fresh; for m in 181 182 183; do run "ls" "PreToolUse:Bash hook error: Run bound reached: duration. This run has lasted $m minutes; the limit is 180"; done
ok "the duration bound, met again and again" '[[ "$(line s1)" == "LOOP 3x refused: bound: duration · "* ]]'

fresh; for i in 1 2; do edit "$P/a.txt" A; edit "$P/a.txt" B; done; step "ordinary: a change taken out and put back once, as to see a test fail" "1 read"
edit "$P/a.txt" A; edit "$P/a.txt" B; is "a file that goes back and forth" "LOOP 3x back and forth: a.txt · #289 · 1 read 0 min · attempt 1/3" "$(line s1 | sed 's/ · Opus.*//; s/ · est.*//')"
edit "$P/a.txt" C; step "  it goes away with a new content" "1 read"
for i in 1 2 3 4; do edit "$P/b.txt" "good"; edit "$P/b.txt" "mutation $i"; done; step "ordinary: several mutations, each taken out" "1 read"
is "the alerts raised are kept, with their count" '{"back-and-forth":{"count":1,"repeats":3}}' "$(jq -c .alerts "$L/s1.watch.json")"

# 5. The width, a broken or missing state, a cancelled status line
fresh; run "$F/declare-stop.sh 289 reviewer-unavailable - - x" "declared: u"; for i in 1 2 3; do edit "$P/a.txt" A; edit "$P/a.txt" B; done
jq -c '.issue = 12345 | .live.what = "AVeryLongFileNameIndeed.cs" | .steps[-1].began -= 99999' "$L/s1.watch.json" > "$W/ago"; cp "$W/ago" "$L/s1.watch.json"
long="$(line s1 "A model with a very long display name (1M context)")"
ok "never more than 100 columns, the alert, the issue and the step first" '[ "${#long}" -le 100 ] && [[ "$long" == "LOOP 3x back and forth"*"#12345 · 10 stopped (reviewer-unavailable) "* ]]'
fresh; is "the size of the context, after the attempt (issue #46)" "#289 · 1 read 0 min · attempt 1/3 · context 367k · $TODAY" "$(line s1 Opus 366892)"
ok "  a long model's name goes before it does" '[[ "$(line s1 "A model with a very long display name (1M context), and more" 366892)" == *"attempt 1/3 · context 367k · est."* ]]'
echo '{"steps": [' > "$L/s1.watch.json"; is "a broken state: the line of today" "$TODAY" "$(line s1)"
run "git status"; ok "  the hook lets the call through, says so in the log, and leaves it aside" '[ "$(grep -c "run-watch.*s1.watch.json" "$L/errors.log")" = 1 ] && [ ! -e "$L/s1.watch.json" ]'
echo '{"steps": [], "issue": 1}' > "$L/s1.watch.json"; is "a state without a step: the line of today" "$TODAY" "$(line s1)"
rm "$L/s1.watch.json"; is "a missing state: the line of today" "$TODAY" "$(line s1)"
fresh; line s1 > /dev/null; before="$(cat "$L/s1.cost.json" "$L/s1.watch.json")"; mkdir -p "$W/slow"
printf '#!/usr/bin/env bash\nprintf "{\\"cost_usd\\": 9"\nexec sleep 5\n' > "$W/slow/jq"; chmod +x "$W/slow/jq"
out="$(PATH="$W/slow:$PATH" CLAUDE_PROJECT_DIR="$P" RUN_LOG_DIR="$L" timeout 0.5 "$PLUG/hooks/run-record.sh" statusline <<<'{"session_id":"s1"}')"
ok "a status line cancelled in the middle shows nothing and breaks nothing" '[ -z "$out" ] && [ "$(cat "$L/s1.cost.json" "$L/s1.watch.json")" = "$before" ]'
step "  the next one is whole" "1 read"
ok "  and nothing is left of it" '[ -z "$(find "$L" -name "*.tmp*")" ]'
cost="$(jq -c .cost_usd "$L/s1.cost.json")"; is "the cost of the session is still kept for the record" 1.5 "$cost"
ok "the status line calls neither git nor the network" '! awk "/^  statusline\)/,/^    ;;/" "$PLUG/hooks/run-record.sh" | grep -qE "\b(git|gh|curl)\b"'

# 6. A hook that fails lets the call through, in silence
quiet() { # <name>: with the tools of $STUBS
  local out rc; out="$(run "git status" 2>&1)"; rc=$?; is "$1: exit 0, nothing said" "0 " "$rc $out"; }
mkdir -p "$W/broken"; printf '#!/usr/bin/env bash\necho "jq broke" >&2\nexit 5\n' > "$W/broken/jq"; chmod +x "$W/broken/jq"; before="$(cat "$L/s1.watch.json")"
fires() { env CLAUDE_PLUGIN_ROOT="$PLUG" CLAUDE_PROJECT_DIR="$P" RUN_LOG_DIR="$1" PATH="$W/broken:$PATH" "$PLUG/hooks/run-watch.sh" <<<'{"session_id":"s1","tool_calls":[]}' 2>&1; echo "exit $?"; }
is "a tool that fails: exit 0, nothing said" "exit 0" "$(fires "$L")"
ok "  it is in the log, and the state is untouched" 'grep -q "run-watch.*jq broke\|jq broke" "$L/errors.log" && [ "$(cat "$L/s1.watch.json")" = "$before" ]'
is "no directory to write in: exit 0, nothing said" "exit 0" "$(fires /proc/nowhere)"
quiet "an ordinary call"
is "an input that is not JSON: exit 0, nothing said" "0" "$(fired PostToolBatch 'not json' 2>&1; echo $?)"
ok "hooks.json: the hook runs in the background, on each batch of calls, and on no other event" '[ "$(jq -c "[.hooks | to_entries[] | .key as \$e | .value[].hooks[] | select(.command | contains(\"run-watch.sh\")) | [\$e, .async]]" "$PLUG/hooks/hooks.json")" = "[[\"PostToolBatch\",true]]" ]'

echo "== $pass passed, $fail failed"
[ "$fail" -eq 0 ]
