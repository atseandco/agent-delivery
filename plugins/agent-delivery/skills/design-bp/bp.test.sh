#!/usr/bin/env bash
# Tests for bp.sh (the design-bp skill, issue #12): the mode, the answers, the explorations, the
# decision file, the review inputs, the push; split.test.sh tests the split. The fixtures are those of
# fixtures.sh, built at runtime under mktemp -d. Nothing reaches GitHub or Codex. The explorations are validated by the real ajv-cli.
#
#   bash plugins/agent-delivery/skills/design-bp/bp.test.sh      # from the repository root
set -u
HERE="$(cd "$(dirname "$(realpath "$0")")" && pwd)"
S="$HERE/bp.sh"
. "$HERE/fixtures.sh"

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
B brief 7 "$D" "$W/brief.md"; expect "no exploration before the split" 12 $?
one_process "$D"; expect "one process, for both" 0 $?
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
exploration 'del(.examined[] | select(.situation == "acting after a right was withdrawn"))' > "$W/codex.json"; B codex "$D"; expect "Codex: misuse is examined too" 5 $?
ok "names it" 'grep -qF "not examined: acting after a right was withdrawn" "$W/log"'
exploration '.questions[0].options |= .[:1]' > "$W/codex.json"; B codex "$D"; expect "Codex: a question with one option, refused twice" 5 $?
B codex "$D"; expect "Codex: at most one repeat" 12 $?
ok "two Codex calls after the split's one, no more" '[ "$(calls)" = 3 ]'
# a second run, both accepted at once
D="$W/d2"; one_process "$D"; B brief 7 "$D" "$W/brief.md"; exploration | claude "$D"; exploration > "$W/codex.json"; B codex "$D"; expect "Codex's exploration" 0 $?
part() { sed -n '/^===== FEATURE/,/^===== END OF SITUATIONS/p' "$1" | grep -vE '^read-marker-'; }
ok "the same brief in both" '[ -n "$(part "$W/stdin")" ] && [ "$(part "$W/stdin")" = "$(part "$W/claude-stdin")" ]'
misuses() { sed -n '/^===== SITUATIONS/,/^===== END/p' "$1" | grep -c '^- acting '; }
ok "both examine the five misuses, and no other" '[ "$(misuses "$W/stdin")" = 5 ] && [ "$(misuses "$W/claude-stdin")" = 5 ] && ! grep -qE "^- (someone |a repeated)" "$W/stdin"'
ok "both are told when a misuse matters, what its situation says, and when it is out" '(for f in "$W/stdin" "$W/claude-stdin"; do tr "\n" " " < "$f" | tr -s " " | grep -F "an identity, a right, personal data, money, files or another company" | grep -F "what is refused" | grep -F "what stays unchanged" | grep -qF "no behaviour that another situation" || exit 1; done)'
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
refused "recommendations not applied together to the situations" 1 'del(.applied_together)' "applied_together"
refused "applied to some of them only" 1 '.situations += [.situations[0] | .title = "s2"]' "situation 2"
refused "a question without its subject" 1 '.questions[0].subject = ""' "Q1"
refused "a subject taken up again later" 3 '.questions[1].subject = "Duration"' "Q3"
p1='{title: "left out", choice: "no list to export", reason: "nobody asks for it", otherwise: "a list to export", harmless: "nobody relies on it", from: []}'
refused "a proposed choice without its reason" 1 ".proposed = [$p1 | .reason = \" \"]" "P1"
refused "a proposed choice without what would change" 1 ".proposed = [$p1 | .otherwise = null]" "P1"
refused "a proposed choice that does not say why it can harm nobody" 1 ".proposed = [$p1 | .harmless = \"\"]" "P1"
refused "a deduced rule without what it follows from" 1 '.deduced = [{rule: "r", from: ""}]' "deduced 1"
refused "a deduced rule from a question that is not there" 1 '.deduced = [{rule: "r", from: "Q7"}]' "Q7"
decisions 2 > "$W/dec.json"; B decisions 7 "$D" "$W/dec.json"; expect "a complete decision file" 0 $?
F="$D/decisions-1.md"
ok "its first line" '[ "$(head -1 "$F")" = "BP decisions: 2 questions asked, 0 choices proposed, 0 deduced, 0 rules already given by a source" ]'
ok "then how the feature was split, in one line" 'sed -n 3p "$F" | grep -qF "one Business Process"'
ok "each question under its subject" 'grep -qxF "### Inviting" "$F"'
ok "it says that the recommendations were applied together" 'grep -qE "Q1, Q2.*applied together.*S1" "$F"'
ok "options, consequences, recommendation" 'grep -qF "**Q2**" "$F" && grep -qF "a. one" "$F" && grep -qF "c2" "$F" && grep -qE "Recommended: a" "$F"'
ok "what the feature stands on, with its paths" 'sed -n "/^## What it stands on/,/^## Drafts/p" "$F" | grep -F "who may invite" | grep -qF "docs/domain/access.md"'
ok "the paths to approve, and how to answer" 'grep -qxF -e "- \`docs/bp/BP-003-invite/process.md\`" "$F" && grep -qF "Paths: yes" "$F"'
ok "nothing dropped in silence" 'grep -qF "answered by docs/decisions.md" "$F"'
hold() { mkdir -p "$AGENT_WITHHELD_DIR/o__r"; jq -n --arg t "$1" '{id: "W1", session: "", titles: [$t], quotes: [], places: [], words: []}' > "$AGENT_WITHHELD_DIR/o__r/W1.json"; }
hold "Someone is invited."; cp "$GH_STUB" "$W/before.json"; B post 7 "$D" decisions; expect "a withheld point is not posted" 15 $?
ok "nothing is" 'cmp -s "$GH_STUB" "$W/before.json"'; rm -r "$AGENT_WITHHELD_DIR"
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

# ---- 5. the proposed choices ------------------------------------------------------------------------
reset; rm -rf "$W/dp"; cp -r "$W/d2" "$W/dp"; rm -f "$W/dp"/decisions-*
decisions 2 ".proposed = [$p1, ($p1 | .title = \"order\")] | .rules = [{rule: \"r\", source: \"s\"}] | .deduced = [{rule: \"d\", from: \"Q1\"}]" > "$W/x.json"; B decisions 7 "$W/dp" "$W/x.json"; expect "a file with proposed choices" 0 $?
F="$W/dp/decisions-1.md"
ok "the counts, in one line" '[ "$(head -1 "$F")" = "BP decisions: 2 questions asked, 2 choices proposed, 1 deduced, 1 rule already given by a source" ]'
ok "each with its choice, its reason and what would change" 'grep -qE "\*\*P2\*\* order" "$F" && grep -qF "no list to export" "$F" && grep -qF "nobody asks for it" "$F" && grep -qF "a list to export" "$F"'
ok "the one exception to nothing is assumed, said there" 'grep -qE "nothing is assumed.*exception.*P1" "$F"'
B post 7 "$W/dp" decisions; cp "$GH_STUB" "$W/withp.json"
change_() { jq -r --arg p "$1" '.proposed[] | select(.id == $p) | .change | if . == null then "stands" elif .reason then "unread" else .text end' "$W/m/view.json"; }
say maint "Q1 a, Q2 b"; ok "an unanswered P does not leave the mode at waiting" '[ "$(mode)" = write ] && [ "$(change_ P1)" = stands ]'
cp "$W/withp.json" "$GH_STUB"; say maint "P1: export it, please"; ok "an unanswered Q does" '[ "$(mode)" = waiting ] && [ "$(change_ P1)" = "export it, please" ]'
with() { cp "$W/withp.json" "$GH_STUB"; say "$2" "$3"; mode > /dev/null; ok "P: $1" '[ "$(answer Q1)/$(answer Q2)/$(change_ P1)/$(change_ P2)" = "'"$4"'" ]'; }
with "of another login: ignored" stranger "P2: by name" "none/none/stands/stands"
with "of the agent: ignored" bot "P2: by name" "none/none/stands/stands"
with "after an answer, on one line" maint "Q1 a, Q2 b, P2: by name" "a|-/b|-/stands/by name"
with "right after a letter" maint "Q1 a Q2 b P2: by name" "a|-/b|-/stands/by name"
with "after own words" maint "Q1: only owners. P2: by name" "-|only owners/none/stands/by name"
with "on lines" maint $'- **P1**: yes, export\n- Q2 a' "none/a|-/yes, export/stands"
with "named inside an answer" maint "Q1: as in P2 but shorter" "-|as in P2 but shorter/none/stands/stands"
with "without a colon" maint "P2 is wrong" "none/none/stands/unread"
ok "and mode says so" 'grep -qE "^unanswered: P2.*own words" "$W/log"'
# What he says of a choice, once Q1 and Q2 are answered: it stands, his words replace it, or it waits
p2() { # <what> <stands|unread|his words> <comment>...
  local what="$1" want="$2" m=write c; shift 2; cp "$W/withp.json" "$GH_STUB"; say maint "Q1 a, Q2 a"
  for c in "$@"; do say maint "$c"; done; [ "$want" != unread ] || m=waiting
  ok "P2, $what: $want" '[ "$(mode)" = '"$m"' ] && [ "$(change_ P2)" = "'"$want"'" ] && [ "$(change_ P1)" = stands ]'; }
for c in "P2 ok" "P2: ok" "P2 : OK." "P2 oui" "P2: oui" "P2 yes" "p2: Yes!" "P2 d'accord" "P2 : d’accord" "**P2** ok" "- P2: ok" "1. P2 ok" "P2 - ok" "P2 : oui, d'accord" "P2 ok, merci" $'P2: ok\n\nMerci !'; do p2 "an agreement, $c" stands "$c"; done
for c in "P2 non" "P2: non" "P2 : Non." "P2 no" "P2: no" "P2: pas d'accord" "P2" "P2:" "P2 : ..." "P2 ?" "P2: pourquoi ?" "P2 pourquoi ?" "P2 je refuse" "P2 = by name" "P2: non, pas d'accord" "P2 : non merci"; do p2 "no choice of his, $c" unread "$c"; done
p2 "his words, that begin as an agreement" "ok, mais par nom" "P2 : ok, mais par nom"
p2 "his words, that begin as a refusal" "non, par nom" "P2: non, par nom"
p2 "an agreement, then something else" unread $'P2: ok\nsauf pour les archives'
p2 "a refusal, then an agreement" stands "P2 non" "P2 ok"
p2 "a refusal, then his words" "by name" "P2 non" "P2: by name"
p2 "his words, then a refusal" unread "P2: by name" "P2 non"
p2 "his words, then an agreement: the choice proposed" stands "P2: by name" "P2: ok"
p2 "a refusal that does not begin a line" unread "Je refuse P2."
p2 "a refusal after an answer" unread "Q1 a, P2 non"
p2 "a refusal after an answer, without a stop" unread "Q1 a P2 non"
p2 "a refusal after an answer, in a sentence" unread "Q1 a, mais je refuse P2"
p2 "a refusal after his own words" unread "Q1: only owners. P2 non"
p2 "a refusal after another agreement" unread "P1 ok P2 non"
p2 "two agreements on one line" stands "P1 ok, P2 ok"
p2 "a quoted line only" stands "> P2 non"
cp "$W/withp.json" "$GH_STUB"; say maint "Q1 a, Q2 a"; say maint "P1 et P2 non"; ok "two choices refused together: neither stands" '[ "$(mode)" = waiting ] && [ "$(change_ P1)/$(change_ P2)" = unread/unread ]'
cp "$W/withp.json" "$GH_STUB"; say maint "Q1 a, Q2 a"; say maint "P1-P2: ok"; ok "a range: each is answered on its own" '[ "$(mode)" = waiting ] && [ "$(change_ P1)/$(change_ P2)" = unread/unread ]'
cp "$W/withp.json" "$GH_STUB"; say maint $'Q1 a, Q2 a\nP2 non'; URL="$(jq -r '.comments["7"][-1].html_url' "$GH_STUB")"
ok "a refusal: mode gives the reason and his comment" '[ "$(mode)" = waiting ] && grep -F "unanswered: P2, order: " "$W/log" | grep -F "refuses" | grep -qF "($URL)"'
ok "the other choice still stands" 'grep -qE "^proposed: P1.*as proposed" "$W/log" && ! grep -qE "^proposed: P2" "$W/log"'
decisions 1 '.questions[0].opened_by = "Q1"' > "$W/x.json"; B decisions 7 "$W/dp" "$W/x.json"; expect "no second series meanwhile" 12 $?
cp "$W/withp.json" "$GH_STUB"; say maint "Q1 a, Q2 a, P2 non"; B push 7 "$W/dp"; expect "a refusal that comes during the writing: nothing is pushed as finished" 12 $?
ok "  named" 'grep -qF "not pushed: P2 waits" "$W/log"'
ok "how to answer says it" 'grep -F "P1 ok" "$F" | grep -qF "waits"'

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

# ---- 10. a reviewer's refused output is asked for once more (issue #23) ---------------------------
RV="$HERE/../fix-issue/review.sh"
Rv() { (cd "$P" && PATH="$W/bin:$PATH" bash "$RV" "$@") > "$W/log" 2>&1; }
approve='{verdict: "approve", blocking_findings: [], verification_obligations: [], resolutions: [], non_blocking_findings: [], read_markers: ["@MARKERS"], summary: "s"}'
cp "$W/posted.json" "$GH_STUB"; say maint "Q1 a, Q2 b"; R="$W/r23"; B mode 7 "$R"
G switch -qc docs/again; mkdir -p "$P/docs/bp/BP-003-invite"
doc BP-003 validated 'New process.' > "$P/docs/bp/BP-003-invite/process.md"; doc BP-003-acceptance validated > "$P/docs/bp/BP-003-invite/acceptance.md"
checked "$R"; B review 7 "$R" 1; expect "the documents' inputs" 0 $?
C="$R/documents-c1-codex"; cp "$C.in.markers" "$W/first.markers"
jq -n "$approve | .resolutions = [{finding_id: \"X1\", status: \"resolved\", evidence: \"e\"}]" > "$W/codex.json"
Rv codex "$C.in" "$C.json" "$C" "$C.ids"; expect "documents: Codex's output refused" 5 $?
Rv repeat "$C"; expect "documents: asked for once more" 0 $?
ok "documents: the same input, with the error and other markers" 'grep -qF "the trace" "$C.in" && grep -qF "not asked or answered twice X1" "$C.in" && ! cmp -s "$C.in.markers" "$W/first.markers"'
jq -n "$approve" > "$W/codex.json"; Rv codex "$C.in" "$C.json" "$C" "$C.ids"; expect "documents: the repeat, accepted" 0 $?
C="$R/documents-c1-claude"; jq -n "$approve | .read_markers = []" > "$C.json"; B ran "$R" 1 --model m1 --tokens 500 --seconds 5
Rv check "$C.json" "$C.ids" --markers "$C.in.markers"; expect "documents: the subagent's output refused" 5 $?
Rv repeat "$C"; expect "documents: the subagent asked once more" 0 $?; B ran "$R" 1 --model m1 --tokens 600 --seconds 6
B calls "$R"; expect "calls, with the repeats" 0 $?
ok "calls: both calls of each reviewer, each with its tokens" \
  '[ "$(grep -c "^| review 1, Codex | stub-model | high | 12345 |" "$W/log")" = 2 ] && grep -qF "| review 1, Claude | m1 | not read | 500 | 5 |" "$W/log" && grep -qF "| review 1, Claude | m1 | not read | 600 | 6 |" "$W/log"'
ok "calls: the refused ones are named, and still one cycle" '[ "$(grep -cE "^\| review 1, .*refused" "$W/log")" = 2 ] && grep -qF "Review cycles: 1 of at most 2, plus one repeat" "$W/log"'
# The guards refuse bp.sh while the other reviewer runs, so the refused call may be recorded after its repeat (issue #10)
rm -f "$C.refused.call.json" "$C.call.json"; B ran "$R" 1 --refused --model m1 --tokens 700 --seconds 7; expect "ran --refused, after the repeat" 0 $?
B ran "$R" 1 --model m1 --tokens 800 --seconds 8; B calls "$R"
ok "calls: each on its own line" 'grep -F "| 700 | 7 | refused, asked once more |" "$W/log" | grep -qF "review 1, Claude" && grep -qF "| 800 | 8 | returned |" "$W/log"'
mv "$C.refused.json" "$C.x"; B ran "$R" 1 --refused --tokens 1; expect "ran --refused without a refused output" 12 $?; mv "$C.x" "$C.refused.json"
jq -n "$finding | .read_markers = [\"@MARKERS\"]" | jq --argjson m "$(jq -R . "$C.in.markers" | jq -s .)" '.read_markers = $m' > "$C.json"
printf '### C1\nAdded a refusal.\n' > "$W/changes.md"
B review 7 "$R" 2 "$C.json" "$R/documents-c1-codex.json" "$W/changes.md"; expect "documents: the second cycle reads the accepted outputs" 0 $?
ok "documents: the finding of the accepted output" 'grep -q "^C1" "$R/documents-c2-claude.ids"'
G checkout -q -- .; G clean -qfd docs; G switch -q main

echo "== $pass passed, $fail failed"
[ "$fail" -eq 0 ]
