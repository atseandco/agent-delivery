#!/usr/bin/env bash
# Tests security-pass.sh (issue #13): which diff gets the security pass, what the pass is given, what it
# may answer, and what follows. No model is called: each answer is a fixture, on an invented product.
#
#   bash plugins/agent-delivery/skills/fix-issue/security-pass.test.sh   # needs pnpm and the npm registry
set -u
HERE="$(cd "$(dirname "$(realpath "$0")")" && pwd)"; S="$HERE/security-pass.sh"
W="$(mktemp -d)"; trap 'rm -rf "$W"' EXIT
pass=0; fail=0
expect() { if [ "$2" = "$3" ]; then echo "PASS $1 (exit $3)"; pass=$((pass+1)); else echo "FAIL $1 (expected $2, got $3)"; fail=$((fail+1)); tail -4 "$W/log" 2>/dev/null | sed 's/^/    /'; fi; }
ok() { if eval "$2"; then echo "PASS $1"; pass=$((pass+1)); else echo "FAIL $1"; fail=$((fail+1)); tail -4 "$W/log" 2>/dev/null | sed 's/^/    /'; fi; }
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.invalid GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.invalid
export AGENT_WITHHELD_DIR="$W/withheld" CLAUDE_CODE_SESSION_ID=s1; unset AGENT_PROFILE CLAUDE_PROJECT_DIR
P="$W/product"; git init -q -b main "$P"; mkdir -p "$P/auth" "$P/docs" "$P/.claude"
printf 'one\ntwo\nthree is a line of the door\n' > "$P/auth/door.ts"; echo d > "$P/docs/a.md"
jq -n '{schema: "agent-profile/1", repository: "o/r", logins: {agent: "bot", maintainer: "maint"}, decisions_index: "docs/a.md",
  issues: {convention: "docs/a.md", classification: "labels", labels: []}, protected_paths: [{class: 9, patterns: ["x"]}],
  verification: [{paths: ["**"], commands: ["true"]}],
  run_bounds: {attempts_per_issue: 3, main_moved_free_stops_per_issue: 2, minutes_per_run: 180, minutes_per_codex_review: 15},
  sensitive_areas: [{paths: ["auth/**"], stake: "who is let in"}, {paths: ["billing/**"], stake: "what is paid"}]}' > "$P/.claude/agent-profile.json"
git -C "$P" add -A; git -C "$P" commit -qm one; git -C "$P" switch -qc work
R() { (cd "$P" && bash "$S" "$@") > "$W/log" 2>&1; }
back() { git -C "$P" reset -q --hard main; git -C "$P" clean -qfd; rm -rf "$W/d"; mkdir "$W/d"; }
finding() { jq -n --arg o "${1:-introduced}" '{title: "Anyone opens the door without a badge", entry: "the badge header of the request", path_to_harm: "the header is read, never verified, then the door opens", location: "auth/door.ts:3", quote: "three is a line of the door", origin: $o, fix: "verify the badge first"}'; }
answer() { # <pass> <jq filter on the findings>
  jq -n --argjson m "$(jq -R . "$W/d/security-p$1.in.markers" | jq -s .)" --argjson f "$(finding | jq -s "$2")" '{findings: $f, read_markers: $m}' > "$W/d/security-p$1.json"; }

# ---- is there a pass at all? ----------------------------------------------------------------------
back; echo more >> "$P/docs/a.md"; R prepare "$W/d"; expect "a diff that touches no sensitive area" 1 $?
ok "says so, and writes no input" 'grep -qi "no sensitive area" "$W/log" && [ -z "$(ls "$W/d")" ]'
back; jq 'del(.sensitive_areas)' "$P/.claude/agent-profile.json" > "$W/p"; echo more >> "$P/auth/door.ts"
AGENT_PROFILE="$W/p" R prepare "$W/d"; expect "a profile without the key" 1 $?
ok "says so" 'grep -q "sensitive_areas" "$W/log" && [ -z "$(ls "$W/d")" ]'
jq '.sensitive_areas = []' "$P/.claude/agent-profile.json" > "$W/p"; AGENT_PROFILE="$W/p" R prepare "$W/d"; expect "a malformed key is no reason to skip" 3 $?
back; R prepare "$W/d"; expect "no change" 1 $?
R prepare "$P/d"; expect "a directory inside the work tree" 2 $?
back; git -C "$P" mv auth/door.ts docs/door.ts; R prepare "$W/d"; expect "a rename out of a sensitive area" 0 $?
back; mkdir -p "$P/billing"; echo new > "$P/billing/new.ts"; R prepare "$W/d"; expect "a new file, never added" 0 $?
ok "is in the input" 'grep -qF "+new" "$W/d/security-p1.in"'
back; echo more >> "$P/auth/door.ts"; git -C "$P" commit -qam two; R prepare "$W/d"; expect "a commit of the branch counts too" 0 $?

# ---- what the pass is given ----------------------------------------------------------------------
back; echo "four" >> "$P/auth/door.ts"; echo more >> "$P/docs/a.md"; R prepare "$W/d"; expect "a diff that touches one" 0 $?
IN="$W/d/security-p1.in"
ok "the area and what is at stake, that one alone" 'grep -qF "auth/door.ts: who is let in" "$IN" && ! grep -qF "what is paid" "$IN"'
ok "the whole diff" 'grep -qF "+four" "$IN" && grep -qF "+more" "$IN"'
ok "marked, and the input named" '[ -s "$IN.markers" ] && grep -qF "$IN" "$W/log"'
R prepare "$W/d"; expect "prepared again before an answer" 0 $?
back; echo "gh""p_$(printf 'a%.0s' $(seq 36))" >> "$P/auth/door.ts"; R prepare "$W/d"; expect "a secret in the diff is not sent" 3 $?
ok "no input is left" '[ ! -e "$W/d/security-p1.in" ]'

# ---- what it may answer --------------------------------------------------------------------------
begin() { back; echo "four" >> "$P/auth/door.ts"; R prepare "$W/d"; }
begin; R accept "$W/d"; expect "no answer yet" 2 $?
answer 1 '[]'; R accept "$W/d" --model m --tokens 1000 --seconds 20; expect "no finding" 0 $?
ok "go on, and the call is told" 'grep -q "^next: go on" "$W/log" && grep -qF "m, 1000 tokens, 20 seconds" "$W/log"'
R accept "$W/d"; expect "accepted once" 12 $?
echo five >> "$P/auth/door.ts"; R prepare "$W/d"; expect "no second pass when nothing was to fix" 12 $?
wrong() { begin; answer 1 "$2"; R accept "$W/d"; expect "refused: $1" 5 $?; }
wrong "no entry" 'map(.entry = " ")'
wrong "no path to the harm" 'map(.path_to_harm = "")'
wrong "no line" 'map(.location = "auth/door.ts")'
wrong "a line that the file does not have" 'map(.location = "auth/door.ts:99")'
wrong "a file that is not there" 'map(.location = "auth/none.ts:1")'
wrong "introduced in a file that the change leaves alone" 'map(.location = "docs/a.md:1")'
wrong "an unknown origin" 'map(.origin = "maybe")'
begin; answer 1 '[]'; jq '.read_markers = []' "$W/d/security-p1.json" > "$W/x" && mv "$W/x" "$W/d/security-p1.json"; R accept "$W/d"; expect "refused: an input not read whole" 5 $?
R prepare "$W/d"; expect "asked once more" 0 $?
ok "told why, with new markers" 'grep -qF "was refused" "$W/d/security-p1.in" && [ -e "$W/d/security-p1.refused.json" ] && [ ! -e "$W/d/security-p1.json" ]'
echo '{}' > "$W/d/security-p1.json"; R accept "$W/d"; expect "refused twice" 5 $?
R prepare "$W/d"; expect "is not asked a third time" 12 $?

# ---- what follows --------------------------------------------------------------------------------
begin; answer 1 '.'; R accept "$W/d"; expect "a weakness that the change introduces" 0 $?
ok "is to fix, then step 6 and one more pass" 'grep -E "^next: fix" "$W/log" | grep -F "step 6" | grep -qF "prepare"'
ok "it is not withheld: fixed before any push, it may be named" '[ ! -e "$W/withheld" ]'
R prepare "$W/d"; expect "no second pass before a fix" 12 $?
sed -i 's/four/fixed/' "$P/auth/door.ts"; R prepare "$W/d"; expect "one more after a fix" 0 $?
ok "it is told of the first pass's finding" 'grep -qF "Anyone opens the door" "$W/d/security-p2.in" && grep -qF "+fixed" "$W/d/security-p2.in"'
answer 2 '.'; R accept "$W/d"; expect "the second pass finds again" 0 $?
ok "it is fixed, and there is no third pass" 'grep -E "^next: fix" "$W/log" | grep -qF "no third pass"'
echo again >> "$P/auth/door.ts"; R prepare "$W/d"; expect "never a third" 12 $?
begin; answer 1 'map(.origin = "existing")'; R accept "$W/d"; expect "a weakness that main holds already" 0 $?
ok "is withheld by the script, and asks for no fix" '[ -s "$W/withheld/o__r/W1.json" ] && grep -q "W1" "$W/log" && grep -q "^next: go on" "$W/log"'
echo "Anyone opens the door without a badge" > "$W/t"; (cd "$P" && bash "$HERE/withheld.sh" check "$W/t") > "$W/log" 2>&1; expect "and kept out of a public text" 15 $?
begin; answer 1 'map(.quote = "words that are nowhere in it")'; R accept "$W/d"; ok "a quote that is not found is said, and refuses nothing" 'grep -qi "quote is not found" "$W/log" && [ -e "$W/d/security-p1.accepted" ]'

echo "== $pass passed, $fail failed"
[ "$fail" -eq 0 ]
