#!/usr/bin/env bash
# Tests for bp.sh (the design-bp skill, issue #12): the mode, the answers, the explorations, the
# decision file, the review inputs, the push. Every fixture is built at runtime under mktemp -d:
# a small product with a local origin, a profile, gh-stub.sh as gh and a stub of codex. Nothing
# reaches GitHub or Codex. The explorations are validated by the real ajv-cli.
#
#   bash plugins/agent-delivery/skills/design-bp/bp.test.sh      # from the repository root
set -u
HERE="$(cd "$(dirname "$(realpath "$0")")" && pwd)"
S="$HERE/bp.sh"
W="$(mktemp -d)"; trap 'rm -rf "$W"' EXIT
export TMPDIR="$W/tmp"; mkdir -p "$TMPDIR" "$W/bin"
pass=0; fail=0
expect() { if [ "$2" = "$3" ]; then echo "PASS $1 (exit $3)"; pass=$((pass+1)); else echo "FAIL $1 (expected $2, got $3)"; fail=$((fail+1)); [ -f "$W/log" ] && tail -3 "$W/log" | sed 's/^/    /'; fi; }
ok() { if eval "$2"; then echo "PASS $1"; pass=$((pass+1)); else echo "FAIL $1"; fail=$((fail+1)); [ -f "$W/log" ] && tail -3 "$W/log" | sed 's/^/    /'; fi; }

# ---- the product: BP-001 exists, BP-004 is cited, BP-002 existed once -------------------------
P="$W/product"; git init -q -b main "$P"; git init -q --bare -b main "$W/origin.git"
G() { git -C "$P" -c user.name=t -c user.email=t@example.invalid "$@"; }
mkdir -p "$P/docs/bp/BP-001-found" "$P/docs/bp/BP-002-old" "$P/docs/domain"
printf 'You are a reviewer.\n' > "$P/AGENTS.md"; printf '.claude/logs/\n' > "$P/.gitignore"
printf '| ADR | Title | Status |\n| --- | --- | --- |\n| ADR-1 | One | accepted |\n' > "$P/docs/decisions.md"
doc() { printf -- '---\nid: %s\ntitle: T\nstatus: %s\nvalidated_by: maint\nvalidated_on: 2026-01-01\napplies: []\n---\n\n# T\n\n%s\n' "$1" "$2" "${3:-}"; }
doc BP-001 validated 'Inviting belongs to BP-004.' > "$P/docs/bp/BP-001-found/process.md"; doc BP-001-acceptance validated > "$P/docs/bp/BP-001-found/acceptance.md"
doc BP-002 validated > "$P/docs/bp/BP-002-old/process.md"
G add -A; G commit -qm one; G rm -rq docs/bp/BP-002-old; G commit -qm two
G remote add origin "$W/origin.git"; G push -q origin main
jq -n '{schema: "agent-profile/1", repository: "o/r", logins: {agent: "bot", maintainer: "maint"},
  decisions_index: "docs/decisions.md", issues: {convention: "docs/decisions.md", classification: "labels", labels: []},
  protected_paths: [{class: 7, patterns: ["docs/bp/**", "docs/domain/**"]}],
  verification: [{paths: ["src/**"], commands: ["true"]}],
  run_bounds: {attempts_per_issue: 3, main_moved_free_stops_per_issue: 2, minutes_per_run: 180, minutes_per_codex_review: 15},
  business_process: {directory: "docs/bp", domain: "docs/domain", situations: ["no network", "two people at once"], forbidden_terms: ["PostgreSQL"]}}' > "$W/profile.json"
export AGENT_PROFILE="$W/profile.json" RUN_LOG_DIR="$W/runlog" GH_STUB="$W/db.json"
unset CLAUDE_PROJECT_DIR
ln -s "$HERE/gh-stub.sh" "$W/bin/gh"
cat > "$W/bin/codex" <<STUB
#!/usr/bin/env bash
case "\$1" in --version) echo "codex-cli 0.0.0-stub"; exit;; login) echo "Logged in using ChatGPT"; exit;; esac
echo call >> "$W/codex-calls"; cat > "$W/stdin"
out=""; while [ \$# -gt 0 ]; do [ "\$1" = "-o" ] && out="\$2"; shift; done
printf 'model: stub-model\nreasoning effort: high\n' >&2
jq --argjson m "\$(grep -xE 'read-marker-[0-9]{10}' "$W/stdin" | jq -R . | jq -s .)" 'if .read_markers == ["@MARKERS"] then .read_markers = \$m else . end' "$W/codex.json" > "\$out"
printf 'tokens used\n12,345\n' >&2
STUB
chmod +x "$W/bin/codex"
B() { (cd "$P" && PATH="$W/bin:$PATH" bash "$S" "$@") > "$W/log" 2>&1; }
db() { jq "$@" "$GH_STUB" > "$W/db.new" && mv "$W/db.new" "$GH_STUB"; }
reset() { jq -n '{me: "bot", repository: "o/r", issues: {"7": {number: 7, title: "Invite", body: "An owner invites someone.", user: {login: "maint"}}}, comments: {"7": []}, pulls: [], reviews: {}, lines: {}}' > "$GH_STUB"; }
say() { # <login> <text> [<issue>]
  db --arg l "$1" --arg b "$2" --arg n "${3:-7}" '([.comments[][].id] | (max // 100) + 1) as $id | .comments[$n] += [{id: $id, html_url: "https://github.invalid/c\($id)", user: {login: $l}, body: $b}]'; }
mode() { B mode 7 "$W/m"; sed -n 's/^mode: //p' "$W/log"; }
answer() { jq -r --arg q "$1" '.answers[$q] | if . == null then "none" elif .reason then "refused" else "\(.option // "-")|\(.text // "-")" end' "$W/m/view.json"; }

# ---- fixtures: a decision file ----------------------------------------------------------------
q() { jq -n --arg t "$1" '{title: $t, situation: "someone is invited", question: ("which " + $t + "?"), no_source: "docs/bp and docs/domain say nothing",
  difference: "the person sees it", choice: "business", options: [{option: "one", consequence: "c1"}, {option: "two", consequence: "c2"}], recommended: "a", reason: "simple", cost: null, from: []}'; }
decisions() { # <number of questions> [<jq filter>]
  local i; for ((i = 1; i <= $1; i++)); do q "t$i"; done | jq -s '{kind: "new", bp: "BP-003", branch: "docs/bp-003-invite", summary: "Someone is invited.",
    paths: ["docs/bp/BP-003-invite/process.md", "docs/bp/BP-003-invite/acceptance.md"], impact: [{path: "docs/domain/access.md", what: "read"}], drafts: [],
    situations: [{title: "an invitation is sent", must: ["it arrives"], must_never: ["twice"], from: ["A-S1", "B-S1"]}],
    rules: [], questions: ., technical: [], set_aside: [{id: "A-Q1", why: "answered by docs/decisions.md"}, {id: "B-Q1", why: "same as A-Q1"}]}' | jq "${2:-.}"
}
exploration() { jq -n '{situations: [{title: "sent", who: "an owner", what: "sends", must: ["m"], must_never: ["n"]}],
  examined: [["no network", "two people at once", "someone without the right", "someone from another company", "a repeated action"][] | {situation: ., applies: true, where: ["sent"], why: "w"}],
  rules: [{rule: "r", source: "docs/decisions.md, One"}],
  questions: [{situation: "s", question: "q?", options: [{option: "o1", consequence: "c1"}, {option: "o2", consequence: "c2"}], recommended: 1, reason: "r", no_source: "looked"}],
  technical: ["t"], read_markers: ["@MARKERS"]}' | jq "${1:-.}"; }
brief() { printf '## Triage\nA new BP, BP-003: an owner, asks to invite, someone is invited.\n\n## Touched\n- docs/domain/access.md: profile.\n\n## Drafts and superseded\nNone found.\n\n## Commit\n%s\n' "$(git -C "$P" rev-parse HEAD)"; }
claude() { # <dir>, its answer on stdin
  local in out; B prepare "$1" || return $?
  in="$(sed -n 's/^input: //p' "$W/log")"; out="$(sed -n 's/^output: //p' "$W/log")"; cp "$in" "$W/claude-stdin"
  jq --argjson m "$(grep -xE 'read-marker-[0-9]{10}' "$in" | jq -R . | jq -s .)" 'if .read_markers == ["@MARKERS"] then .read_markers = $m else . end' > "$out"
  B accept "$1" --model m1 --tokens 1000 --seconds 60
}
calls() { if [ -f "$W/codex-calls" ]; then grep -c . "$W/codex-calls"; else echo 0; fi; }

# ---- 0. the profile's key, the numbers ----------------------------------------------------------
reset
jq 'del(.business_process)' "$W/profile.json" > "$W/old.json"
AGENT_PROFILE="$W/old.json" B mode 7 "$W/m"; expect "a profile without business_process stops" 3 $?
ok "and names the missing key" 'grep -qF "business_process" "$W/log"'
B numbers; expect "numbers" 0 $?
ok "numbers: the free one is neither held, cited nor held once" 'grep -qxF "held: BP-001" "$W/log" && grep -qxF "cited: BP-004" "$W/log" && grep -qxF "held once: BP-002" "$W/log" && grep -qxF "next free: BP-003" "$W/log"'
B mode 7 "$P/x"; expect "a directory inside the repository" 2 $?

# ---- 1. explore: the mode, the brief, two blind explorations ------------------------------------
ok "explore: nothing posted" '[ "$(mode)" = explore ]'
say stranger $'BP decisions: 1 questions\n<!-- design-bp: {} -->'
ok "explore: a decision file of an untrusted login is not one" '[ "$(mode)" = explore ]'
reset; D="$W/d"; brief > "$W/brief.md"; B mode 7 "$D"
B prepare "$D"; expect "no call before the brief" 12 $?
sed '/^A new BP/d' "$W/brief.md" > "$W/b"; B brief 7 "$D" "$W/b"; expect "a brief without its triage" 10 $?
sed 's/^[0-9a-f]\{40\}$/0000/' "$W/brief.md" > "$W/b"; B brief 7 "$D" "$W/b"; expect "a brief of another commit" 10 $?
B brief 7 "$D" "$W/brief.md"; expect "the brief" 0 $?
exploration 'del(.examined[0])' | claude "$D"; expect "an exploration that skips a situation of the profile" 5 $?
ok "names it" 'grep -qF "no network" "$W/log"'
exploration | claude "$D"; expect "asked once more" 0 $?
ok "told why" 'grep -qF "was refused" "$W/claude-stdin"'
B prepare "$D"; expect "an accepted exploration is not made again" 12 $?
decisions 1 > "$W/dec.json"; B decisions 7 "$D" "$W/dec.json"; expect "no decision file before both explorations" 12 $?
exploration 'del(.examined[] | select(.situation == "a repeated action"))' > "$W/codex.json"; B codex "$D"; expect "Codex: misuse is examined too" 5 $?
exploration '.questions[0].options |= .[:1]' > "$W/codex.json"; B codex "$D"; expect "Codex: a question with one option, refused twice" 5 $?
B codex "$D"; expect "Codex: at most one repeat" 12 $?
ok "two Codex calls, no more" '[ "$(calls)" = 2 ]'
# a second run, both accepted at once
D="$W/d2"; B mode 7 "$D"; B brief 7 "$D" "$W/brief.md"; exploration | claude "$D"; exploration > "$W/codex.json"; B codex "$D"; expect "Codex's exploration" 0 $?
part() { sed -n '/^===== FEATURE/,/^===== END OF SITUATIONS/p' "$1" | grep -vE '^read-marker-'; }
ok "the same brief in both" '[ -n "$(part "$W/stdin")" ] && [ "$(part "$W/stdin")" = "$(part "$W/claude-stdin")" ]'
ok "the feature in the maintainer's words" 'grep -qxF "An owner invites someone." "$W/stdin"'
ok "neither learns of another" '[ -s "$W/stdin" ] && [ -s "$W/claude-stdin" ] && ! cat "$W/stdin" "$W/claude-stdin" | sed "s/CLAUDE\.md//g" | grep -qiE "codex|claude|other (explorer|answer|model)|another (explorer|answer|model|exploration)|second (explorer|answer|model)|two explorations"'
ok "both hold the rules of derivation" 'grep -qF "the model constrains the technology" "$W/stdin" && grep -qF "the model constrains the technology" "$W/claude-stdin"'
ok "each situation and question numbered per explorer" '[ "$(jq -r ".situations[0].id + .questions[0].id" "$D/explore-claude.json")" = A-S1A-Q1 ] && [ "$(jq -r ".situations[0].id" "$D/explore-codex.json")" = B-S1 ]'
B calls "$D"; expect "calls" 0 $?
ok "calls: model, effort, tokens, seconds, the bound" 'grep -qF "| explore, Claude | m1 | high | 1000 | 60 |" "$W/log" && grep -qF "| explore, Codex | stub-model | high | 12345 |" "$W/log" && grep -qF "2 of at most 2" "$W/log"'

# ---- 2. the decision file ------------------------------------------------------------------------
refused() { # name, number of questions, filter, text named
  decisions "$2" "$3" > "$W/x.json"; B decisions 7 "$D" "$W/x.json"; expect "refused: $1" 5 $?; ok "  named" 'grep -qF -- "'"$4"'" "$W/log"'; }
refused "a ninth question" 9 . "at most 8"
refused "a question without options" 2 '.questions[1].options = []' "Q2"
refused "five options" 1 '.questions[0].options = [range(5) | {option: "o\(.)", consequence: "c"}]' "Q1"
refused "an option without its consequence" 1 '.questions[0].options[1].consequence = " "' "Q1"
refused "a question without a recommendation" 1 '.questions[0].recommended = null' "Q1"
refused "a recommendation that is no option" 1 '.questions[0].recommended = "c"' "Q1"
refused "a recommendation without its reason" 1 '.questions[0].reason = ""' "Q1"
refused "a question that a source may answer" 1 '.questions[0].no_source = ""' "Q1"
refused "a technical question" 1 '.questions[0].choice = "technical"' "Q1"
refused "a situation of an exploration dropped in silence" 1 '.situations[0].from = ["A-S1"]' "B-S1"
refused "a question of an exploration dropped in silence" 1 '.set_aside |= .[:1]' "B-Q1"
refused "set aside without why" 1 '.set_aside[0].why = ""' "A-Q1"
refused "an unknown origin" 1 '.situations[0].from += ["A-S9"]' "A-S9"
refused "a number held once" 1 '.bp = "BP-002" | .paths = ["docs/bp/BP-002-x/process.md", "docs/bp/BP-002-x/acceptance.md"]' "BP-002"
refused "a new BP that exists" 1 '.bp = "BP-001" | .paths = ["docs/bp/BP-001-x/process.md", "docs/bp/BP-001-x/acceptance.md"]' "BP-001"
refused "a path outside the documents" 1 '.paths += ["src/a.cs"]' "src/a.cs"
refused "without acceptance.md" 1 '.paths |= .[:1]' "acceptance.md"
refused "main as the branch" 1 '.branch = "main"' "branch"
decisions 2 > "$W/dec.json"; B decisions 7 "$D" "$W/dec.json"; expect "a complete decision file" 0 $?
F="$D/decisions-1.md"
ok "its first line" '[ "$(head -1 "$F")" = "BP decisions: 2 questions" ]'
ok "options, consequences, recommendation" 'grep -qF "**Q2**" "$F" && grep -qF "a. one" "$F" && grep -qF "c2" "$F" && grep -qE "Recommended: a" "$F"'
ok "the paths to approve, and how to answer" 'grep -qxF -e "- \`docs/bp/BP-003-invite/process.md\`" "$F" && grep -qF "Paths: yes" "$F"'
ok "nothing dropped in silence" 'grep -qF "answered by docs/decisions.md" "$F"'
B post 7 "$D" decisions; expect "posted" 0 $?
B post 7 "$D" decisions; expect "not posted twice" 12 $?
cp "$GH_STUB" "$W/posted.json"

# ---- 3. the answers ------------------------------------------------------------------------------
ok "waiting: no answer" '[ "$(mode)" = waiting ] && grep -qE "^unanswered: Q1" "$W/log" && grep -qE "^unanswered: Q2" "$W/log"'
say stranger "Q1 a, Q2 b"; say bot "Q1 a, Q2 b"
ok "waiting: answers of other logins ignored" '[ "$(mode)" = waiting ] && [ "$(answer Q1)" = none ]'
say maint "Q1 a"
ok "waiting: a partial answer" '[ "$(mode)" = waiting ] && ! grep -qE "^unanswered: Q1" "$W/log" && grep -qE "^unanswered: Q2" "$W/log"'
say maint "Q2 c"
ok "waiting: an option that does not exist is not an answer" '[ "$(mode)" = waiting ] && [ "$(answer Q2)" = refused ]'
say maint "Q2 b"
ok "write: every question answered" '[ "$(mode)" = write ] && grep -qF "approval: missing" "$W/log"'
is() { # name, the comment, Q1's, Q2's
  cp "$W/posted.json" "$GH_STUB"; say maint "$2"; mode > /dev/null; ok "answers: $1" '[ "$(answer Q1)" = "'"$3"'" ] && [ "$(answer Q2)" = "'"$4"'" ]'; }
is "one line" "Q1 a, Q2 b" "a|-" "b|-"
is "without commas, capitals" "q1 A Q2 B" "a|-" "b|-"
is "own words" "Q1 b, Q2: only the owner, never a member" "b|-" "-|only the owner, never a member"
is "lines, bullets, bold" $'- **Q1**: a\n- **Q2**: b' "a|-" "b|-"
is "an option with a precision" "Q1 a, but for one day, Q2 b (test answer)" "a|but for one day" "b|test answer"
is "a text that starts with a letter alone" "Q1: a person who signed in. Q2 b" "-|a person who signed in" "b|-"
is "a text that names another question" "Q1: the same as Q2 but shorter" "-|the same as Q2 but shorter" none
is "a question back" "Q1: what do you mean?, Q2 a" refused "a|-"
is "words without a colon" "Q1 is unclear, Q2 a" refused "a|-"
is "nothing after the colon" $'Q1:\nQ2: ...' refused refused
is "a quoted answer is not one" $'> Q1 a, Q2 b\nI will look tomorrow.' none none
is "an unknown question" "Q1 a, Q2 a, Q9 b" "a|-" "a|-"
cp "$W/posted.json" "$GH_STUB"; say maint "Q1 a, Q2 b"; say maint "Q1 b"; mode > /dev/null
ok "answers: the last one counts" '[ "$(answer Q1)" = "b|-" ] && [ "$(answer Q2)" = "b|-" ]'
# A range names questions, and answers none of them.
ranged() { # name, the comment: Q1 to Q4 refused, each told to be answered one by one
  cp "$W/four.json" "$GH_STUB"; say maint "$2"; mode > /dev/null
  ok "a range is not an answer: $1" '[ "$(for i in 1 2 3 4; do answer Q$i; done | paste -sd,)" = refused,refused,refused,refused ] && [ "$(grep -cE "^unanswered: Q[1-4], .*one by one" "$W/log")" = 4 ]'; }
decisions 5 > "$W/dec5.json"; rm -rf "$W/d5"; cp -r "$W/d2" "$W/d5"; rm -f "$W/d5"/decisions-*; reset
B decisions 7 "$W/d5" "$W/dec5.json"; B post 7 "$W/d5" decisions; cp "$GH_STUB" "$W/four.json"
ranged "Q1-Q4 a" "Q1-Q4 a"
ranged "an en dash" "Q1–Q4 a"
ranged "à" "Q1 à Q4 : a"
ranged "à, in two characters" $'Q1 a\u0300 Q4 : a'
ranged "to" "q1 to q4: a"
ranged "dots" "Q1 .. Q4 a"
ranged "spaces, bold, a bullet" "- **Q1** - **Q4** a"
ranged "a colon between the two" "Q1:Q4 a"
ranged "the second Q left out" "Q1-4 a"
ranged "the second Q left out, spaces" "Q1 - 4: a"
ranged "after a word" "OK for Q1-Q4 a"
ranged "after a stop" "Fine. Q1–Q4 b"
ranged "backwards" "Q4-Q1 a"
ranged "over an earlier answer" $'Q1 a\nQ1-Q4 a'
ranged "own words after it" "Q1-Q4: as recommended"
five() { cp "$W/four.json" "$GH_STUB"; say maint "$2"; mode > /dev/null; ok "$1" '[ "$(for i in 1 2 3 4 5; do answer Q$i; done | paste -sd,)" = "'"$3"'" ]'; }
five "a range, then an answer" "Q1-Q4 a, Q5 b" "refused,refused,refused,refused,b|-"
five "an answer, then a range, a space between" "Q5 b Q1-Q4 a" "refused,refused,refused,refused,b|-"
five "an answer and a range" "Q5 b and Q1-4 a" "refused,refused,refused,refused,b|-"
five "one by one after a range" $'Q1-Q4 a\nQ1 a, Q2 b, Q3 a, Q4 b' "a|-,b|-,a|-,b|-,none"
five "own words that hold a range stay whole" "Q5: the same as Q1 to Q4 but shorter" "none,none,none,none,-|the same as Q1 to Q4 but shorter"
five "own words after a dash are not a range" "Q1 - 7 days, Q2 b" "-|7 days,b|-,none,none,none"
approved() { jq -r '.approval | if . == null then "none" else (.yes | tostring) end' "$W/m/view.json"; }
five "one line, then the paths" "Q1 a Q2 b Q3 a Q4 a Paths: yes" "a|-,b|-,a|-,a|-,none"
ok "and the paths are approved" '[ "$(approved)" = true ]'
five "the same, with a reservation" "Q1 a Q2 b Q3 a Q4 a Paths: yes, except one" "a|-,b|-,a|-,a|-,none"
ok "and the paths are not approved" '[ "$(approved)" = false ]'
five "a range, then the paths" "Q1-Q4 a Paths: yes" "refused,refused,refused,refused,none"
ok "and the paths are approved, by themselves" '[ "$(approved)" = true ]'

reset; say maint "Q1 a, Q2 b"; db --slurpfile p "$W/posted.json" '.comments["7"] += $p[0].comments["7"]'
ok "answers: one given before the question is not one" '[ "$(mode)" = waiting ]'

# ---- 4. a second series, never a third -----------------------------------------------------------
cp "$W/posted.json" "$GH_STUB"
second='del(.situations, .set_aside, .technical, .rules, .impact, .drafts, .paths, .bp, .kind, .branch) | .questions[].opened_by = "Q1"'
decisions 1 "$second" > "$W/s2.json"; B decisions 7 "$W/m" "$W/s2.json"; expect "no second series while the first waits" 12 $?
say maint $'Q1 a, Q2 b\nPaths: yes'; mode > /dev/null
decisions 1 "$second | .questions[0].opened_by = null" > "$W/x.json"; B decisions 7 "$W/m" "$W/x.json"; expect "a second series says which answer opens it" 5 $?
decisions 9 "$second" > "$W/x.json"; B decisions 7 "$W/m" "$W/x.json"; expect "nor does it hold nine" 5 $?
B decisions 7 "$W/m" "$W/s2.json"; expect "a second series" 0 $?
B post 7 "$W/m" decisions; expect "posted" 0 $?
ok "its questions go on from the first" '[ "$(mode)" = waiting ] && grep -qE "^unanswered: Q3" "$W/log"'
ok "the approval still holds" 'grep -qE "^approval: https" "$W/log"'
say maint "Q3 a"
ok "write again" '[ "$(mode)" = write ]'
decisions 1 "$second" > "$W/x.json"; B decisions 7 "$W/m" "$W/x.json"; expect "a third series is refused" 12 $?
ok "and the way out named" 'grep -qF "bp.sh open" "$W/log"'

# ---- 4b. a question left once both series are used ------------------------------------------------
echo "Does an older invitation give back an access that was ended?" > "$W/open.md"
words() { jq -r '[.words[]?.text] | join("|") | gsub("\n"; "/")' "$W/m/view.json"; }
cp "$GH_STUB" "$W/both.json"
ok "no question left: none printed" '[ "$(mode)" = write ] && ! grep -q "^open: " "$W/log"'
echo "It gives it back." > "$W/x.md"; B open 7 "$W/m" "$W/x.md"; expect "what is left is a question" 5 $?
B open 7 "$W/m" "$W/open.md"; expect "the question left, rendered" 0 $?
ok "it says how one comment settles it, or cuts the scope" 'grep -qF "older invitation" "$W/m/open.md" && grep -qi "own words" "$W/m/open.md" && grep -qi "scope" "$W/m/open.md"'
B post 7 "$W/m" open; expect "posted" 0 $?
opened='grep -qE "^open: Does an older invitation .*https" "$W/log"'
ok "write, and the question is open" '[ "$(mode)" = write ] && '"$opened"
B open 7 "$W/m" "$W/open.md"; expect "not asked twice" 12 $?
cp "$GH_STUB" "$W/opened.json"
still() { cp "$W/opened.json" "$GH_STUB"; say "$2" "$3"; ok "still open: $1" '[ "$(mode)" = write ] && '"$opened"; }
still "another login" stranger "It never does."
still "the agent" bot "It never does."
still "quoted lines alone" maint "> It never does."
still "the approval alone" maint "Paths: yes"
still "a question back" maint "What is an older invitation?"
G switch -qc docs/bp-003-invite; mkdir -p "$P/docs/bp/BP-003-invite"; doc BP-003 validated > "$P/docs/bp/BP-003-invite/process.md"; doc BP-003-acceptance validated > "$P/docs/bp/BP-003-invite/acceptance.md"
checked() { printf 'BP trace: BP-003\n\nthe trace\n' > "$1/trace.md"; echo "check: clean" > "$1/check.log"
  (cd "$P" && sha256sum docs/bp/BP-003-invite/process.md docs/bp/BP-003-invite/acceptance.md) | jq -Rn '[inputs | capture("^(?<value>[0-9a-f]+)  (?<key>.*)$")] | {files: from_entries}' > "$1/checked.json"; }
checked "$W/m"; B review 7 "$W/m" 1; expect "no review while it is open" 12 $?
ok "it says which, and builds no input" 'grep -qF "older invitation" "$W/log" && [ ! -e "$W/m/documents-c1-claude.in" ]'
cp "$W/opened.json" "$GH_STUB"; say maint $'> Does an older invitation give it back?\nAn ended access never comes back\nthrough an older invitation.'
ok "settled by one comment" '[ "$(mode)" = write ] && ! grep -q "^open: " "$W/log" && grep -qE "^settled: .*https" "$W/log"'
ok "the question and the comment are in what the writer and the reviewers read" 'grep -qF "older invitation give back" "$W/m/decisions.md" && grep -qF "An ended access never comes back" "$W/m/decisions.md"'
ok "his words are kept, without the quoted line" 'words | grep -qF "An ended access never comes back/through an older" && ! words | grep -qF "Does an older"'
B review 7 "$W/m" 1; expect "then the review" 0 $?
git -C "$P" reset -q; rm -rf "$P/docs/bp/BP-003-invite"; G switch -q main; G branch -qD docs/bp-003-invite
echo "Who tells the person?" > "$W/x.md"; B open 7 "$W/m" "$W/x.md"; B post 7 "$W/m" open; expect "a later question can be left too" 0 $?
ok "an earlier comment does not settle it" '[ "$(mode)" = write ] && grep -qE "^open: Who tells" "$W/log"'
cp "$W/posted.json" "$GH_STUB"; say maint "Q1 a, Q2 b"; B open 7 "$W/m" "$W/open.md"; expect "no question left while a series remains" 12 $?
reset; say maint "Before the file."; db --slurpfile p "$W/posted.json" '.comments["7"] += ($p[0].comments["7"] | map(.id += 100))'; say stranger "A stranger."; say bot "The agent."; say maint "After it."; mode > /dev/null
ok "words count from the maintainer alone, after the first decision file" '[ "$(words)" = "After it." ]'

# ---- 4c. whose issue is a source ------------------------------------------------------------------
trusted() { reset; db --arg l "$1" '.issues["7"].user.login = $l'; mode > /dev/null; jq -r .issue.trusted "$W/m/view.json"; }
ok "the maintainer's issue is a source" '[ "$(trusted maint)" = true ]'
ok "the agent's issue is not" '[ "$(trusted bot)" = false ]'
ok "nor a stranger's" '[ "$(trusted stranger)" = false ]'

# ---- 5. the split --------------------------------------------------------------------------------
reset; jq -n '{processes: [{title: "Invite", actor: "owner", trigger: "asks", outcome: "invited"}, {title: "Join", actor: "invited", trigger: "opens", outcome: "member"}], first: 1, reason: "nothing to join before"}' > "$W/split.json"
rm -rf "$W/m"; B mode 7 "$W/m"; B split 7 "$W/m" "$W/split.json"; expect "a split" 0 $?
B post 7 "$W/m" split; expect "posted" 0 $?
ok "waiting for Q0" '[ "$(mode)" = waiting ] && grep -qE "^unanswered: Q0" "$W/log"'
B brief 7 "$W/m" "$W/brief.md"; expect "nothing else is explored before he answers" 12 $?
say maint "Q0 a"
ok "explore again, the split answered" '[ "$(mode)" = explore ] && grep -qF "split: a" "$W/log"'
jq '.processes |= .[:1]' "$W/split.json" > "$W/x.json"; reset; B split 7 "$W/m" "$W/x.json"; expect "one process is no split" 5 $?

# ---- 6. the reviews, bounded ---------------------------------------------------------------------
cp "$W/posted.json" "$GH_STUB"; say maint "Q1 a, Q2 b"; R="$W/r"; B mode 7 "$R"
G switch -qc docs/bp-003-invite; mkdir -p "$P/docs/bp/BP-003-invite"
doc BP-003 validated 'New process.' > "$P/docs/bp/BP-003-invite/process.md"; doc BP-003-acceptance validated > "$P/docs/bp/BP-003-invite/acceptance.md"
B review 7 "$R" 1; expect "no review of unchecked documents" 12 $?
checked "$R"; B review 7 "$R" 1; expect "the first cycle's inputs" 0 $?
I="$R/documents-c1-codex.in"
ok "an input holds the rules, the decisions, the answers, the trace, the check and the documents" \
  '(for t in "the model constrains the technology" "BP decisions: 2 questions" "Q2 b" "the trace" "check: clean" "+New process."; do grep -qF -- "$t" "$I" || exit 1; done)'
ok "marked, with its identifiers file, empty" '[ -s "$I.markers" ] && [ -f "$R/documents-c1-codex.ids" ] && [ ! -s "$R/documents-c1-codex.ids" ] && [ -s "$R/documents-c1-claude.in.markers" ]'
B review 7 "$R" 1; expect "a cycle's inputs are built once" 12 $?
finding='{verdict: "block", blocking_findings: [{title: "no refusal", detail: "d", location: null, basis: {kind: "requirement", reference: "x"}, priority: "P1", trigger: "t", consequence: "c", regression: false, recommendation: "add one", escalation: null}], verification_obligations: [], resolutions: [], non_blocking_findings: [], read_markers: [], summary: "s"}'
jq -n "$finding" > "$R/documents-c1-claude.json"; echo none > "$W/changes.md"
B review 7 "$R" 2 "$R/documents-c1-claude.json" invalid "$W/changes.md"; expect "a finding without what was changed for it" 5 $?
printf '### C1\nAdded a refusal.\n' > "$W/changes.md"
B review 7 "$R" 2 "$R/documents-c1-claude.json" invalid "$W/changes.md"; expect "the second cycle" 0 $?
ok "each reviewer gets its own findings alone" 'grep -qF "Added a refusal." "$R/documents-c2-claude.in" && ! grep -qF "Added a refusal." "$R/documents-c2-codex.in" && grep -q "^C1" "$R/documents-c2-claude.ids"'
B review 7 "$R" 3 invalid invalid "$W/changes.md"; expect "no third cycle" 12 $?

# ---- 7. the push ----------------------------------------------------------------------------------
G add -A; G commit -qm docs
pushed() { git -C "$W/origin.git" rev-parse -q --verify refs/heads/docs/bp-003-invite > /dev/null; }
B push 7 "$R"; expect "a push without the approval of the paths" 12 $?
ok "names what is not approved, nothing pushed" 'grep -qF "docs/bp/BP-003-invite/process.md" "$W/log" && ! pushed'
say stranger "Paths: yes"; B push 7 "$R"; expect "an approval of another login" 12 $?
say maint "Paths: yes, except acceptance.md"; B push 7 "$R"; expect "an approval with a reservation is not one" 12 $?
say maint "Paths: no"; B push 7 "$R"; expect "a refusal" 12 $?
cp "$GH_STUB" "$W/unapproved.json"; say maint "Paths: yes"
echo x > "$P/AGENTS.md"; G add -A; G commit -qm other; B push 7 "$R"; expect "a path the decision file does not name" 12 $?
ok "named" 'grep -qF "AGENTS.md" "$W/log" && ! pushed'
G reset -q --hard HEAD~1; echo more >> "$P/docs/bp/BP-003-invite/process.md"; B push 7 "$R"; expect "documents changed, not committed" 12 $?
G commit -qam more; B push 7 "$R"; expect "documents changed since they were checked" 12 $?
G reset -q --hard HEAD~1
G switch -q main; echo z > "$P/z"; G add z; G commit -qm z; G push -q origin main; G switch -q docs/bp-003-invite
B push 7 "$R"; expect "the run guard still applies: origin/main moved" 12 $?
ok "in the guard's words" 'grep -qF "does not contain origin/main" "$W/log" && ! pushed'
G rebase -q main; B push 7 "$R"; expect "approved, checked, up to date" 0 $?
ok "pushed" pushed
ok "prints the pull request's first line, with the approval" 'grep -qE "^Changes protected paths .*docs/bp/BP-003-invite/acceptance.md.*Opened by #7, approved in the maintainer.s comment https" "$W/log"'

# ---- 8. trace, waiting on the pull request, revise, done ------------------------------------------
printf 'BP trace: BP-003\n\nt\n\n<!-- design-bp: %s -->\n' "$(jq -c . "$R/checked.json")" > "$R/trace.md"; B post 7 "$R" trace; expect "the trace posted" 0 $?
ok "write: resumes at the pull request" '[ "$(mode)" = write ] && grep -qE "^branch: .*on origin" "$W/log" && grep -qE "^trace: .*the branch.s documents" "$W/log"'
pr() { db --arg s "$1" --argjson m "$2" --arg r "${3:-o/r}" '.pulls = [{number: 50, html_url: "https://github.invalid/pull/50", state: $s, merged_at: $m, user: {login: "bot"}, head: {ref: "docs/bp-003-invite", repo: {full_name: $r}}}]'; }
pr open null someone/fork; ok "a fork's pull request is not this one" '[ "$(mode)" = write ]'
pr open null; ok "waiting: the pull request is open, nothing asked" '[ "$(mode)" = waiting ] && grep -qF "pull/50" "$W/log"'
say stranger "Change this" 50; ok "a stranger's request is not one" '[ "$(mode)" = waiting ]'
say maint "The invitation lasts 7 days, not 14." 50; ok "revise: he asked for a change" '[ "$(mode)" = revise ] && grep -qF "7 days" "$W/log"'
db '.reviews["50"] = [{id: 900, html_url: "u", state: "CHANGES_REQUESTED", body: "Shorter.", user: {login: "maint"}}] | .lines["50"] = [{id: 901, html_url: "u", path: "p", line: 3, body: "Not this word.", user: {login: "maint"}}]'
ok "revise: reviews and line comments too" '[ "$(mode)" = revise ] && grep -qF "Shorter." "$W/log" && grep -qF "Not this word." "$W/log"'
V="$W/v"; B mode 7 "$V"; checked "$V"; echo y >> "$P/docs/bp/BP-003-invite/process.md"; checked "$V"
B review 7 "$V" 1; expect "revise: one cycle" 0 $?
ok "its input holds what he asked" 'grep -qF "7 days, not 14" "$V/documents-c1-claude.in"'
B review 7 "$V" 2 invalid invalid "$W/changes.md"; expect "revise: no second cycle" 12 $?
echo "Done: 7 days." > "$W/reply.md"; B revised 7 "$V" "$W/reply.md"; expect "the reply" 0 $?
ok "waiting: what he asked is taken" '[ "$(mode)" = waiting ]'
say maint "And 30 days for owners." 50; ok "revise: a later request" '[ "$(mode)" = revise ] && ! grep -qF "Shorter." "$W/log"'
pr closed null; ok "a pull request closed without merge: write, and it says so" '[ "$(mode)" = write ] && grep -qF "closed without merge" "$W/log"'
G checkout -q -- .; G switch -q main; G merge -q --ff-only docs/bp-003-invite; G push -q origin main; pr closed '"2026-01-02"'
ok "done: both documents validated on the default branch" '[ "$(mode)" = done ] && grep -qE "^next: .*contract" "$W/log"'
sed -i 's/^status: validated/status: draft/' "$P/docs/bp/BP-003-invite/acceptance.md"; G commit -qam draft; G push -q origin main
ok "not done: one of them is a draft there" '[ "$(mode)" != done ]'

# ---- 9. a secret never leaves --------------------------------------------------------------------
reset; D="$W/d3"; cp -r "$W/d2" "$D"; rm -f "$D"/decisions-*; jq 'del(.posted)' "$W/d2/state.json" > "$D/state.json"
jq --arg s "gh""p_$(printf 'a%.0s' $(seq 36))" '.summary = $s | .bp = "BP-009" | .paths = ["docs/bp/BP-009-x/process.md", "docs/bp/BP-009-x/acceptance.md"]' "$W/dec.json" > "$W/x.json"; B decisions 7 "$D" "$W/x.json"; B post 7 "$D" decisions; expect "a secret shape is not posted" 3 $?
ok "nothing on the issue" '[ "$(jq ".comments[\"7\"] | length" "$GH_STUB")" = 0 ]'

echo "== $pass passed, $fail failed"
[ "$fail" -eq 0 ]
