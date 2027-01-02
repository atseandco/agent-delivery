#!/usr/bin/env bash
# Tests for the run bounds of issue #370: the duration hook (run-bounds.sh), the attempts
# count (attempts.sh, from saved JSON) and the argument checks of declare-stop.sh. Every
# fixture is built at runtime in a temporary directory; nothing reaches GitHub.
#
#   bash plugins/agent-delivery/hooks/run-bounds.test.sh      # from the repository root
set -u
PLUG="$(cd "$(dirname "$(realpath "$0")")/.." && pwd)"
H="$PLUG/hooks/run-bounds.sh"
A="$PLUG/skills/fix-issue/attempts.sh"
D="$PLUG/skills/fix-issue/declare-stop.sh"
W="$(mktemp -d)"; trap 'rm -rf "$W"' EXIT
export AGENT_WITHHELD_DIR="$W/withheld"
pass=0; fail=0
expect() { if [ "$2" = "$3" ]; then echo "PASS $1 (exit $3)"; pass=$((pass+1)); else echo "FAIL $1 (expected $2, got $3)"; fail=$((fail+1)); fi; }
ok() { if eval "$2"; then echo "PASS $1"; pass=$((pass+1)); else echo "FAIL $1"; fail=$((fail+1)); fi; }

P="$W/project"; mkdir -p "$P"
printf '{"logins": {"agent": "bot", "maintainer": "maint"}, "run_bounds": {"attempts_per_issue": 2, "main_moved_free_stops_per_issue": 2, "minutes_per_run": 180, "minutes_per_codex_review": 15}}\n' > "$W/bounds.json"
hook() { # mode json [bounds]
  CLAUDE_PROJECT_DIR="$P" CLAUDE_PLUGIN_ROOT="$PLUG" AGENT_PROFILE="${3:-$W/bounds.json}" bash "$H" "$1" <<<"$2"
}
tool() { printf '{"session_id":"%s","hook_event_name":"PreToolUse","tool_name":"%s","tool_input":{"command":%s}}' "$1" "$2" "$(jq -Rn --arg c "$3" '$c')"; }

# 1. SessionStart notes the start of the run
hook session-start '{"session_id":"s1","hook_event_name":"SessionStart","source":"startup"}' >"$W/1.out"; expect "session-start" 0 $?
ok "start noted" '[ -s "$P/.claude/logs/runs/s1.start" ]'
ok "session-start prints nothing into the context" '[ ! -s "$W/1.out" ]'
# 2. A resumed session keeps its start
echo 1000 > "$P/.claude/logs/runs/s1.start"
hook session-start '{"session_id":"s1","hook_event_name":"SessionStart","source":"resume"}' >/dev/null
ok "resume keeps the start" '[ "$(cat "$P/.claude/logs/runs/s1.start")" = 1000 ]'
# 3. Within the bound: the tool call goes on, with no output
date +%s > "$P/.claude/logs/runs/s2.start"
hook pre-tool-use "$(tool s2 Bash 'dotnet test')" >"$W/3.out"; expect "within the bound" 0 $?
ok "within the bound: no decision" '[ ! -s "$W/3.out" ]'
# 4. Past the bound: refused, with the bound, its value and its limit, for Claude and the user
echo $(( $(date +%s) - 181*60 )) > "$P/.claude/logs/runs/s3.start"
hook pre-tool-use "$(tool s3 Bash 'dotnet test')" >"$W/4.out"; expect "past the bound" 0 $?
ok "past the bound: deny" '[ "$(jq -r .hookSpecificOutput.permissionDecision "$W/4.out")" = deny ]'
ok "past the bound: reason names the bound, value and limit" 'jq -r .hookSpecificOutput.permissionDecisionReason "$W/4.out" | grep -qE "^Run bound reached: duration\. This run has lasted 181 minutes; the limit is 180 minutes"'
ok "past the bound: the user sees it" 'jq -r .systemMessage "$W/4.out" | grep -qF "duration 181 min, limit 180 min"'
# 5. Past the bound, any tool is refused, not only Bash
hook pre-tool-use '{"session_id":"s3","hook_event_name":"PreToolUse","tool_name":"Edit","tool_input":{"file_path":"x"}}' >"$W/5.out"
ok "past the bound: Edit refused" '[ "$(jq -r .hookSpecificOutput.permissionDecision "$W/5.out")" = deny ]'
# 6. Past the bound, the declared stop still runs
hook pre-tool-use "$(tool s3 Bash "$D 270 duration \"181 min\" \"180 min\" \"branch feat/x, step 6\"")" >"$W/6.out"; expect "declare-stop allowed" 0 $?
ok "declare-stop allowed: no decision (plain path)" '[ ! -s "$W/6.out" ]'
hook pre-tool-use "$(tool s3 Bash "bash \"$D\" 270 duration a b c")" >"$W/6.out"; expect "declare-stop allowed, quoted after bash" 0 $?
ok "declare-stop allowed: no decision" '[ ! -s "$W/6.out" ]'
# 7. ...but not chained with another command
for c in "$D 270 duration a b c; git push" \
         "$D 270 duration a b c && git push" \
         "$D 270 duration a b \"\$(git push)\"" \
         "echo $D 270 duration a b c" \
         "/tmp/skills/fix-issue/declare-stop.sh 270 duration a b c"; do
  hook pre-tool-use "$(tool s3 Bash "$c")" >"$W/7.out"
  ok "refused: $c" '[ "$(jq -r .hookSpecificOutput.permissionDecision "$W/7.out")" = deny ]'
done
# 8. No start recorded (SessionStart did not run): bounded from the first tool call
hook pre-tool-use "$(tool s4 Bash 'ls')" >/dev/null; expect "no start recorded" 0 $?
ok "start noted at the first tool call" '[ -s "$P/.claude/logs/runs/s4.start" ]'
# 9. Unreadable bounds: the tool call is refused, loudly
hook pre-tool-use "$(tool s2 Bash 'ls')" "$W/missing.json" 2>"$W/9.err"; expect "unreadable bounds" 2 $?
ok "unreadable bounds: message" 'grep -qF "cannot read a positive minutes_per_run" "$W/9.err"'
# 10. A session id that is not a plain name is refused
hook pre-tool-use "$(tool '../x' Bash 'ls')" 2>/dev/null; expect "unsafe session id" 2 $?

# Attempts, from saved JSON
pr() { # number state merged_at body
  jq -n --argjson n "$1" --arg s "$2" --arg m "$3" --arg b "$4" \
    '{event:"cross-referenced", source:{issue:{number:$n, state:$s, body:$b, repository:{full_name:"o/r"},
      pull_request:{merged_at:(if $m == "" then null else $m end)}}}}'
}
# body [author_association]: the login is the profile's maintainer for OWNER, its agent for
# COLLABORATOR, someone else otherwise; the tooling trusts the login, not the association (#460)
cm() { jq -n --arg b "$1" --arg a "${2:-NONE}" \
  '{body:$b, author_association:$a, user:{login:(if $a == "OWNER" then "maint" elif $a == "COLLABORATOR" then "bot" else "someone" end)}}'; }
cmu() { jq -n --arg b "$1" --arg l "$2" --arg a "$3" '{body:$b, user:{login:$l}, author_association:$a}'; }   # body login association
attempts() { AGENT_PROFILE="$W/bounds.json" ATTEMPTS_REPO=o/r bash "$A" --from "$W/t.json" "$W/c.json" 270; }
# 11. No earlier attempt
echo '[]' > "$W/t.json"; echo '[]' > "$W/c.json"
attempts >"$W/11.out"; expect "no attempt" 0 $?
ok "no attempt: reported" 'grep -qF "attempts: 0 on #270" "$W/11.out"'
# 12. One closed PR that closes the issue, one merged, one that only mentions it: 1 attempt
jq -s . <(pr 401 closed "" $'Fix it.\n\nCloses #270') <(pr 402 closed "2026-12-01T00:00:00Z" "Closes #270") <(pr 403 closed "" "Refs #270") > "$W/t.json"
attempts >"$W/12.out"; expect "one attempt" 0 $?
ok "one attempt: only #401 counted" 'grep -qF "pull requests closed without merge: 1 (#401)" "$W/12.out"'
# 13. Plus a declared stop on duration: 2 attempts, the bound is reached
jq -s . <(cm $'Run stopped: duration\n\n- Value: 181 min\n- Limit: 180 min' COLLABORATOR) <(cm "Run stopped: attempts" COLLABORATOR) <(cm "Looks good, Run stopped: review" COLLABORATOR) > "$W/c.json"
attempts >"$W/13.out"; expect "bound reached" 9 $?
ok "bound reached: one declared stop counted" 'grep -qF "declared stops: 1" "$W/13.out"'
ok "bound reached: the limit is read from the bounds file" 'grep -qF "limit 2 (attempts_per_issue" "$W/13.out"'
# 14. A PR of another repository is not counted
jq -s . <(jq -n '{event:"cross-referenced", source:{issue:{number:9, state:"closed", body:"Closes #270", repository:{full_name:"x/y"}, pull_request:{merged_at:null}}}}') > "$W/t.json"
echo '[]' > "$W/c.json"
attempts >"$W/14.out"; expect "other repository" 0 $?
ok "other repository: not counted" 'grep -qF "attempts: 0 on #270" "$W/14.out"'
# 15. Unreadable bounds: refused
AGENT_PROFILE="$W/missing.json" ATTEMPTS_REPO=o/r bash "$A" --from "$W/t.json" "$W/c.json" 270 2>/dev/null; expect "attempts without bounds" 2 $?
# 16-19. Grants by the maintainer (issue #388): a comment whose first line is
# "Run attempts granted: <n>" by the repository's owner raises the limit by n
echo '[]' > "$W/t.json"
stop2() { cm "Run stopped: review" COLLABORATOR; cm $'Run stopped: decision\n\n- Value: -' COLLABORATOR; }
# 16. Two stops reach the limit of 2; one grant of 1 by the owner lifts it to 3
jq -s . <(stop2) <(cm "Run attempts granted: 1" OWNER) > "$W/c.json"
attempts >"$W/16.out"; expect "granted: bound lifted" 0 $?
ok "granted: limit 3, base and grant named" 'grep -qF "limit 3 (attempts_per_issue 2 in the repository profile, granted by the maintainer: 1)" "$W/16.out"'
ok "granted: the grant is not a stop" 'grep -qF "declared stops: 2" "$W/16.out"'
# 17. Grants add up, and a CRLF line ending is accepted
jq -s . <(stop2) <(cm "Run attempts granted: 1" OWNER) <(cm $'Run attempts granted: 2\r\n\nFor F4 and F5.' OWNER) > "$W/c.json"
attempts >"$W/17.out"; expect "grants add up" 0 $?
ok "grants add up: limit 5" 'grep -qF "limit 5 (attempts_per_issue 2 in the repository profile, granted by the maintainer: 3)" "$W/17.out"'
# 18. The same comment by an agent session's account does not count, and is reported
jq -s . <(stop2) <(cm "Run attempts granted: 1" COLLABORATOR) > "$W/c.json"
attempts >"$W/18.out"; expect "grant by a collaborator" 9 $?
ok "grant by a collaborator: limit unchanged" 'grep -qF "limit 2 (attempts_per_issue 2 in the repository profile, granted by the maintainer: 0)" "$W/18.out"'
ok "grant by a collaborator: reported as ignored" 'grep -qF "ignored grants: 1" "$W/18.out"'
# 19. Malformed grants by the owner do not count either
jq -s . <(stop2) <(cm "Run attempts granted: 0" OWNER) <(cm "Run attempts granted: -1" OWNER) \
  <(cm "Run attempts granted: 1 more" OWNER) <(cm "Note: Run attempts granted: 1" OWNER) > "$W/c.json"
attempts >"$W/19.out"; expect "malformed grants" 9 $?
ok "malformed grants: limit unchanged" 'grep -qF "limit 2 (attempts_per_issue 2 in the repository profile, granted by the maintainer: 0)" "$W/19.out"'
ok "malformed grants: three reported as ignored" 'grep -qF "ignored grants: 3" "$W/19.out"'

# 19b. A stop is one of the profile's two logins: anyone may comment on a public issue, and two such lines would block it (issue #47)
jq -s . <(stop2) <(cm "Run stopped: review") <(cm "Run stopped: main-moved") <(cmu "Run stopped: failure" stranger COLLABORATOR) > "$W/c.json"
attempts >"$W/19b.out"; ok "stops by a stranger: not counted" 'grep -qF "declared stops: 2; main-moved stops: 0" "$W/19b.out"'
ok "stops by a stranger: reported as ignored" 'grep -qF "ignored stops: 3" "$W/19b.out"'
jq -s . <(cm "Run stopped: review") <(cm "Run stopped: decision") > "$W/c.json"
attempts >"$W/19b.out"; expect "stops by strangers alone block nothing" 0 $?
jq -s . <(cm "Run stopped: review" OWNER) <(cm "Run stopped: review" COLLABORATOR) > "$W/c.json"
attempts >"$W/19b.out"; expect "stops by the maintainer and by the agent both count" 9 $?
jq 'del(.logins.agent)' "$W/bounds.json" > "$W/no-agent.json"
AGENT_PROFILE="$W/no-agent.json" ATTEMPTS_REPO=o/r bash "$A" --from "$W/t.json" "$W/c.json" 270 2>/dev/null; expect "attempts without the agent's login" 2 $?

# declare-stop.sh refuses bad arguments before anything is posted
bash "$D" 270 slow "1" "2" "x" 2>/dev/null; expect "declare-stop: unknown reason" 2 $?
bash "$D" abc duration "1" "2" "x" 2>/dev/null; expect "declare-stop: issue not a number" 2 $?
bash "$D" 270 duration "" "2" "x" 2>/dev/null; expect "declare-stop: empty value" 2 $?

# 20-23. issue #445: a stop because a reviewer could not run (review.sh exit 6 or 7) is
# declared with reason reviewer-unavailable and is not counted as an attempt; every other
# reason still is
jq -s . <(cm "Run stopped: reviewer-unavailable" COLLABORATOR) <(cm $'Run stopped: reviewer-unavailable\r\n\n- Value: -' COLLABORATOR) > "$W/c.json"
attempts >"$W/20.out"; expect "reviewer unavailable: not an attempt" 0 $?
ok "reviewer unavailable: no declared stop counted" 'grep -qF "declared stops: 0" "$W/20.out"'
jq -s . <(stop2) <(cm "Run stopped: reviewer-unavailable" COLLABORATOR) > "$W/c.json"
attempts >"$W/21.out"; expect "reviewer unavailable beside two counted stops" 9 $?
ok "reviewer unavailable beside two counted stops: two counted" 'grep -qF "declared stops: 2" "$W/21.out"'
# 22. declare-stop.sh accepts the reason and posts it on the first line (stub gh, nothing
# reaches GitHub)
mkdir -p "$W/bin"
cat > "$W/bin/gh" <<'STUB'
#!/usr/bin/env bash
for a in "$@"; do case "$a" in body=@*) cp "${a#body=@}" "$GH_BODY_COPY" ;; esac; done
echo "https://github.com/o/r/issues/270#issuecomment-1"
STUB
chmod +x "$W/bin/gh"
PATH="$W/bin:$PATH" GH_BODY_COPY="$W/22.body" bash "$D" 270 reviewer-unavailable - - "step 2, review.sh codex exit 6" >"$W/22.out" 2>&1
expect "declare-stop: reviewer-unavailable accepted" 0 $?
ok "declare-stop: reviewer-unavailable on the first line" '[ "$(head -1 "$W/22.body" 2>/dev/null)" = "Run stopped: reviewer-unavailable" ]'
# 23. a reason that only starts with it is still refused
bash "$D" 270 reviewer-unavailable-x - - "x" 2>/dev/null; expect "declare-stop: reviewer-unavailable-x refused" 2 $?

# 24-31. issue #465: a stop because the rebase onto origin/main stopped on a conflict, main
# having moved under the branch, is declared with reason main-moved. The first
# main_moved_free_stops_per_issue of them are not counted as attempts; every one beyond is.
mm() { cm $'Run stopped: main-moved\n\n- Value: -\n- Done: step 9, rebase conflict' COLLABORATOR; }
# 24. Two main-moved stops, the free count: none counted
jq -s . <(mm) <(mm) > "$W/c.json"
attempts >"$W/24.out"; expect "main moved twice: not an attempt" 0 $?
ok "main moved twice: no declared stop counted" 'grep -qF "declared stops: 0" "$W/24.out"'
ok "main moved twice: reported with the free count" 'grep -qF "main-moved stops: 2, not counted: 2 (main_moved_free_stops_per_issue 2 in the repository profile)" "$W/24.out"'
# 25. A third one is counted, so an issue cannot be relaunched without end on this reason
jq -s . <(mm) <(mm) <(mm) > "$W/c.json"
attempts >"$W/25.out"; expect "main moved three times: one attempt" 0 $?
ok "main moved three times: one counted" 'grep -qF "declared stops: 1" "$W/25.out"'
ok "main moved three times: two not counted" 'grep -qF "main-moved stops: 3, not counted: 2" "$W/25.out"'
# 26. Beside two counted stops, a free main-moved stop adds nothing, and the bound of 2 is
# still reached by the two counted ones
jq -s . <(stop2) <(mm) > "$W/c.json"
attempts >"$W/26.out"; expect "main moved beside two counted stops" 9 $?
ok "main moved beside two counted stops: two counted" 'grep -qF "declared stops: 2" "$W/26.out"'
# 27. With a free count of 0, every main-moved stop counts
printf '{"logins": {"agent": "bot", "maintainer": "maint"}, "run_bounds": {"attempts_per_issue": 2, "main_moved_free_stops_per_issue": 0, "minutes_per_run": 180, "minutes_per_codex_review": 15}}\n' > "$W/bounds0.json"
jq -s . <(mm) > "$W/c.json"
AGENT_PROFILE="$W/bounds0.json" ATTEMPTS_REPO=o/r bash "$A" --from "$W/t.json" "$W/c.json" 270 >"$W/27.out"; expect "free count 0" 0 $?
ok "free count 0: the stop is counted" 'grep -qF "declared stops: 1" "$W/27.out"'
# 28. A bounds file without the free count, or with a negative one, is refused
printf '{"logins": {"agent": "bot", "maintainer": "maint"}, "run_bounds": {"attempts_per_issue": 2, "minutes_per_run": 180, "minutes_per_codex_review": 15}}\n' > "$W/bounds-nofree.json"
AGENT_PROFILE="$W/bounds-nofree.json" ATTEMPTS_REPO=o/r bash "$A" --from "$W/t.json" "$W/c.json" 270 2>"$W/28.err" >/dev/null; expect "free count missing" 2 $?
ok "free count missing: message" 'grep -qF "cannot read a non-negative integer main_moved_free_stops_per_issue" "$W/28.err"'
printf '{"logins": {"agent": "bot", "maintainer": "maint"}, "run_bounds": {"attempts_per_issue": 2, "main_moved_free_stops_per_issue": -1, "minutes_per_run": 180, "minutes_per_codex_review": 15}}\n' > "$W/bounds-neg.json"
AGENT_PROFILE="$W/bounds-neg.json" ATTEMPTS_REPO=o/r bash "$A" --from "$W/t.json" "$W/c.json" 270 2>/dev/null >/dev/null; expect "free count negative" 2 $?
# 29. declare-stop.sh accepts main-moved and posts it on the first line
PATH="$W/bin:$PATH" GH_BODY_COPY="$W/29.body" bash "$D" 270 main-moved - - "step 9, rebase onto origin/main stopped on conflicts" >"$W/29.out" 2>&1
expect "declare-stop: main-moved accepted" 0 $?
ok "declare-stop: main-moved on the first line" '[ "$(head -1 "$W/29.body" 2>/dev/null)" = "Run stopped: main-moved" ]'
# 30. a reason that only starts with it is refused
bash "$D" 270 main-moved-x - - "x" 2>/dev/null; expect "declare-stop: main-moved-x refused" 2 $?
# 32. a grant is trusted by its author's login, the profile's maintainer, not by its association (#460)
jq -s . <(stop2) <(cmu "Run attempts granted: 1" maint MEMBER) > "$W/c.json"
attempts >"$W/32.out"; expect "grant by the maintainer as a member" 0 $?
ok "grant by the maintainer as a member: counted" 'grep -qF "limit 3 (attempts_per_issue 2 in the repository profile, granted by the maintainer: 1)" "$W/32.out"'
jq -s . <(stop2) <(cmu "Run attempts granted: 1" intruder OWNER) > "$W/c.json"
attempts >"$W/33.out"; expect "grant by another owner-associated login" 9 $?
ok "grant by another login: ignored" 'grep -qF "granted by the maintainer: 0); ignored grants: 1" "$W/33.out"'
# 34. attempts.sh outside any git work tree, CLAUDE_PROJECT_DIR unset: exit 2, the reason alone on stderr
mkdir "$W/no-tree"
ok "attempts outside a work tree: the directory is in none" '! git -C "$W/no-tree" rev-parse --show-toplevel >/dev/null 2>&1'
(cd "$W/no-tree" && env -u CLAUDE_PROJECT_DIR -u AGENT_PROFILE bash "$A" 270) >"$W/34.out" 2>"$W/34.err"
expect "attempts outside a work tree" 2 $?
ok "attempts outside a work tree: says why on stderr" '[ "$(cat "$W/34.err")" = "attempts: not inside a git work tree" ]'

# 35-38. issue #17: step 1 found the repository's setup missing. The stop is declared with reason
# setup and is not an attempt; a failure still is
cm_file() { jq -n --rawfile b "$1" '{body: $b, user: {login: "bot"}}'; }
PATH="$W/bin:$PATH" GH_BODY_COPY="$W/35.body" bash "$D" 270 setup - - "step 1, files: missing .github/pull_request_template.md; the maintainer fixes the repository, not the run" >"$W/35.out" 2>&1
expect "declare-stop: setup accepted" 0 $?
ok "declare-stop: setup on the first line" '[ "$(head -1 "$W/35.body" 2>/dev/null)" = "Run stopped: setup" ]'
PATH="$W/bin:$PATH" GH_BODY_COPY="$W/36.body" bash "$D" 270 failure - - "step 6" >/dev/null 2>&1
echo '[]' > "$W/t.json"
[ -f "$W/35.body" ] && jq -s . <(cm_file "$W/35.body") <(cm_file "$W/35.body") > "$W/c.json"
attempts >"$W/35.out"; expect "two declared setup stops: below the bound" 0 $?
ok "two declared setup stops: the issue keeps its attempts" '[ -f "$W/35.body" ] && grep -qF "attempts: 0 on #270" "$W/35.out"'
[ -f "$W/35.body" ] && jq -s . <(cm_file "$W/35.body") <(cm_file "$W/36.body") > "$W/c.json"
attempts >"$W/36.out"; expect "a setup stop beside a failure" 0 $?
ok "a setup stop beside a failure: the failure alone counts" '[ -f "$W/35.body" ] && grep -qF "attempts: 1 on #270" "$W/36.out"'
bash "$D" 270 setup-x - - "x" 2>/dev/null; expect "declare-stop: setup-x refused" 2 $?
# 38b. the text is scanned before it is posted, as that of run-plan.sh: a secret-shaped value (3) or the
# repository's path (9) posts nothing. A repository without its profile, and a run past its duration, still declare
N="$W/no-profile"; git init -q "$N"; key="ghp_$(printf 'a%.0s' {1..36})"
stop() { rm -f "$W/38.body"; (cd "$N" && env -u AGENT_PROFILE PATH="$W/bin:$PATH" GH_BODY_COPY="$W/38.body" CLAUDE_PROJECT_DIR="$N" CLAUDE_CODE_SESSION_ID=s38 bash "$D" 270 "$@") >"$W/38.out" 2>&1; }
stop failure - - "step 6, the log says $key"; expect "declare-stop: a secret-shaped value in done" 3 $?
ok "declare-stop: nothing posted, the value not repeated" '[ ! -e "$W/38.body" ] && ! grep -qF "$key" "$W/38.out" && grep -qF "declare-stop: not posted" "$W/38.out"'
stop duration "$key" - "step 6"; expect "declare-stop: a secret-shaped value in value" 3 $?
stop failure - - "step 6, $N/src/a.ts fails"; expect "declare-stop: a path of the repository" 9 $?
ok "declare-stop: nothing posted for a path" '[ ! -e "$W/38.body" ]'
stop setup - - "step 1, no .claude/agent-profile.json; the maintainer fixes the repository, not the run"; expect "declare-stop: setup without a profile" 0 $?
ok "declare-stop: setup without a profile is posted" '[ "$(head -1 "$W/38.body" 2>/dev/null)" = "Run stopped: setup" ]'
stop reviewer-unavailable - - "step 7, review.sh codex exit 6"; expect "declare-stop: reviewer-unavailable, with its own lines" 0 $?
mkdir -p "$N/.claude/logs/runs"; echo "$(( $(date +%s) - 86400 ))" > "$N/.claude/logs/runs/s38.start"
jq -n '{run_bounds: {attempts_per_issue: 3, main_moved_free_stops_per_issue: 2, minutes_per_run: 180, minutes_per_codex_review: 15}}' > "$N/.claude/agent-profile.json"
late() { jq -cn --arg c "$1" --arg d "$N" '{session_id: "s38", hook_event_name: "PreToolUse", cwd: $d, tool_name: "Bash", tool_input: {command: $c}}' | env -u AGENT_PROFILE -u RUN_LOG_DIR CLAUDE_PROJECT_DIR="$N" bash "$PLUG/hooks/run-bounds.sh" pre-tool-use >"$W/38.hook" 2>&1; }
late "ls"; ok "past its duration, the run is refused another command" 'grep -q "deny" "$W/38.hook"'
late "$D 270 duration \"1440 min\" \"180 min\" \"step 6\""; expect "past its duration, the hook lets the stop pass" 0 $?
ok "past its duration, no decision on the stop" '[ ! -s "$W/38.hook" ]'
stop duration "1440 min" "180 min" "branch feat/x, step 6"; expect "past its duration, the stop is posted" 0 $?
ok "past its duration, the comment is there" '[ "$(head -1 "$W/38.body" 2>/dev/null)" = "Run stopped: duration" ]'
# 39. without a readable profile every tool call is refused, except the stop that says so
for b in "$W/missing.json" "$W/no-bounds.json"; do
  echo '{}' > "$W/no-bounds.json"; n="${b##*/}"
  for c in "$D 270 setup - - \"step 1, no profile\"" "bash $D 270 setup - - \"step 1, no profile\"" "bash \"$D\" 270 setup - - x"; do
    hook pre-tool-use "$(tool s2 Bash "$c")" "$b" >"$W/39.out" 2>&1; expect "unreadable profile ($n), setup stop declared: ${c/$D/declare-stop.sh}" 0 $?
    ok "unreadable profile ($n): no decision" '[ ! -s "$W/39.out" ]'
  done
  for c in "$D 270 failure - - x" "$D 270 setup - - x; git push" "$D 270 setup - - \"\$(git push)\"" "$D x 270 setup - - x" \
           "echo $D 270 setup - - x" "/tmp/declare-stop.sh 270 setup - - x" "$D 270 setup-x - - x"; do
    hook pre-tool-use "$(tool s2 Bash "$c")" "$b" >/dev/null 2>&1; expect "unreadable profile ($n), refused: ${c/$D/declare-stop.sh}" 2 $?
  done
  hook pre-tool-use "$(tool s2 Edit "$D 270 setup - - x")" "$b" >/dev/null 2>&1; expect "unreadable profile ($n), another tool refused" 2 $?
done
hook pre-tool-use "$(tool s2 Bash 'ls')" "$W/missing.json" 2>"$W/39.err" >/dev/null
ok "unreadable profile: the refusal gives the command that declares the stop" 'grep -qF "$D <issue> setup - -" "$W/39.err"'

# 40-43. issue #23. Once the pull request is open (pr-checks.sh --opened notes it, here by the script itself: issue #90), no stop
# is declared, the duration bound included
CLAUDE_CODE_SESSION_ID=s3 CLAUDE_PROJECT_DIR="$P" bash "$PLUG/skills/fix-issue/pr-checks.sh" --opened 50 > "$W/40.note" 2>&1; expect "the pull request is noted" 0 $?
hook pre-tool-use "$(tool s3 Bash 'ls')" >"$W/40.out"; expect "past the bound, pull request open" 0 $?
ok "refused, and told to declare nothing" 'jq -r .hookSpecificOutput.permissionDecisionReason "$W/40.out" | grep -F "#50" | grep -qF "Declare no stop" && ! grep -qF "$D" "$W/40.out"'
ok "and that its checks are read on the pull request, not waited for" 'jq -r .hookSpecificOutput.permissionDecisionReason "$W/40.out" | grep -qF "its checks are read on the pull request" && ! grep -qF "what is known of its checks" "$W/40.out"'
for s in s2 s3; do
  [ "$s" = s2 ] && echo "#50" > "$P/.claude/logs/runs/s2.opened"
  for r in duration failure review; do
    hook pre-tool-use "$(tool $s Bash "$D 270 $r - - \"step 10\"")" >"$W/41.out"
    ok "pull request open ($s): a declared stop is refused, $r" '[ "$(jq -r .hookSpecificOutput.permissionDecision "$W/41.out")" = deny ] && grep -qF "no stop" "$W/41.out"'
  done
done
hook pre-tool-use "$(tool s2 Bash 'ls')" >"$W/42.out"; ok "within the bound, everything else goes on" '[ ! -s "$W/42.out" ]'
rm "$P/.claude/logs/runs/s2.opened" "$P/.claude/logs/runs/s3.opened"
# the stop of a reviewer that could not start says what stands, what to repair and how to go on
G="$W/tree"; git init -q "$G"; printf '.claude/logs/\n' > "$G/.gitignore"; git -C "$G" add -A; git -C "$G" -c user.name=t -c user.email=t@example.invalid commit -qm one
stop_() { # <reason> <body copy> [VAR=value...]
  local r="$1" b="$2"; shift 2
  env -u CLAUDE_CODE_SESSION_ID PATH="$W/bin:$PATH" GH_BODY_COPY="$b" CLAUDE_PROJECT_DIR="$G" AGENT_PROFILE="$W/bounds.json" "$@" bash "$D" 270 "$r" - - "step 7, exit 6; to repair: the container that mounts ./x" >/dev/null 2>&1; }
echo change > "$G/file"; stop_ reviewer-unavailable "$W/43.body"; expect "reviewer-unavailable, with a change in the work tree" 0 $?
ok "it says that the change is uncommitted, and where" 'grep -F "To go on:" "$W/43.body" | grep -F "uncommitted" | grep -qF "tree"'
ok "it says to repair, then to ask the same session to go on from the refused call" 'grep -F "To go on:" "$W/43.body" | grep -F "epair" | grep -F "same session" | grep -qF "refused call"'
ok "it never says to start a new run" '! grep -qiE "new run|new attempt|fix-issue" "$W/43.body"'
ok "the fixed lines stay" 'for l in "- Value: -" "- Limit: -" "- Done: step 7"; do grep -qF -- "$l" "$W/43.body" || exit 1; done; grep -qF -- "- Stopped at: " "$W/43.body"'
mkdir -p "$G/.claude/logs/runs"; date +%s > "$G/.claude/logs/runs/s9.start"; stop_ reviewer-unavailable "$W/44.body" CLAUDE_CODE_SESSION_ID=s9
until="$(date -u -d "@$(( $(cat "$G/.claude/logs/runs/s9.start") + 180 * 60 ))" +%Y-%m-%dT%H:%MZ)"
ok "it says until when that session can go on, its duration bound" 'grep -F "To go on:" "$W/44.body" | grep -qF "$until"'
rm "$G/file"; stop_ reviewer-unavailable "$W/45.body"; ok "without a change, it does not claim one" 'grep -F "To go on:" "$W/45.body" | grep -qF "same session" && ! grep -qF "uncommitted" "$W/45.body"'
stop_ review "$W/46.body"; ok "another reason has no such line" '[ -s "$W/46.body" ] && ! grep -qF "To go on:" "$W/46.body"'
echo '[]' > "$W/t.json"; jq -s . <(cm_file "$W/43.body") > "$W/c.json"; attempts > "$W/43.out"; ok "the stop is still not counted" 'grep -qF "attempts: 0 on #270" "$W/43.out"'

# 47. issue #59. In a session of the dispatcher, the time that its worker measured as a wait for a quota is left out. The record is believed only
# for that very session, while its worker lives; for anything else, the time counts
. "$PLUG/identity/sessions.sh"
Q="$W/dispatch"; mkdir -p "$Q/o--r"; L="$P/.claude/logs/runs"
# In one step, as the worker does: the hook may read at any moment
rec() { jq -n --argjson p "$$" --arg s "$(started_of $$)" --arg b "$(cat /proc/sys/kernel/random/boot_id)" "{session: \"q1\", state: \"started\", pid: \$p, started: \$s, boot: \$b, waited: 7200, looked: 9999999999} | ${1:-.}" > "$W/rec${2:-}" && mv -f "$W/rec${2:-}" "$Q/o--r/4-q1${2:-}.json"; }
unwatched() { AGENT_DELIVERY_DISPATCH="${D_:-$Q}" AGENT_DELIVERY_SESSION="${S_:-q1}" hook pre-tool-use "$(tool q1 Bash ls)" > "$W/47.out" 2>&1; }
since() { echo $(( $(date +%s) - $1 * 60 )) > "$L/q1.start"; }
denied() { jq -r .hookSpecificOutput.permissionDecision "$W/47.out" 2> /dev/null | grep -qx deny; }
since 200; rec; unwatched; expect "a wait of 120 min out of 200" 0 $?; ok "a wait of 120 min out of 200: the call goes on" '[ ! -s "$W/47.out" ]'
since 301; unwatched; ok "181 min at work beside a wait of 120: refused, with the time at work" 'denied && grep -qF "lasted 181 minutes" "$W/47.out"'
since 200; hook pre-tool-use "$(tool q1 Bash ls)" > "$W/47.out"; ok "a supervised session keeps the whole time, whatever a record says" denied
S_=other unwatched; ok "the record of another session: the time counts" denied
D_="$W/none" unwatched; ok "no record: the time counts" denied
for e in '.state = "ended"' '.pid = 1' '.boot = "x"' '.session = "q2"' '.waited = "7200"' '.waited = -1' '.waited = 7200000' 'del(.waited)' '.waited = null'; do rec "$e"; unwatched; ok "a record with $e: the time counts" denied; done
echo "{" > "$Q/o--r/4-q1.json"; unwatched; ok "a record that cannot be read: the time counts" denied
rec '.state = "ended" | .waited = 0'; rec . .1; unwatched; ok "of a session that came back, the record of the one at work" '[ ! -s "$W/47.out" ]'
# The worker looks every few seconds: past the bound, the hook waits for its next look, which may hold the end of a wait
rm -f "$Q/o--r/4-q1.1.json"; rec '.waited = 0 | .looked = 1'; (sleep 1.5; rec) & unwatched; ok "the end of a wait that the worker has not written yet is awaited" '[ ! -s "$W/47.out" ]'; wait $!
rec '.waited = 0'; at=$(date +%s); unwatched; ok "past the bound, after that look: refused at once" 'denied && [ $(( $(date +%s) - at )) -le 3 ]'
rec '.waited = 0 | .looked = 1'; at=$(date +%s); unwatched; ok "a worker that looks no more: refused all the same" 'denied && [ $(( $(date +%s) - at )) -le 25 ]'; rec
# declare-stop.sh reads the same time
ok "the start, shifted by the wait" '[ "$(AGENT_DELIVERY_DISPATCH="$Q" AGENT_DELIVERY_SESSION=q1 CLAUDE_PROJECT_DIR="$P" bash "$H" began q1 < /dev/null)" = $(( $(cat "$L/q1.start") + 7200 )) ]'
ok "the start, as it is, of a supervised session" '[ "$(CLAUDE_PROJECT_DIR="$P" bash "$H" began q1 < /dev/null)" = "$(cat "$L/q1.start")" ]'
ok "the start of a session that has none: nothing" '[ -z "$(CLAUDE_PROJECT_DIR="$P" bash "$H" began q9 2> /dev/null < /dev/null)" ]'
cp "$L/q1.start" "$G/.claude/logs/runs/q1.start"; stop_ reviewer-unavailable "$W/48.body" CLAUDE_CODE_SESSION_ID=q1 AGENT_DELIVERY_DISPATCH="$Q" AGENT_DELIVERY_SESSION=q1
until="$(date -u -d "@$(( $(cat "$L/q1.start") + 7200 + 180 * 60 ))" +%Y-%m-%dT%H:%MZ)"; ok "a declared stop gives the bound with the wait" 'grep -F "To go on:" "$W/48.body" | grep -qF "$until"'
# a session that is taken up again leaves a new trace, and keeps its start
touch -d '1 hour ago' "$L/q1.start"; was="$(cat "$L/q1.start")"; touch "$W/before"; sleep 0.02
hook session-start '{"session_id":"q1","hook_event_name":"SessionStart","source":"resume"}'; ok "a session taken up again: its start is kept, its trace is new" '[ "$(cat "$L/q1.start")" = "$was" ] && [ "$L/q1.start" -nt "$W/before" ]'

echo "== $pass passed, $fail failed"
[ "$fail" -eq 0 ]
