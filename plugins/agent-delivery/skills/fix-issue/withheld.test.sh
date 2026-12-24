#!/usr/bin/env bash
# Tests withheld.sh (issue #13): a weakness that main holds, or that a change leaves open, is kept
# outside git and in no public text. Each text a run publishes is tried here: the plan, the declared
# stop, the run record, a commit, a push, a pull request and a comment. Those of the design skills are
# tried in their own suites. GitHub is a stub; the weaknesses are invented.
#
#   bash plugins/agent-delivery/skills/fix-issue/withheld.test.sh   # from the repository root
set -u
HERE="$(cd "$(dirname "$(realpath "$0")")" && pwd)"; PLUG="$(cd "$HERE/../.." && pwd)"
W="$(mktemp -d)"; trap 'rm -rf "$W"' EXIT
S="$HERE/withheld.sh"
pass=0; fail=0
expect() { if [ "$2" = "$3" ]; then echo "PASS $1 (exit $3)"; pass=$((pass+1)); else echo "FAIL $1 (expected $2, got $3)"; fail=$((fail+1)); tail -3 "$W/log" 2>/dev/null | sed 's/^/    /'; fi; }
ok() { if eval "$2"; then echo "PASS $1"; pass=$((pass+1)); else echo "FAIL $1"; fail=$((fail+1)); tail -3 "$W/log" 2>/dev/null | sed 's/^/    /'; fi; }

# ---- a product, its origin, and a stub of gh ------------------------------------------------------
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.invalid GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.invalid
P="$W/product"; git init -q --bare -b main "$W/origin.git"; git init -q -b main "$P"; mkdir -p "$P/src" "$P/.claude" "$W/bin"
printf 'one\ntwo\n' > "$P/src/door.ts"; printf 'a\n' > "$P/src/other.ts"; printf '.claude/logs/\n' > "$P/.gitignore"
jq -n '{schema: "agent-profile/1", repository: "o/r", logins: {agent: "bot", maintainer: "maint"}, run_bounds: {attempts_per_issue: 3, main_moved_free_stops_per_issue: 2, minutes_per_run: 180, minutes_per_codex_review: 15}}' > "$P/.claude/agent-profile.json"
git -C "$P" add -A; git -C "$P" commit -qm one; git -C "$P" remote add origin "$W/origin.git"; git -C "$P" push -q origin main
git -C "$P" switch -qc work; echo b >> "$P/src/other.ts"; git -C "$P" commit -qam two
cat > "$W/bin/gh" <<STUB
#!/usr/bin/env bash
printf '%s\n' "\$*" >> "$W/gh-calls"
case "\$*" in
  *visibility*) [ -s "$W/visibility" ] || { echo "HTTP 502" >&2; exit 1; }; cat "$W/visibility"; exit;;
  *"--jq .full_name"*) echo o/r; exit;;
  *--paginate*) echo '[[]]'; exit;;
esac
for a in "\$@"; do case "\$a" in body=@*) cp "\${a#body=@}" "$W/posted";; esac; done
echo https://github.invalid/1
STUB
chmod +x "$W/bin/gh"; export PATH="$W/bin:$PATH" AGENT_WITHHELD_DIR="$W/withheld" CLAUDE_CODE_SESSION_ID=s1 CLAUDE_PROJECT_DIR="$P"
unset AGENT_PROFILE
public() { echo public > "$W/visibility"; }
R() { (cd "$P" && "$@") > "$W/log" 2>&1; }
check() { printf '%s\n' "$1" > "$W/t"; R bash "$S" check "$W/t"; }
TITLE="The door opens with an expired badge"; QUOTE='if (badge.seen) return open(door)'; PLACE=src/door.ts
point() { jq -n --arg t "$TITLE" --arg q "$QUOTE" '{titles: [$t], quotes: [$q], places: ["src/door.ts:12-14"], from: "reviewer", detail: "Whoever keeps a badge after leaving walks in as before, at any hour. Short."}'; }

# ---- nothing withheld: nothing changes, and GitHub is not asked ----------------------------------
public; check "$TITLE"; expect "nothing withheld: any text passes" 0 $?
ok "and GitHub is not asked" '[ ! -e "$W/gh-calls" ]'

# ---- recording -----------------------------------------------------------------------------------
point > "$W/p.json"; R bash "$S" add "$W/p.json"; expect "a point is recorded" 0 $?
ok "it has an identifier" 'grep -q "W1" "$W/log"'
ok "outside the work tree, for its owner alone" '[ -z "$(git -C "$P" status --porcelain)" ] && [ "$(stat -c %a "$W"/withheld/o__r/W1.json)" = 600 ]'
echo '{"titles": [" "], "quotes": [], "places": ["src/door.ts"]}' > "$W/bad.json"; R bash "$S" add "$W/bad.json"; expect "a point without a title is refused" 2 $?
echo '{"titles": ["XSS"], "quotes": [], "places": ["src/door.ts"]}' > "$W/bad.json"; R bash "$S" add "$W/bad.json"; expect "a title too short to look for is refused" 2 $?
AGENT_WITHHELD_DIR="$P/x" R bash "$S" add "$W/p.json"; expect "a place inside the work tree is refused" 2 $?
jq -n --arg t "A second weakness of the same door" '{blocking_findings: [{title: "first of the list"}, {title: $t, location: "src/door.ts:40", evidence: {source: "src/door.ts", quote: "const every = allow(all)"}, detail: "d"}]}' > "$W/out.json"
R bash "$S" add "$W/out.json" blocking_findings 2; expect "a finding is taken from a reviewer's output" 0 $?
ok "with its title, quote and place" 'jq -e ".titles == [\"A second weakness of the same door\"] and .quotes == [\"const every = allow(all)\"] and (.places | index(\"src/door.ts:40\"))" "$W/withheld/o__r/W2.json" > /dev/null'
R bash "$S" add "$W/out.json" blocking_findings 9; expect "a finding that is not there" 2 $?
rm "$W/withheld/o__r/W2.json"

# ---- what the check refuses ----------------------------------------------------------------------
check "Nothing here."; expect "a text that names nothing" 0 $?
check "A point of this run waits for the maintainer."; expect "the public sentence" 0 $?
check "Fixed: $TITLE"; expect "its title" 15 $?
ok "the refusal names the kind and the point, never the words" 'grep -q "title of W1" "$W/log" && ! grep -qF "expired" "$W/log"'
check "the DOOR **opens** with
> an \`expired\` badge"; expect "its title in another case, wrapped and marked up" 15 $?
check "see $QUOTE"; expect "its quote" 15 $?
check '{"evidence": "if (badge.seen)\n+  return open(door)"}'; expect "its quote, escaped in JSON" 15 $?
check "Whoever keeps a badge after leaving walks in as before, at any hour."; expect "a sentence of its detail" 15 $?
check "at src/door.ts:12"; expect "its place, with the line" 15 $?
check "at src/door.ts, line 13"; expect "its place, a line of the range in words" 15 $?
check "door.ts#L10-L20"; expect "its place, a range around it, by the file's name" 15 $?
check "look at src/door.ts again"; expect "its file alone, which the change does not touch" 15 $?
check "look at my-src/door.tsx again"; expect "another file whose path holds it" 0 $?
check "src/other.ts:12 is fine"; expect "the same line of another file" 0 $?
echo c >> "$P/src/door.ts"
check "Changes src/door.ts."; expect "its file alone, when the change touches it: the diff says it" 0 $?
check "Changes src/door.ts:90."; expect "another line of that file" 0 $?
check "Changes src/door.ts:13."; expect "but never its line" 15 $?
git -C "$P" checkout -q src/door.ts
check2() { printf '%s\n' "$1" > "$W/t"; CLAUDE_CODE_SESSION_ID=s2 R bash "$S" check "$W/t"; }
check2 "the plan touches src/door.ts"; expect "a later run may name the file" 0 $?
check2 "$TITLE"; expect "not the title" 15 $?
check2 "src/door.ts:12"; expect "nor the line" 15 $?
R bash "$S" check "$W/none"; expect "no such text" 2 $?
cp "$W/withheld/o__r/W1.json" "$W/keep"; echo '{' > "$W/withheld/o__r/W1.json"
check "Nothing here."; expect "a point that cannot be read refuses every text" 2 $?
cp "$W/keep" "$W/withheld/o__r/W1.json"
mv "$P/.claude/agent-profile.json" "$W/prof"; check "$TITLE"; expect "without a profile, every repository's points count" 15 $?; mv "$W/prof" "$P/.claude/agent-profile.json"

# ---- who may read the repository -----------------------------------------------------------------
echo private > "$W/visibility"; check "$TITLE"; expect "a private repository" 0 $?
ok "it says so" 'grep -qi "private" "$W/log"'
echo internal > "$W/visibility"; check "$TITLE"; expect "an internal one is not private" 15 $?
: > "$W/visibility"; check "$TITLE"; expect "a visibility that cannot be read means public" 15 $?
R bash "$S" visibility; ok "and is said to" 'grep -qx "public" "$W/log"'
echo private > "$W/visibility"; printf '%s\n' "$TITLE" > "$W/t"; R bash "$S" check --public "$W/t"; expect "another repository is taken as public" 15 $?
public

# ---- what the maintainer reads -------------------------------------------------------------------
R bash "$S" list; ok "the list gives the whole point, and says when no way to report is given" 'grep -qF "$TITLE" "$W/log" && grep -qF "src/door.ts:12-14" "$W/log" && grep -qi "no SECURITY.md" "$W/log"'
printf '# Security\nWrite to the door keeper.\n' > "$P/SECURITY.md"; R bash "$S" list; ok "and the way SECURITY.md gives" 'grep -qF "Write to the door keeper." "$W/log"'; rm "$P/SECURITY.md"

# ---- each public text of a run, with the title, the quote and the place --------------------------
hook() { jq -cn --arg c "$1" --arg d "$P" '{session_id: "s1", hook_event_name: "PreToolUse", cwd: $d, tool_name: "Bash", tool_input: {command: $c}}' | timeout 60 bash "$PLUG/hooks/run-guards.sh" pre-tool-use > "$W/log" 2>&1; }
denied() { hook "$2"; ok "$1" '[ "$(jq -r .hookSpecificOutput.permissionDecision "$W/log" 2>/dev/null)" = deny ] && grep -q "Run guard: withheld" "$W/log"'; }
allowed() { hook "$2"; ok "$1" '[ ! -s "$W/log" ]'; }
plan() { printf '## Plan\n%s\n## Obligations\nnone\n## Ledger\n%s\n## Question\n%s\n' "$1" "$2" "$3" > "$W/plan.md"; rm -f "$W/posted"; R bash "$HERE/run-plan.sh" post 7 stop "$W/plan.md"; }
record() { # a closed run, whose workspace is the text
  mkdir -p "$W/runs"; rm -f "$W"/runs/run-* "$W/posted"
  jq -n --arg w "$1" '{schema: "run-record/1", run_id: "r1", issue: 7, workspace: $w, session_id: "s1", status: "closed", started_at: "2026-01-01T00:00:00Z", ended_at: "2026-01-01T01:00:00Z", duration_seconds: 60}' > "$W/runs/run-r1.json"
  RUN_LOG_DIR="$W/runs" R bash "$PLUG/hooks/run-record.sh" publish; }
for kind in title quote place; do
  case "$kind" in title) t="$TITLE" ;; quote) t="$QUOTE" ;; place) t="src/door.ts:12" ;; esac
  plan "$t" - -; expect "Run plan, its plan: a withheld $kind" 15 $?; ok "nothing posted" '[ ! -e "$W/posted" ]'
  plan - - "$t"; expect "Run plan, its question: a withheld $kind" 15 $?; ok "nothing posted" '[ ! -e "$W/posted" ]'
  rm -f "$W/posted"; R bash "$HERE/declare-stop.sh" 7 review - - "step 7, $t"; expect "declared stop: a withheld $kind" 15 $?; ok "nothing posted" '[ ! -e "$W/posted" ]'
  record "$t"; ok "run record: a withheld $kind is not posted, and the record stays" '[ ! -e "$W/posted" ] && [ -e "$W/runs/run-r1.json" ]'
  printf 'x\n\n%s\n' "$t" > "$W/body.md"; q="${t//\'/}"
  denied "commit message: a withheld $kind" "git commit -m '$q'"
  denied "commit message in a file: a withheld $kind" "git commit -F $W/body.md"
  denied "pull request title: a withheld $kind" "gh pr create --title '$q' --body-file /dev/null"
  denied "pull request body: a withheld $kind" "gh pr create --title t --body '$q'"
  denied "pull request body in a file: a withheld $kind" "gh pr create --draft --title t --body-file $W/body.md"
  denied "pull request body, the file after an equals sign: a withheld $kind" "gh pr create --title t --body-file=$W/body.md"
  denied "pull request changed: a withheld $kind" "gh api -X PATCH repos/{owner}/{repo}/pulls/9 -F body=@$W/body.md"
  denied "issue comment: a withheld $kind" "gh issue comment 7 --body-file $W/body.md"
  denied "issue opened: a withheld $kind" "gh issue create --title t --body-file $W/body.md"
  git -C "$P" commit -q --allow-empty -m "fix: x" -m "$t"
  denied "push of a commit message: a withheld $kind" "git push -u origin work"
  git -C "$P" reset -q --hard HEAD~1
done
rm -f "$W/posted"; plan "a plan" - -; expect "a clean plan is posted" 0 $?
rm -f "$W/posted"; R bash "$HERE/declare-stop.sh" 7 review - - "step 7. A point of this run waits for the maintainer."; expect "a clean stop is posted" 0 $?
record workspace; ok "a clean record is posted" '[ -e "$W/posted" ]'
echo clean > "$W/clean.md"
allowed "a clean commit" "git commit -m 'fix: x'"
allowed "a clean pull request" "gh pr create --title t --body-file $W/clean.md"
allowed "a clean push" "git push -u origin work"
allowed "GitHub is read as before" "gh issue view 7 --json body -q .body"
echo "// $TITLE" >> "$P/src/other.ts"; git -C "$P" commit -qam "fix: y"
denied "push of a line that says the title" "git push -u origin work"
git -C "$P" reset -q --hard HEAD~1; echo "$QUOTE" >> "$P/src/other.ts"; git -C "$P" commit -qam "fix: y"
allowed "code that main holds already is no text: its quote in a diff passes" "git push -u origin work"
git -C "$P" reset -q --hard HEAD~1
denied "a body on standard input cannot be read" "gh pr create --title t --body-file -"
denied "nor a body in a variable" 'gh pr create --title t --body "$BODY"'
denied "nor a file that is not there" "gh pr create --title t --body-file $W/absent.md"
denied "nor text that a shell runs" "bash -c 'gh pr create --title t --body x'"
# ---- a text of an ordinary size and more ----------------------------------------------------------
# 1 MB of code, several quotes on each line, five points. An answer in 20 seconds is slow, but is one.
for i in 2 3 4 5; do jq --arg i "$i" '.id = "W\($i)" | .titles = ["Window \($i) opens from the street"] | .quotes = ["if (pane\($i).loose) return lift(pane\($i))"] | .places = ["src/window\($i).ts:\($i)0"]' "$W/withheld/o__r/W1.json" > "$W/withheld/o__r/W$i.json"; done
code() { awk -v n="$1" 'BEGIN { while (size < n) { l = sprintf("  row(\"key.%d\", \"it\\n\", { \"a\": \"b\", c: `d` }); // \"other.ts:%d\"", ++i, i); size += length(l) + 1; print l } }'; }
large() { local from=$SECONDS; R timeout 40 bash "$S" "${@:3}"; expect "$1" "$2" $?; ok "$1: in time" '[ '$((SECONDS - from))' -le 20 ]'; }
commit_all() { git -C "$P" add -A; git -C "$P" commit -qm "fix: large"; }
code 1000000 > "$P/src/large.ts"; cp "$P/src/large.ts" "$W/large"; commit_all
large "1 MB of added lines" 0 commits origin/main HEAD
large "1 MB of text" 0 check "$W/large"
tr '\n' ' ' < "$W/large" > "$W/line"; large "1 MB on one line" 0 check "$W/line"
printf '/*\n * The door opens with\n * an "expired" badge\n */\n' | tee -a "$W/large" >> "$P/src/large.ts"; commit_all
large "1 MB of added lines, a title wrapped at the end" 15 commits origin/main HEAD
large "1 MB of text, a title wrapped at the end" 15 check "$W/large"
denied "the push of these lines" "git push -u origin work"
{ cat "$W/line"; printf '\nif (pane5.loose)\n  return lift(pane5)\n'; } > "$W/t"; large "1 MB of text, a quote over two lines at the end" 15 check "$W/t"
{ cat "$W/line"; printf '\nsee window5.ts,\nline 50\n'; } > "$W/t"; large "1 MB of text, a place over two lines at the end" 15 check "$W/t"
git -C "$P" reset -q --hard HEAD~2; rm "$W"/withheld/o__r/W[2-5].json

# A check that does not end in time says so itself: the hook that calls it would only be killed
mkdir -p "$W/slow"; printf '#!/usr/bin/env bash\ncase "$*" in *withheld.jq*) exec sleep 8 ;; esac\nexec %q "$@"\n' "$(command -v jq)" > "$W/slow/jq"; chmod +x "$W/slow/jq"
export AGENT_WITHHELD_SECONDS=1; WAS="$PATH"; PATH="$W/slow:$PATH"
printf 'clean\n' > "$W/t"; R bash "$S" check "$W/t"; expect "a check out of time refuses the text" 2 $?
ok "it says that time ran out, and what to do" 'grep -q "within 1 s" "$W/log" && grep -q "shorter" "$W/log"'
denied "a push whose check is out of time" "git push -u origin work"
ok "it says so, that the maintainer pushes, and asks for no other commit" 'grep -q "within 1 s" "$W/log" && grep -q "maintainer" "$W/log" && ! grep -q "Rewrite the commit" "$W/log"'
PATH="$WAS"; unset AGENT_WITHHELD_SECONDS

echo private > "$W/visibility"; allowed "a private repository" "gh pr create --title t --body '$TITLE'"
denied "but another repository is taken as public" "gh issue create -R o/public --title t --body '$TITLE'"; public
rm -r "$W/withheld"
allowed "with nothing withheld, a body on standard input is as before" "gh pr create --title t --body-file -"

echo "== $pass passed, $fail failed"
[ "$fail" -eq 0 ]
