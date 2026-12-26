#!/usr/bin/env bash
# Tests for the run guards (run-guards.sh): no edit in the work tree while a reviewer runs, no
# push of a branch that does not contain a freshly fetched origin/main, no bypass of Git hooks.
# Every fixture is built at runtime in a temporary directory: a work tree cloned from a local
# bare repository stands for the product and its origin; nothing reaches GitHub.
#
#   bash plugins/agent-delivery/hooks/run-guards.test.sh      # from the repository root
set -u
PLUG="$(cd "$(dirname "$(realpath "$0")")/.." && pwd)"
H="$PLUG/hooks/run-guards.sh"
D="$PLUG/skills/fix-issue/declare-stop.sh"
R="$PLUG/skills/fix-issue/review.sh"
W="$(mktemp -d)"; SLEEPER=""
export AGENT_WITHHELD_DIR="$W/withheld"
trap '[ -n "$SLEEPER" ] && kill "$SLEEPER" 2>/dev/null; rm -rf "$W"' EXIT
pass=0; fail=0
expect() { if [ "$2" = "$3" ]; then echo "PASS $1 (exit $3)"; pass=$((pass+1)); else echo "FAIL $1 (expected $2, got $3)"; fail=$((fail+1)); fi; }
ok() { if eval "$2"; then echo "PASS $1"; pass=$((pass+1)); else echo "FAIL $1"; fail=$((fail+1)); fi; }

# The product: a bare origin with main, and a clone of it, the work tree. Commits carry a fixed
# identity, so that no user configuration is needed.
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.invalid GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.invalid
O="$W/origin.git"; P="$W/product"; OTHER="$W/other"
git init -q --bare -b main "$O"
git clone -q "$O" "$P" 2>/dev/null
git -C "$P" switch -q -c main 2>/dev/null || true
echo one > "$P/file.txt"; git -C "$P" add file.txt; git -C "$P" commit -q -m one; git -C "$P" push -q origin main
printf '{"run_bounds": {"attempts_per_issue": 2, "main_moved_free_stops_per_issue": 2, "minutes_per_run": 180, "minutes_per_codex_review": 15}}\n' > "$W/profile.json"
LOCKS="$P/.claude/logs/runs/reviews"
mkdir -p "$W/scratch"

hook() { # mode json [profile]
  CLAUDE_PROJECT_DIR="$P" CLAUDE_PLUGIN_ROOT="$PLUG" AGENT_PROFILE="${3:-$W/profile.json}" bash "$H" "$1" <<<"$2"
}
# tool <session> <tool> <tool_input JSON> [agent_type agent_id]
tool() {
  jq -cn --arg s "$1" --arg t "$2" --argjson i "$3" --arg cwd "$P" --arg at "${4:-}" --arg aid "${5:-}" \
    '{session_id: $s, hook_event_name: "PreToolUse", cwd: $cwd, tool_name: $t, tool_input: $i}
     + (if $at == "" then {} else {agent_type: $at, agent_id: $aid} end)'
}
bash_in() { jq -cn --arg c "$1" '{command: $c}'; }
edit_in() { jq -cn --arg f "$1" '{file_path: $f, old_string: "a", new_string: "b"}'; }
sub() { # event session agent_type agent_id
  jq -cn --arg e "$1" --arg s "$2" --arg t "$3" --arg a "$4" --arg cwd "$P" \
    '{session_id: $s, hook_event_name: $e, cwd: $cwd, agent_type: $t, agent_id: $a}'
}
decision() { jq -r '.hookSpecificOutput.permissionDecision // empty' "$1" 2>/dev/null; }
reason() { jq -r '.hookSpecificOutput.permissionDecisionReason // empty' "$1" 2>/dev/null; }
# denied <name> <tool-json> [reason-pattern]
denied() {
  local rc=0; hook pre-tool-use "$2" > "$W/d.out" 2> "$W/d.err" || rc=$?
  if [ "$rc" = 0 ] && [ "$(decision "$W/d.out")" = deny ] && { [ -z "${3:-}" ] || reason "$W/d.out" | grep -qiE -- "$3"; }; then
    echo "PASS refused: $1"; pass=$((pass+1))
  else
    echo "FAIL refused: $1 (exit $rc, $(head -c 300 "$W/d.out") $(head -c 200 "$W/d.err"))"; fail=$((fail+1))
  fi
}
# allowed <name> <tool-json>: exit 0 and no decision at all
allowed() {
  local rc=0; hook pre-tool-use "$2" > "$W/a.out" 2> "$W/a.err" || rc=$?
  if [ "$rc" = 0 ] && [ ! -s "$W/a.out" ]; then echo "PASS allowed: $1"; pass=$((pass+1))
  else echo "FAIL allowed: $1 (exit $rc, $(head -c 300 "$W/a.out") $(head -c 200 "$W/a.err"))"; fail=$((fail+1)); fi
}
RV=agent-delivery:reviewer

# ---------------------------------------------------------------------------------------------
# 1. No edit while a reviewer runs
# ---------------------------------------------------------------------------------------------
allowed "Edit in the work tree, no review running" "$(tool s1 Edit "$(edit_in "$P/file.txt")")"

hook subagent-start "$(sub SubagentStart s1 Explore x1)" > "$W/1.out"; expect "SubagentStart of another agent" 0 $?
ok "another agent takes no lock" '[ -z "$(ls -A "$LOCKS" 2>/dev/null)" ]'
allowed "Edit while another subagent runs" "$(tool s1 Edit "$(edit_in "$P/file.txt")")"

SV=agent-delivery:security   # the security pass reads the work tree too (issue #13)
hook subagent-start "$(sub SubagentStart s1 "$SV" z1)" > "$W/1.out"; expect "SubagentStart of the security pass" 0 $?
denied "Edit while the security pass reads" "$(tool s1 Edit "$(edit_in "$P/file.txt")")" "review in progress"
allowed "a point is withheld while a reviewer reads" "$(tool s1 Bash "$(bash_in "$PLUG/skills/fix-issue/withheld.sh add $W/scratch/out.json findings 1")")"
hook subagent-stop "$(sub SubagentStop s1 "$SV" z1)" > "$W/1.out"
allowed "Edit once it has ended" "$(tool s1 Edit "$(edit_in "$P/file.txt")")"
hook subagent-start "$(sub SubagentStart s1 "$RV" a1)" > "$W/1.out"; expect "SubagentStart of the reviewer" 0 $?
ok "the reviewer takes a lock" '[ -f "$LOCKS/agent.s1.a1" ]'
ok "SubagentStart prints nothing into the context" '[ ! -s "$W/1.out" ]'

denied "Edit in the work tree during a review" "$(tool s1 Edit "$(edit_in "$P/file.txt")")" "review"
denied "Write in the work tree during a review" "$(tool s1 Write "$(jq -cn --arg f "$P/new.txt" '{file_path: $f, content: "x"}')")" "review"
denied "MultiEdit in the work tree during a review" "$(tool s1 MultiEdit "$(jq -cn --arg f "$P/file.txt" '{file_path: $f, edits: []}')")" "review"
denied "NotebookEdit in the work tree during a review" "$(tool s1 NotebookEdit "$(jq -cn --arg f "$P/n.ipynb" '{notebook_path: $f, new_source: "x"}')")" "review"
denied "Edit through a relative path during a review" "$(tool s1 Edit "$(edit_in file.txt)")" "review"
denied "Edit of a lock file during a review" "$(tool s1 Write "$(jq -cn --arg f "$LOCKS/agent.s1.a1" '{file_path: $f, content: ""}')")" "review"
denied "Edit from another session of the same work tree" "$(tool s2 Edit "$(edit_in "$P/file.txt")")" "review"
denied "Edit with no path" "$(tool s1 Edit '{}')" "review"
allowed "Write outside the work tree during a review" "$(tool s1 Write "$(jq -cn --arg f "$W/scratch/out.json" '{file_path: $f, content: "x"}')")"
allowed "Read during a review" "$(tool s1 Read "$(jq -cn --arg f "$P/file.txt" '{file_path: $f}')")"
allowed "the reviewer's own Read" "$(tool s1 Read "$(jq -cn --arg f "$P/file.txt" '{file_path: $f}')" "$RV" a1)"

# Bash during a review: read-only commands, the review script and the declared stop only
for c in "git status" "git diff main" "git log --oneline -3" "cat file.txt" "ls -la" "grep -n one file.txt" \
         "sleep 5" "$R check $W/scratch/x.json" "bash $R guard $W/scratch/g.after" "agent-delivery-review check $W/scratch/x.json" \
         "$D 9 review - - \"branch feat/x, step 7\""; do
  allowed "Bash during a review: $c" "$(tool s1 Bash "$(bash_in "$c")")"
done
for c in "echo x > file.txt" "sed -i s/one/two/ file.txt" "rm file.txt" "touch new.txt" "git checkout -- file.txt" \
         "git stash" "git add file.txt" "ls; touch x" "cat file.txt | tee copy.txt" "git diff --output=d.txt" \
         "python3 -c 'open(\"x\",\"w\")'" "pnpm test" "rm -rf .claude/logs/runs/reviews" "cat \$(echo file.txt)"; do
  denied "Bash during a review: $c" "$(tool s1 Bash "$(bash_in "$c")")" "review"
done

# The reviewer's tool calls are its sign of life: an old lock is refreshed by them
touch -d '20 minutes ago' "$LOCKS/agent.s1.a1"
allowed "the reviewer's Grep, after a long silence" "$(tool s1 Grep '{"pattern":"x"}' "$RV" a1)"
denied "Edit after the reviewer's sign of life" "$(tool s1 Edit "$(edit_in "$P/file.txt")")" "review"

hook subagent-stop "$(sub SubagentStop s1 "$RV" a1)" > "$W/1.out"; expect "SubagentStop of the reviewer" 0 $?
ok "the lock ends with the review" '[ ! -e "$LOCKS/agent.s1.a1" ]'
allowed "Edit after the review" "$(tool s1 Edit "$(edit_in "$P/file.txt")")"
allowed "Bash after the review" "$(tool s1 Bash "$(bash_in "pnpm test")")"

# Recovery: an interrupted review never leaves the session locked
hook subagent-start "$(sub SubagentStart s1 "$RV" a2)" >/dev/null
touch -d '16 minutes ago' "$LOCKS/agent.s1.a2"
allowed "Edit once a silent review's lock has lapsed (minutes_per_codex_review)" "$(tool s1 Edit "$(edit_in "$P/file.txt")")"
ok "the lapsed lock is removed" '[ ! -e "$LOCKS/agent.s1.a2" ]'

hook subagent-start "$(sub SubagentStart s1 "$RV" a3)" >/dev/null
hook session-start '{"session_id":"s1","hook_event_name":"SessionStart","source":"compact"}' >/dev/null
ok "compaction keeps the lock" '[ -f "$LOCKS/agent.s1.a3" ]'
hook subagent-start "$(sub SubagentStart s9 "$RV" b1)" >/dev/null
hook session-start '{"session_id":"s1","hook_event_name":"SessionStart","source":"resume"}' > "$W/1.out"; expect "SessionStart on resume" 0 $?
ok "resume ends the session's own review locks" '[ ! -e "$LOCKS/agent.s1.a3" ]'
ok "resume keeps another session's" '[ -f "$LOCKS/agent.s9.b1" ]'
ok "SessionStart prints nothing into the context" '[ ! -s "$W/1.out" ]'
hook subagent-stop "$(sub SubagentStop s9 "$RV" b1)" >/dev/null
allowed "Edit after resume" "$(tool s1 Edit "$(edit_in "$P/file.txt")")"

# The second reviewer: review.sh codex holds a lock named after its process
mkdir -p "$LOCKS"
sleep 60 & SLEEPER=$!
printf '%s\n%s\n' "$SLEEPER" "$(ps -o lstart= -p "$SLEEPER")" > "$LOCKS/codex.$SLEEPER"
denied "Edit while review.sh codex runs" "$(tool s1 Edit "$(edit_in "$P/file.txt")")" "review"
printf '%s\n%s\n' "$SLEEPER" "Thu Jan  1 00:00:00 1970" > "$LOCKS/codex.$SLEEPER"
allowed "Edit when the lock's pid now names another process" "$(tool s1 Edit "$(edit_in "$P/file.txt")")"
ok "a lock of another process is removed" '[ ! -e "$LOCKS/codex.$SLEEPER" ]'
printf '%s\n%s\n' "$SLEEPER" "$(ps -o lstart= -p "$SLEEPER")" > "$LOCKS/codex.$SLEEPER"
kill "$SLEEPER"; wait "$SLEEPER" 2>/dev/null; dead="$SLEEPER"; SLEEPER=""
allowed "Edit once review.sh codex died without removing its lock" "$(tool s1 Edit "$(edit_in "$P/file.txt")")"
ok "a dead process's lock is removed" '[ ! -e "$LOCKS/codex.$dead" ]'
printf 'garbage\n' > "$LOCKS/codex.12x"
denied "Edit when a lock cannot be read" "$(tool s1 Edit "$(edit_in "$P/file.txt")")" "cannot"
rm -f "$LOCKS/codex.12x"

# A reviewer lock needs the bound to tell whether it lapsed: an unreadable profile refuses
hook subagent-start "$(sub SubagentStart s1 "$RV" a4)" >/dev/null
hook pre-tool-use "$(tool s1 Edit "$(edit_in "$P/file.txt")")" "$W/missing.json" > "$W/1.out"
ok "unreadable profile during a review: refused" '[ "$(decision "$W/1.out")" = deny ] && reason "$W/1.out" | grep -qF minutes_per_codex_review'
hook subagent-stop "$(sub SubagentStop s1 "$RV" a4)" >/dev/null

# review.sh codex writes and removes its lock (review.test.sh runs the real script; here, its use of the lock directory)
ok "review.sh codex takes its lock in the directory the hook reads" 'grep -qF "reviews/codex." "$R"'

# ---------------------------------------------------------------------------------------------
# 2. No push of a branch that does not contain a freshly fetched origin/main
# ---------------------------------------------------------------------------------------------
git -C "$P" switch -q -c feat/a
echo a > "$P/a.txt"; git -C "$P" add a.txt; git -C "$P" commit -q -m a
# main moves on origin, from another clone; the product's origin/main is now stale
git clone -q "$O" "$OTHER" 2>/dev/null
echo two > "$OTHER/two.txt"; git -C "$OTHER" add two.txt; git -C "$OTHER" commit -q -m two; git -C "$OTHER" push -q origin main
fresh="$(git -C "$OTHER" rev-parse HEAD)"
ok "fixture: the product's origin/main is stale" '[ "$(git -C "$P" rev-parse origin/main)" != "$fresh" ]'

denied "push of a branch behind origin/main" "$(tool s1 Bash "$(bash_in "git push -u origin feat/a")")" "origin/main"
ok "the push guard fetched origin/main itself" '[ "$(git -C "$P" rev-parse origin/main)" = "$fresh" ]'
denied "push with no argument, current branch behind" "$(tool s1 Bash "$(bash_in "git push")")" "origin/main"
denied "push of HEAD, behind" "$(tool s1 Bash "$(bash_in "git push origin HEAD")")" "origin/main"
denied "push of src:dst, behind" "$(tool s1 Bash "$(bash_in "git push origin feat/a:feat/a")")" "origin/main"
denied "force push, behind" "$(tool s1 Bash "$(bash_in "git push --force-with-lease origin feat/a")")" "origin/main"

git -C "$P" rebase -q origin/main
allowed "push of a branch that contains origin/main" "$(tool s1 Bash "$(bash_in "git push -u origin feat/a")")"
allowed "push with no argument, current branch up to date" "$(tool s1 Bash "$(bash_in "git push")")"
allowed "push of HEAD, up to date" "$(tool s1 Bash "$(bash_in "git push origin HEAD")")"
allowed "push through -C, up to date" "$(tool s1 Bash "$(bash_in "git -C $P push --force-with-lease origin feat/a")")"
allowed "a commit message that mentions git push" "$(tool s1 Bash "$(bash_in "git commit -m \"docs: say when git push is refused\"")")"

# main moves again: the fetch is the hook's own, not an earlier one
echo three > "$OTHER/three.txt"; git -C "$OTHER" add three.txt; git -C "$OTHER" commit -q -m three; git -C "$OTHER" push -q origin main
denied "push after main moved again on origin" "$(tool s1 Bash "$(bash_in "git push origin feat/a")")" "origin/main"
git -C "$P" rebase -q origin/main

# What the guard cannot decide, it refuses
for c in "git push --all origin" "git push --tags origin" "git push --mirror origin" "git push origin --delete feat/a" \
         "git push origin :feat/a" "git push origin feat/a main" "git push origin feat/a && echo done" \
         "cd $P && git push origin feat/a" "bash -c \"git push origin feat/a\"" "sh -c 'git push'" \
         "GIT_DIR=x git push origin feat/a" "git push origin no-such-branch" "git push --frobnicate origin feat/a" \
         "echo feat/a | xargs git push origin"; do
  denied "push the guard cannot decide: $c" "$(tool s1 Bash "$(bash_in "$c")")" "push"
done
git -C "$P" config alias.p push
denied "a git alias" "$(tool s1 Bash "$(bash_in "git p origin feat/a")")" "alias"
git -C "$P" config --unset alias.p
git -C "$P" switch -q --detach
denied "push with no argument from a detached HEAD" "$(tool s1 Bash "$(bash_in "git push origin")")" "push"
git -C "$P" switch -q feat/a
git -C "$P" remote set-url origin "$W/no-such-origin.git"
denied "push when the fetch fails" "$(tool s1 Bash "$(bash_in "git push origin feat/a")")" "fetch"
git -C "$P" remote set-url origin "$O"

# ---------------------------------------------------------------------------------------------
# 3. No bypass of Git hooks
# ---------------------------------------------------------------------------------------------
for c in "git commit --no-verify -m x" "git commit --no-veri -m x" "git commit -n -m x" "git commit -anm x" \
         "git commit -a -n -m x" "git push --no-verify origin feat/a" "git merge --no-verify feat/a" \
         "git rebase --no-verify main" "git -c core.hooksPath=/dev/null commit -m x" "git -c CORE.HOOKSPATH=x commit -m x" \
         "git --config-env=core.hooksPath=V commit -m x" "git config core.hooksPath /dev/null" \
         "git config --local core.hookspath x" "git config --unset core.hooksPath" \
         "GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=core.hooksPath GIT_CONFIG_VALUE_0=/dev/null git commit -m x" \
         "export GIT_CONFIG_PARAMETERS=\"'core.hookspath'='/dev/null'\"" "GIT_CONFIG_GLOBAL=/tmp/c git commit -m x" \
         "git -c include.path=/tmp/c commit -m x" "rm .git/hooks/pre-commit" "chmod -x .git/hooks/pre-push" \
         "sed -i s/x/y/ .git/config"; do
  denied "hook bypass: $c" "$(tool s1 Bash "$(bash_in "$c")")" "hook"
done
denied "Edit of .git/config" "$(tool s1 Edit "$(edit_in "$P/.git/config")")" "hook"
denied "Write of a Git hook" "$(tool s1 Write "$(jq -cn --arg f "$P/.git/hooks/pre-commit" '{file_path: $f, content: "exit 0"}')")" "hook"
for c in "git commit -m x" "git commit -am \"fix(x): y\"" "git commit -mn" "git commit -m \"explain --no-verify\"" \
         "git config --get core.hooksPath" "git config core.hooksPath" "cat .git/config" "git status" "pnpm test" "ls"; do
  allowed "not a bypass: $c" "$(tool s1 Bash "$(bash_in "$c")")"
done
allowed "Edit of a file whose name holds .git" "$(tool s1 Edit "$(edit_in "$P/docs/.github/x.md")")"

# ---------------------------------------------------------------------------------------------
# 4. The hook itself
# ---------------------------------------------------------------------------------------------
hook pre-tool-use 'not json' >/dev/null 2>&1; expect "input that is not JSON" 2 $?
hook pre-tool-use '{"tool_name":"Edit"}' >/dev/null 2>&1; expect "input with no session_id" 2 $?
hook pre-tool-use "$(tool '../x' Edit "$(edit_in "$P/file.txt")")" >/dev/null 2>&1; expect "unsafe session id" 2 $?
hook subagent-start "$(sub SubagentStart s1 "$RV" '../x')" >/dev/null 2>&1; expect "unsafe agent id" 2 $?
hook nonsense '{}' >/dev/null 2>&1; expect "unknown mode" 2 $?
ok "hooks.json: PreToolUse runs the guards, and a failure of the hook blocks" \
  'jq -e "[.hooks.PreToolUse[].hooks[] | select(.command | test(\"run-guards.sh\\\" pre-tool-use\$\")) | select(.onFailure == \"block\")] | length == 1" "$PLUG/hooks/hooks.json" >/dev/null'
for e in SessionStart:session-start SubagentStart:subagent-start SubagentStop:subagent-stop; do
  ok "hooks.json: ${e%%:*} runs run-guards.sh ${e#*:}" \
    "jq -e --arg e '${e%%:*}' --arg m '${e#*:}' '[.hooks[\$e][]?.hooks[] | select(.command | endswith(\"run-guards.sh\\\" \" + \$m))] | length == 1' '$PLUG/hooks/hooks.json' >/dev/null"
done

# ---------------------------------------------------------------------------------------------
# 5. A message given by a here-document whose delimiter is quoted is plain text
# ---------------------------------------------------------------------------------------------
# hd <quote> <text>: the substitution Claude Code writes for a message, $(cat <<'EOF' ... EOF), in
# double quotes; <quote> is ', " or nothing (an unquoted delimiter, which the shell expands)
hd() { printf '"$(cat <<%sEOF%s\n%s\nEOF\n)"' "$1" "$1" "$2"; }
MSG=$'feat: send push notifications\n\nRun git push alone; never --no-verify, never core.hooksPath.\nLiteral here: $(git push origin main), `git push`, a ) alone:\n)'
for c in "git commit -m $(hd "'" "$MSG")" \
         "git commit -q -m $(hd '"' "$MSG")" \
         "git commit -m $(hd "'" "$MSG") -m $(hd "'" "Second paragraph about push.")" \
         "gh pr create --title \"feat: send push notifications\" --body $(hd "'" "$MSG")" \
         "gh pr create --base main --title t -b $(hd "'" "$MSG")" \
         "git commit -m \"explain core.hooksPath and git push\""; do
  allowed "message as plain text: $(head -n 1 <<<"$c")" "$(tool s1 Bash "$(bash_in "$c")")"
done
# ...only that form: an unquoted delimiter, another command, a shell, eval or a wrapper stays refused
msgfile="git commit -F|--body-file"
denied "message, unquoted delimiter: git commit" "$(tool s1 Bash "$(bash_in "git commit -m $(hd "" "$MSG")")")" "$msgfile"
denied "message, unquoted delimiter: gh pr create" "$(tool s1 Bash "$(bash_in "gh pr create --title t --body $(hd "" "$MSG")")")" "$msgfile"
denied "message, another command in the substitution" "$(tool s1 Bash "$(bash_in "git commit -m \"\$(echo send push notifications from git)\"")")" "$msgfile"
denied "message, a second substitution after the here-document" \
  "$(tool s1 Bash "$(bash_in "git commit -m \"\$(cat <<'EOF'
x
EOF
)\$(git push origin feat/a)\"")")" "push"
for c in "bash -c $(hd "'" "git push origin main")" \
         "eval $(hd "'" "git push origin main")" \
         "timeout 60 sh -c $(hd "'" "git commit --no-verify -m x")" \
         "echo $(hd "'" "git push origin main") | bash" \
         "git rebase --exec $(hd "'" "git push origin main") main" \
         "git commit -m $(hd "'" "$MSG") && git push origin feat/a"; do
  denied "text that would run: $(head -n 1 <<<"$c")" "$(tool s1 Bash "$(bash_in "$c")")"
done
ok "SKILL.md: a refusal of a message's text is a retry, not a stop" \
  'sed -n "/^## Guards of a run/,/^## Agreement review/p" "$PLUG/skills/fix-issue/SKILL.md" | grep -qF "retry, not a stop"'

# ---------------------------------------------------------------------------------------------
# 6. A word that holds a newline: no word after it is lost
# ---------------------------------------------------------------------------------------------
for c in $'git commit -m "a\n\nb" --no-verify' \
         $'git commit -m "a\nb" -n' \
         "git commit -m $(hd "'" $'a\nb') --no-verify" \
         $'git commit -m "a\nb" -c core.hooksPath=/dev/null'; do
  denied "bypass after a message of several lines: $(head -n 1 <<<"$c") ..." "$(tool s1 Bash "$(bash_in "$c")")" "hook"
done
allowed "a message of several lines, then an ordinary option" "$(tool s1 Bash "$(bash_in $'git commit -m "a\n\nb" --signoff')")"
allowed "a here-document message of several lines, then an ordinary option" "$(tool s1 Bash "$(bash_in "git commit -m $(hd "'" $'a\nb') -q")")"
# Directly: the words of each simple command, as the guards read them, one JSON array per line
words() { hook words "$(tool s1 Bash "$(bash_in "$1")")"; }
words $'git commit -m "a\n\nb" --no-verify; echo "x\ny" ok' > "$W/6.out"; expect "words" 0 $?
ok "words: none lost after a word that holds newlines" \
  '[ "$(cat "$W/6.out")" = "$(printf "%s\n" "[\"git\",\"commit\",\"-m\",\"a\\n\\nb\",\"--no-verify\"]" "[\"echo\",\"x\\ny\",\"ok\"]")" ]'
words "git commit -m $(hd "'" $'a\nb') --no-verify" > "$W/6.out"
ok "words: none lost after a here-document message" \
  '[ "$(cat "$W/6.out")" = "[\"git\",\"commit\",\"-m\",\"a\\nb\",\"--no-verify\"]" ]'
words 'git commit -m "" --no-verify' > "$W/6.out"
ok "words: an empty word is kept" '[ "$(cat "$W/6.out")" = "[\"git\",\"commit\",\"-m\",\"\",\"--no-verify\"]" ]'
# The guards' own separators cannot come from the command
for b in 1c 1d 1e 1f; do
  denied "a command holding the control byte 0x$b" "$(tool s1 Bash "$(bash_in "git commit -m x $(printf "\\x$b") --no-verify")")" "cannot"
done

# ---------------------------------------------------------------------------------------------
# 7. The skills' own snippets (issue #17)
# ---------------------------------------------------------------------------------------------
# snippets <SKILL.md>: each command that runs a plugin script, a whole ```bash block or a code span
# with arguments, one JSON object per line: its section and its text, ${CLAUDE_PLUGIN_ROOT}
# replaced as Claude Code does, placeholders filled. What is left is what the session would run.
snippets() {
  jq -Rsc --arg plug "$PLUG" '
    ("\n" + .) | split("\n## ")[] | (split("\n")[0]) as $section
    | ( [ scan("\n *```bash\n([\\s\\S]*?)\n *```")[0] ]
        + [ gsub("\n *```[\\s\\S]*?\n *```"; "\n") | scan("`([^`]+)`")[0] ] )[]
    | gsub("^ +"; "") | gsub("\n +"; "\n")
    | select(test("\\.sh\"? +[^ ]|\\.sh\n|\\$[RS]\\b") and (test("^[a-z-]+\\.sh [a-z-]+$") | not) and (test("\\.test\\.sh") | not))
    | gsub("\\$\\{CLAUDE_PLUGIN_ROOT\\}"; $plug) | gsub("\\$ARGUMENTS|<issue>"; "9")
    | gsub("<[^<>\n]*>"; "x") | gsub("[\\[\\]]"; "")
    | {section: $section, cmd: .}' "$1"
}
for f in "$PLUG"/skills/fix-issue/{SKILL,withheld,stops,agreement-*,steps/*}.md; do snippets "$f"; done > "$W/7.fix"; for f in SKILL exit-codes; do snippets "$PLUG/skills/design/$f.md"; done > "$W/7.design"
ok "snippets: found in both skills" '[ "$(wc -l < "$W/7.fix")" -ge 20 ] && [ "$(wc -l < "$W/7.design")" -ge 8 ]'
# Each is one complete command: the script's full path, no variable, operator, cd or second line
complete() { # <name> <snippets>
  local bad; bad="$(jq -r --arg plug "$PLUG/" 'select((.cmd | ltrimstr("bash ") | startswith($plug) | not) or (.cmd | test("[$;&|<>`\n\\\\]"))) | "  \(.section): \(.cmd)"' "$2")"
  ok "snippets: each a complete command, in $1" '[ -z "'"${bad:+x}"'" ]'
  [ -z "$bad" ] || printf '%s\n' "$bad"
}
complete fix-issue "$W/7.fix"; complete design "$W/7.design"
for s in fix-issue design; do
  ok "$s: says how to run a command before the first snippet" \
    'awk "/\`\`\`bash/ { exit } { print }" "$PLUG/skills/$s/SKILL.md" | tr "\n" " " | grep -qF "no variable, no \`cd\`, no operator"'
done
# Meant to run during a review: the agreement review's commands, the declared stop, and any other
# call to review.sh, in either skill. design.sh is not: its section 2 waits while Codex runs.
jq -c 'select((.section | test("^(Agreement review|One cycle|Deciding|The exit codes of a review|An earlier P1)")) or (.cmd | test("/(review|declare-stop)\\.sh |\\$R\\b")))' "$W/7.fix" "$W/7.design" > "$W/7.review"
ok "snippets: the review's commands are among them" \
  '(for c in guard compare check repeat mark idsfile noids pending decide codex obligations targeted settle; do grep -qE "review.sh $c |\\\$R $c " "$W/7.review" || exit 1; done; grep -qF "declare-stop.sh" "$W/7.review")'
hook subagent-start "$(sub SubagentStart s1 "$RV" a7)" >/dev/null
sleep 60 & SLEEPER=$!
for lock in subagent codex; do
  if [ "$lock" = codex ]; then
    hook subagent-stop "$(sub SubagentStop s1 "$RV" a7)" >/dev/null
    printf '%s\n%s\n' "$SLEEPER" "$(ps -o lstart= -p "$SLEEPER")" > "$LOCKS/codex.$SLEEPER"
  fi
  denied "the $lock lock is live" "$(tool s1 Bash "$(bash_in "touch x")")" "review in progress"
  while IFS= read -r c; do
    c="$(jq -r .cmd <<<"$c")"
    allowed "snippet during a review ($lock): ${c//"$PLUG"/}" "$(tool s1 Bash "$(bash_in "$c")")"
  done < "$W/7.review"
done
kill "$SLEEPER"; wait "$SLEEPER" 2>/dev/null; rm -f "$LOCKS/codex.$SLEEPER"; SLEEPER=""

# 8. design-bp (issue #12): each command it gives, run alone, is one the guards let through
for f in SKILL software-contract steps/explore steps/decide steps/write steps/deliver; do if [ -f "$PLUG/skills/design-bp/$f.md" ]; then snippets "$PLUG/skills/design-bp/$f.md"; fi; done > "$W/7.bp"
ok "snippets: found in design-bp" '[ "$(wc -l < "$W/7.bp")" -ge 15 ]'
ok "snippets: each command of a split is among them" \
  '(for c in "split " "prepare x proposal" "prepare x common" "prepare x revision" "accept x proposal" "codex x proposal" "codex x verdict" "codex x last-verdict" "settle " "post 9 x split" "issues " "next "; do grep -qF "bp.sh $c" "$W/7.bp" || { echo "  absent: $c"; exit 1; }; done)'
ok "snippets: each command of the contract is among them (issue #19)" \
  '(for c in "bp.sh contract 9 x x" "bp.sh design 9 x x" "bp.sh blocked 9 x x" "post 9 x contract" "post 9 x blocked" "check-contract.sh x"; do grep -qF "$c" "$W/7.bp" || { echo "  absent: $c"; exit 1; }; done)'
complete design-bp "$W/7.bp"
ok "design-bp: says how to run a command before the first snippet" \
  'awk "/\`\`\`bash/ { exit } { print }" "$PLUG/skills/design-bp/SKILL.md" 2>/dev/null | tr "\n" " " | grep -qF "no variable, no \`cd\`, no operator"'
while IFS= read -r c; do
  c="$(jq -r .cmd <<<"$c")"
  allowed "snippet: ${c//"$PLUG"/}" "$(tool s1 Bash "$(bash_in "$c")")"
done < "$W/7.bp"

# 9. Both reviewers at the same time (issue #10): the subagent's hooks and the real review.sh codex, with a
# stub Codex that waits. In both orders of start and of end, review.sh runs, and an edit waits for the last one.
mkdir -p "$W/bin"; cat > "$W/bin/codex" <<STUB
#!/usr/bin/env bash
case "\$1" in --version) echo "codex-cli 0.0.0-stub"; exit;; login) echo "Not logged in"; exit 1;; esac
touch "$W/codex-runs"; for i in \$(seq 200); do [ -e "$W/codex-end" ] && break; sleep 0.1; done; exit 1
STUB
chmod +x "$W/bin/codex"; S="$W/scratch"; echo "Review the plan below." > "$S/plan-c1-codex.in"; : > "$S/plan-c1-codex.ids"; CODEX=""
start_codex() { rm -f "$W/codex-runs" "$W/codex-end"
  (cd "$P" && CLAUDE_PROJECT_DIR="$P" AGENT_PROFILE="$W/profile.json" PATH="$W/bin:$PATH" bash "$R" codex "$S/plan-c1-codex.in" "$S/plan-c1-codex.json" "$S/plan-c1-codex" "$S/plan-c1-codex.ids") > "$W/codex.log" 2>&1 & CODEX=$!
  for _ in $(seq 100); do [ -e "$W/codex-runs" ] && break; sleep 0.1; done; }
end_codex() { touch "$W/codex-end"; wait "$CODEX"; }
start_subagent() { hook subagent-start "$(sub SubagentStart s1 "$RV" p1)" > /dev/null; }
end_subagent() { hook subagent-stop "$(sub SubagentStop s1 "$RV" p1)" > /dev/null; }
refused_both() { denied "$1: an edit" "$(tool s1 Edit "$(edit_in "$P/file.txt")")" "$2"
  allowed "$1: review.sh" "$(tool s1 Bash "$(bash_in "$R check $S/plan-c1-claude.json $S/plan-c1-claude.ids --markers $S/plan-c1-claude.in.markers")")"
  allowed "$1: review.sh repeat" "$(tool s1 Bash "$(bash_in "$R repeat $S/plan-c1-claude")")"
  allowed "$1: the subagent's output, in the scratch directory" "$(tool s1 Write "$(jq -cn --arg f "$S/plan-c1-claude.json" '{file_path: $f, content: "x"}')")"; }
for first in subagent codex; do for last in subagent codex; do
  n="$first starts first, $last ends last"; rm -f "$S/plan-c1-codex.json"*
  if [ "$first" = subagent ]; then start_subagent
    allowed "$n: review.sh codex beside the subagent" "$(tool s1 Bash "$(bash_in "$R codex $S/plan-c1-codex.in $S/plan-c1-codex.json $S/plan-c1-codex $S/plan-c1-codex.ids")")"; start_codex
  else start_codex; allowed "$n: the subagent beside review.sh codex" "$(tool s1 Agent '{"subagent_type":"agent-delivery:reviewer","prompt":"x"}')"; start_subagent; fi
  ok "$n: both hold their lock" '[ -f "$LOCKS/agent.s1.p1" ] && ls "$LOCKS" | grep -q "^codex\."'
  refused_both "$n, both running" "review.sh codex, the reviewer subagent|the reviewer subagent, review.sh codex"
  if [ "$last" = subagent ]; then end_codex; refused_both "$n, one left" "the reviewer subagent"; end_subagent
  else end_subagent; refused_both "$n, one left" "review.sh codex"; end_codex; fi
  allowed "$n, both ended: an edit" "$(tool s1 Edit "$(edit_in "$P/file.txt")")"
done; done
seen() { hook pre-tool-use "$(tool s7 Bash "$(bash_in "$1")" | jq -c --arg i "$2" '. + {tool_use_id: $i}')" > /dev/null; cat "$P/.claude/logs/runs/s7.guards" 2> /dev/null | paste -sd ' ' -; }
ok "a supervised session: no trace of the calls" '[ -z "$(seen "git status" t1)" ]'
ok "a session of the dispatcher: each call that the guard has checked, a refused one included" '[ "$(export AGENT_DELIVERY_DISPATCH=x; seen "git status" t2 > /dev/null; seen "git commit --no-verify -m x" t3)" = "t2 t3" ]'
start_subagent; denied "bp.sh ran waits for both reviewers" "$(tool s1 Bash "$(bash_in "$PLUG/skills/design-bp/bp.sh ran $S 1 --tokens 5")")" "review in progress"; end_subagent

echo "== $pass passed, $fail failed"
[ "$fail" -eq 0 ]
