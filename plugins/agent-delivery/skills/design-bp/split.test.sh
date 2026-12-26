#!/usr/bin/env bash
# Tests for the split of a feature into Business Processes (issue #21): split.sh, through bp.sh. Two
# blind proposals, a common version, the verdicts, the result a script gives, its record, the issues,
# the next process, and what the maintainer contests. The product, gh and codex are those of
# fixtures.sh: nothing reaches GitHub or Codex. The outputs are validated by the real ajv-cli.
#
#   bash plugins/agent-delivery/skills/design-bp/split.test.sh      # from the repository root
set -u
HERE="$(cd "$(dirname "$(realpath "$0")")" && pwd)"
S="$HERE/bp.sh"
. "$HERE/fixtures.sh"

BODY="An owner invites someone. The person joins the company. An owner removes a member."
feature() { reset; db --arg b "$BODY" '.issues["7"].body = $b'; }
brief > "$W/brief.md"; decisions 1 > "$W/dec1.json"
split_brief "An owner invites someone." "The person joins the company." "An owner removes a member." > "$W/brief3.md"
copy() { rm -rf "${W:?}/$2"; cp -r "$W/$1" "$W/$2"; }                       # a state, taken up again for another branch
says() { grep -qF -- "$1" "$W/log"; }
next_() { sed -n 's/^split: next, //p' "$W/log" | tail -1; }
R() { jq -r "$1" "$W/$D_/split-result.json"; }                              # of the state $D_
titles() { jq -r '[.processes[].title] | join(",")' "$W/$1/split-result.json" 2> /dev/null; }
two()   { { proc Invite N1,N2; proc Remove N3 '.depends_on = [{process: 1, why: "somebody is there"}]'; } | proposal "${1:-.}"; }
three() { { proc Invite N1; proc Join N2 '.depends_on = [{process: 1, why: "invited first"}]'; proc Remove N3 '.depends_on = [{process: 2, why: "a member first"}]'; } | proposal "${1:-.}"; }
whole() { proc All N1,N2,N3 | proposal "${1:-.}"; }
codex() { cat > "$W/codex.json"; B codex "$W/$1" "$2"; }                      # <state> <call>, its answer on stdin
strip='del(.read_markers)'
defect() { jq -n --arg k "$1" --arg s "$2" '{kind: $k, what: "what is wrong", source: $s, processes: [1], of: null}'; }
defects() { # <the complete split> <defect>...
  local s="$1"; shift; printf '%s\n' "$@" | jq -s --argjson s "$(jq "$strip" <<< "$s")" '{verdict: "defects", resolutions: [], defects: ., remarks: [], split: $s, read_markers: ["@MARKERS"]}'; }
D1="$(defect false_fact 'docs/decisions.md#One')"; D2="$(defect need_not_carried N3)"

# ---- 1. the brief --------------------------------------------------------------------------------
feature
bad_brief() { sed "$2" "$W/brief3.md" > "$W/b.md"; B split 7 "$W/b" "$W/b.md"; expect "refused brief: $1" 10 $?; ok "  named" 'says "'"$3"'"'; }
bad_brief "words the issue does not hold" 's/removes a member/fires a member/' "N3"
bad_brief "a need numbered twice" 's/^- N3/- N2/' "N3"
bad_brief "no need" '/^- N/d' "Needs"
bad_brief "a need that is not quoted" 's/^- N2: .*/- N2: they join/' "Needs"
bad_brief "a classification" '1i ## Triage\nTwo processes.\n' "Triage"
bad_brief "nothing touched" '/^- docs/d' "Touched"
bad_brief "another commit" 's/^[0-9a-f]\{40\}$/0000/' "Commit"
B prepare "$W/b" proposal; expect "no call before the brief" 12 $?
enough "$W/s0"; B split 7 "$W/s0" "$W/brief3.md"; expect "the brief" 0 $?
ok "and what comes next" '[ "$(next_)" = "proposal, Claude" ]'
B brief 7 "$W/s0" "$W/brief.md"; expect "no exploration before the split" 12 $?

# ---- 2. two blind proposals, both seeing one process ----------------------------------------------
copy s0 one
whole | claude "$W/one" proposal; expect "Claude's proposal" 0 $?
ok "then Codex's" '[ "$(next_)" = "proposal, Codex" ]'
whole '.processes[0].actor = "somebody"' | codex one proposal; expect "Codex's proposal" 0 $?
pin() { sed -n '/^===== BRIEF/,/^===== END OF BRIEF/p' "$1" | grep -vE '^read-marker-'; }
ok "the same brief in both, with the needs" '[ -n "$(pin "$W/stdin")" ] && [ "$(pin "$W/stdin")" = "$(pin "$W/claude-stdin")" ] && grep -qF "N3: \"An owner removes a member.\"" "$W/stdin"'
ok "neither learns of another" '[ -s "$W/stdin" ] && [ -s "$W/claude-stdin" ] && ! cat "$W/stdin" "$W/claude-stdin" | sed "s/CLAUDE\.md//g" | grep -qiE "codex|claude|other (designer|answer|model|proposal)|another (designer|answer|model|proposal|split)|second (designer|answer|model)|two (proposals|models|designers)"'
ok "both see one process: that is the split" 'says "split: result, 1 process" && [ "$(titles one)" = All ]'
B prepare "$W/one" common; expect "no common version" 12 $?
B codex "$W/one" verdict; expect "no verdict" 12 $?
B post 7 "$W/one" split; expect "no comment" 12 $?
ok "nothing on the issue, one call to each" '[ "$(jq ".comments[\"7\"] | length" "$GH_STUB")" = 0 ] && B calls "$W/one" && says "Split: 1 call(s) to Claude and 1 to Codex, of at most 3 each"'
B brief 7 "$W/one" "$W/brief.md"; expect "the explorations follow, in the same directory" 0 $?
copy s0 same; whole '.processes[0].changes = "BP-001"' | claude "$W/same" proposal; whole '.processes[0].changes = "BP-001"' | codex same proposal
ok "both change the same existing process: the split too" 'says "split: result, 1 process"'
copy s0 mix; whole | claude "$W/mix" proposal; whole '.processes[0].changes = "BP-001"' | codex mix proposal
ok "one new, the other a change: a common version" '[ "$(next_)" = "common version, Claude" ]'

# ---- 3. what a split may not be, from either model ------------------------------------------------
copy s0 r0; n=0
refused() { # name, jq filter on a split of three processes, text named
  copy r0 r; three "$2" | codex r proposal; expect "refused split: $1" 5 $?; ok "  named" 'says "'"$3"'"'; }
refused "a need carried by nobody" '.processes[2].needs = ["N2"]' "N3"
refused "a need left out without a reason" '.processes[2].needs = ["N2"] | .left_out = [{need: "N3", reason: " "}]' "N3"
refused "a need that does not exist" '.processes[0].needs += ["N8"]' "N8"
refused "no actor" '.processes[1].actor = " "' "process 2: no actor"
refused "no trigger" '.processes[1].trigger = ""' "process 2: no trigger"
refused "no outcome" '.processes[1].outcome = ""' "process 2: no outcome"
refused "two with the same three" '.processes[2] |= (.actor = "The actor of Join" | .trigger = "the trigger of Join." | .outcome = "the  outcome of join")' "processes 2 and 3"
refused "an unknown dependency" '.processes[1].depends_on[0].process = 9' "process 2: depends on 9"
refused "a dependency on itself" '.processes[1].depends_on[0].process = 2' "process 2: depends on itself"
refused "a cycle" '.processes[0].depends_on = [{process: 3, why: "w"}]' "1, 2, 3"
refused "an existing process that does not exist" '.processes[1].changes = "BP-004"' "BP-004"
refused "the issue's own goal nowhere" '.goal = 7' "goal"
copy r0 r; three '.processes[1].actor = " "' | claude "$W/r" proposal; expect "the same check on Claude's" 5 $?
ok "asked once more" '[ "$(next_)" = "proposal, Claude" ]'
three | claude "$W/r" proposal; expect "accepted then" 0 $?
ok "told why" 'grep -qF "process 2: no actor" "$W/claude-stdin"'

# ---- 4. the common version and the verdicts ------------------------------------------------------
copy s0 c0; three | claude "$W/c0" proposal; two | codex c0 proposal; copy c0 cp
B codex "$W/c0" verdict; expect "no verdict before the common version" 12 $?
three | common '.taken |= .[:1]' | claude "$W/c0" common; expect "a common version that does not say what it took from each" 5 $?
three | common | claude "$W/c0" common; expect "the common version" 0 $?
ok "from the brief and both proposals" 'grep -qF "PROPOSAL A" "$W/claude-stdin" && grep -qF "PROPOSAL B" "$W/claude-stdin" && grep -qF "===== BRIEF" "$W/claude-stdin"'
ok "then the verdict" '[ "$(next_)" = "verdict, Codex" ]'
copy c0 h; jq -n "$holds" | codex h verdict; expect "holds" 0 $?
D_=h; ok "the common version is the split" 'says "split: result, 3 processes" && [ "$(R .from)" = common ]'
bad_verdict() { copy c0 v; codex v verdict; expect "refused verdict: $1" 5 $?; ok "  named" 'says "'"$2"'"'; }
copy c0 v; defects "$(two)" "$(defect need_not_carried 'docs/decisions.md#One')" | codex v verdict; expect "a need not carried, shown by a path and its section" 0 $?
defects "$(two)" "$(defect preference N1)"                            | bad_verdict "a preference given as a defect" "kind"
defects "$(two)" "$(defect false_fact ' ')"                           | bad_verdict "a defect without a source" "source"
defects "$(two)" "$(defect false_fact 'docs/none.md#x')"              | bad_verdict "a source that does not exist" "docs/none.md"
defects "$(two)" "$(defect false_fact 'docs/decisions.md')"           | bad_verdict "a path without its section" "docs/decisions.md"
defects "$(two)" "$(defect need_not_carried N9)"                      | bad_verdict "a need that does not exist" "N9"
defects "$(two)" "$D1" | jq '.split = null'                           | bad_verdict "defects without a complete split" "complete split"
defects "$(two '.processes[1].needs = ["N2"]')" "$D1"                 | bad_verdict "a complete split that drops a need" "N3"
defects "$(two)" "$D1" | jq '.verdict = "holds"'                      | bad_verdict "holds, with a defect" "holds"
defects "$(two)" "$D1" | jq '.defects = [] | .remarks = ["I would rather have two"]' | bad_verdict "defects, with none but a remark" "no defect"

# ---- 5. the revision, the last verdict -------------------------------------------------------------
defects "$(two)" "$D1" "$D2" > "$W/two-defects.json"
copy c0 d0; codex d0 verdict < "$W/two-defects.json"; expect "defects" 0 $?
ok "then one revision" '[ "$(next_)" = "revision, Claude" ]'
answers='.answers = [{defect: "X1", corrected: true, how: "corrected it", source: null}, {defect: "X2", corrected: false, how: "it is carried by 3", source: "N3"}]'
three | common "$answers | .answers |= .[:1]" | claude "$W/d0" revision; expect "a revision that leaves a defect without an answer" 5 $?
ok "names it" 'says X2'
three '.processes[0].title = "Invite somebody"' | common "$answers" | claude "$W/d0" revision; expect "the revision" 0 $?
ok "it had the defects and the complete split" 'grep -qF "X1" "$W/claude-stdin" && grep -qF "===== VERDICT" "$W/claude-stdin"'
ok "then one last verdict" '[ "$(next_)" = "last verdict, Codex" ]'
last() { # <resolved X1> <resolved X2> <jq filter>: a last verdict
  defects "$(two)" "$D1" "$D2" | jq --argjson a "$1" --argjson b "$2" '.defects[0].of = "X1" | .defects[1].of = "X2"
    | .resolutions = [{defect: "X1", resolved: $a, why: "w1"}, {defect: "X2", resolved: $b, why: "w2"}]
    | .defects |= [.[] | select((.of == "X1" and $a) or (.of == "X2" and $b) | not)]
    | if (.defects | length) == 0 then .verdict = "holds" | .split = null else . end' | jq "${3:-.}"; }
copy d0 l; last true true | codex l last-verdict; expect "nothing left" 0 $?
D_=l; ok "the revised version is the split" 'says "split: result, 3 processes" && [ "$(R ".processes[0].title")" = "Invite somebody" ]'
copy d0 l; last true true '.resolutions |= .[:1]' | codex l last-verdict; expect "a last verdict that leaves a defect without an answer" 5 $?
copy d0 l; last true true '.verdict = "defects" | .defects = [{kind: "false_fact", what: "w", source: "N1", processes: [1], of: null}] | .split = '"$(two "$strip")" | codex l last-verdict; expect "a new defect that is not of the revision" 5 $?
ok "named" 'says "revision"'
B codex "$W/d0" verdict; expect "a verdict is given once" 12 $?

# ---- 6. defects still standing: the session's checks, the script's result ---------------------------
copy d0 st; last false false | codex st last-verdict; expect "two defects still stand" 0 $?
ok "the session checks them" '[ "$(next_)" = "settle, the session" ]'
found() { jq -n --arg a "$1" --arg b "$2" '[{defect: "X1", finding: $a, read: "docs/decisions.md, One: it says one"}, {defect: "X2", finding: $b, read: "N3: carried"}]' > "$W/found.json"; }
settled() { copy "$1" x; found "$2" "$3"; B settle "$W/x" "$W/found.json"; }
found confirmed maybe; B settle "$W/st" "$W/found.json"; expect "a finding that is none of the three" 5 $?
found confirmed confirmed; jq '.[:1]' "$W/found.json" > "$W/f"; B settle "$W/st" "$W/f"; expect "a defect not checked" 5 $?; ok "named" 'says X2'
found confirmed confirmed; jq '.[0].read = ""' "$W/found.json" > "$W/f"; B settle "$W/st" "$W/f"; expect "a finding without what was read" 5 $?
D_=x
settled st confirmed not_confirmed; expect "one confirmed" 0 $?
ok "Codex's complete split" '[ "$(titles x)" = Invite,Remove ] && [ "$(R .from)" = codex ]'
settled st not_confirmed not_confirmed; ok "none confirmed: the common version" '[ "$(R ".processes | length")" = 3 ] && [ "$(R .from)" = common ]'
settled st not_established not_confirmed; ok "one not established: the one with fewer processes" '[ "$(titles x)" = Invite,Remove ]'
ok "and it is kept, with the process concerned" '[ "$(R "[.unestablished[] | .id, .processes[]] | map(tostring) | join(\",\")")" = X1,1 ]'
copy d0 st2; last false false '.split = '"$(three "$strip"'| .processes[0].title = "Codex own"')" | codex st2 last-verdict
settled st2 not_established not_established; ok "as many processes: the common version" '[ "$(R ".processes[0].title")" = "Invite somebody" ]'
settled st2 not_established confirmed; ok "one confirmed beside one not established: Codex's" '[ "$(R ".processes[0].title")" = "Codex own" ]'
copy d0 st4; last false false '.split = '"$({ proc A N1; proc B N2; proc C N3; proc E N3; } | proposal "$strip")" | codex st4 last-verdict
settled st4 not_established not_confirmed; ok "Codex's has more: the common version" '[ "$(R .from)" = common ]'

# ---- 7. a call that fails ----------------------------------------------------------------------------
fails() { touch "$W/codex-fails"; B codex "$W/$1" "$2"; local rc=$?; rm -f "$W/codex-fails"; return $rc; }
silent() { B prepare "$W/$1" "$2"; B accept "$W/$1" "$2"; B prepare "$W/$1" "$2"; B accept "$W/$1" "$2"; } # the subagent gives nothing, twice
D_=f
copy s0 f; three | claude "$W/f" proposal; fails f proposal; expect "Codex fails" 6 $?
ok "the split is Claude's, and it says so" 'says "split: result, 3 processes" && [ "$(R .from)" = claude ] && [ "$(R ".missing | join(\",\")")" = Codex ]'
copy s0 f; silent f proposal; expect "Claude gives nothing, twice" 5 $?
two | codex f proposal; ok "the split is Codex's, and it says so" 'says "split: result, 2 processes" && [ "$(R .from)" = codex ] && [ "$(R ".missing | join(\",\")")" = Claude ]'
copy s0 none; silent none proposal; fails none proposal
ok "both fail: it says so" 'says "split: none" && [ ! -e "$W/none/split-result.json" ]'
B post 7 "$W/none" split; expect "nothing is posted" 12 $?
ok "nothing is opened" '[ "$(jq ".issues | length" "$GH_STUB")" = 1 ] && [ "$(jq ".comments[\"7\"] | length" "$GH_STUB")" = 0 ]'
B brief 7 "$W/none" "$W/brief.md"; expect "nor explored" 12 $?
copy s0 f; three | claude "$W/f" proposal; two | codex f proposal; silent f common
ok "no common version: the proposal with fewer processes" '[ "$(titles f)" = Invite,Remove ] && [ "$(R ".missing | join(\",\")")" = Claude ]'
copy c0 f; fails f verdict; ok "no verdict: the common version" '[ "$(R .from)" = common ] && [ "$(R ".missing | join(\",\")")" = Codex ]'
copy c0 f; codex f verdict < "$W/two-defects.json"; silent f revision
ok "no revision: the defects stand, and are checked" '[ "$(next_)" = "settle, the session" ]'
found confirmed not_confirmed; B settle "$W/f" "$W/found.json"; ok "the split ends" '[ "$(titles f)" = Invite,Remove ]'
copy d0 f; fails f last-verdict; ok "no last verdict: the first one's defects are checked" '[ "$(next_)" = "settle, the session" ]'
found not_confirmed not_confirmed; B settle "$W/f" "$W/found.json"; ok "the revised version, and it says who is missing" '[ "$(R ".processes[0].title")" = "Invite somebody" ] && [ "$(R ".missing | join(\",\")")" = Codex ]'

# ---- 8. the bound --------------------------------------------------------------------------------------
over() { # <claude|codex> <a call that would otherwise be allowed> <state>
  copy "$3" o; jq --arg by "$1" '.calls = [.calls[] | select(.by != $by)] + [range(3) | {n: 0, name: "split-x\(.)", by: $by, attempt: 1, status: "accepted", file: null}]' "$W/o/split-state.json" > "$W/o/x" && mv "$W/o/x" "$W/o/split-state.json"
  if [ "$1" = codex ]; then B codex "$W/o" "$2"; else B prepare "$W/o" "$2"; fi; }
over claude proposal s0; expect "a fourth call to Claude" 12 $?; ok "says the bound" 'says "at most 3"'
over codex proposal s0; expect "a fourth call to Codex" 12 $?; ok "says the bound" 'says "at most 3"'

# ---- 9. the record ---------------------------------------------------------------------------------------
copy st rec; found not_established not_confirmed; B settle "$W/rec" "$W/found.json"; F="$W/rec/split.md"
ok "its first line" '[ "$(head -1 "$F")" = "BP split: 2 processes" ]'
ok "the processes, their dependencies" 'grep -qE "^\| 2 \| Remove \| .*somebody is there" "$F"'
ok "what came from each model" 'grep -qF "its titles" "$F" && grep -qF "N1 says otherwise" "$F"'
ok "each defect and how it was settled" 'grep -qE "X1.*not established.*it says one" "$F" && grep -qE "X2.*not confirmed" "$F"'
ok "the calls" 'grep -qF "| split, last verdict, Codex | stub-model | high | 12345 |" "$F"'
ok "it asks nothing" '! grep -qE "Q0|[Aa]nswer in|\?$" "$F"'
B issues 7 "$W/rec" /dev/null; expect "no issue before the record" 12 $?
B post 7 "$W/rec" split; expect "posted" 0 $?
B post 7 "$W/rec" split; expect "not twice" 12 $?
cp "$GH_STUB" "$W/recorded.json"
ok "mode: explore, and nothing is asked" '[ "$(mode)" = explore ] && ! grep -q "^unanswered" "$W/log" && says "process 2: Remove, no issue yet"'
B split 7 "$W/again" "$W/brief3.md"; expect "a recorded split is not made again" 12 $?

long="$(printf 'word %.0s' {1..300})end-of-it"
{ copy cp long; three | common ".goal = 3 | .taken[0].took = \"$long\"" | claude "$W/long" common && jq -n "$holds" | codex long verdict; } > /dev/null
ok "a long text is whole, when the comment has room" 'grep -qF "end-of-it" "$W/long/split.md"'
huge="$(for _ in {1..11}; do printf %s "$long"; done)"
{ copy cp huge; three | common ".processes |= map(.outcome += \"$huge\") | .taken |= map(.took = \"$huge\")" | claude "$W/huge" common && jq -n "$holds" | codex huge verdict; } > /dev/null
ok "and shorter when it has none: the record can always be posted" '[ -s "$W/huge/split.md" ] && [ "$(wc -m < "$W/huge/split.md")" -lt 65000 ]'
feature; B post 7 "$W/long" split; ok "mode: a dependency whose issue is not opened yet" '[ "$(mode)" = explore ] && ! says "#null" && says "Join, no issue yet"'

# ---- 10. the issues ---------------------------------------------------------------------------------------
issue_() { jq -n '{issues: [{process: 2, title: "Remove a member", labels: ["area", "kind:story"], type: null, parent: 7,
  searched: "open issues, for remove, member, access", not_carried: "none asks to remove somebody",
  body: "## Goal\n\n> An owner removes a member.\n\nIt comes from #7.\n"}]}' | jq "${1:-.}" > "$W/issues.json"; }
bad_issue() { cp "$W/recorded.json" "$GH_STUB"; issue_ "$2"; B issues 7 "$W/i" "$W/issues.json"; expect "refused: $1" 5 $?; ok "  named, and nothing opened" 'says "'"$3"'" && [ "$(jq ".issues | length" "$GH_STUB")" = 1 ]'; }
bad_issue "a body without the need's words" '.issues[0].body = "From #7."' N3
bad_issue "a body that does not name its issue" '.issues[0].body = "An owner removes a member."' "#7"
bad_issue "a process without its issue" '.issues = []' "process 2"
bad_issue "a label the profile does not allow" '.issues[0].labels += ["prio"]' prio
bad_issue "an issue to open, without what was searched" '.issues[0].searched = " "' "process 2: it does not say what was searched"
bad_issue "an issue to open, without saying that none carries it" 'del(.issues[0].not_carried)' "process 2: it does not say why no open issue carries it"
bad_issue "an issue for the process that this one keeps" '.issues += [.issues[0] | .process = 1]' "process 1"
cp "$W/recorded.json" "$GH_STUB"; issue_ '.issues[0].labels += ["kind:none"]'; db '.refuse = ["POST issues/7/sub_issues"]'
mkdir -p "$AGENT_WITHHELD_DIR/o__r"; jq '{id: "W1", session: "", titles: ["a title of ten letters"], quotes: [], places: [], words: []} + {titles: [.issues[0].title + "\n" + (.issues[0].body | split("\n")[0])]}' "$W/issues.json" > "$AGENT_WITHHELD_DIR/o__r/W1.json"
cp "$GH_STUB" "$W/before.json"; B issues 7 "$W/i" "$W/issues.json"; expect "an issue that says a withheld point is not opened" 15 $?
ok "nothing is" 'cmp -s "$GH_STUB" "$W/before.json"'; rm -r "$AGENT_WITHHELD_DIR"
B issues 7 "$W/i" "$W/issues.json"; expect "a refused label and a refused link do not end the run" 0 $?
ok "both named" 'says "refused: label \"kind:none\"" && says "refused: parent #7"'
NEW="$(jq -r '[.issues[].number] | max' "$GH_STUB")"
ok "opened, with what GitHub took" '[ "$(jq -r ".issues[\"$NEW\"] | .title + (.labels | join(\",\"))" "$GH_STUB")" = "Remove a memberarea,kind:story" ]'
ok "its dependency, as the split says" '[ "$(jq -c ".issues[\"$NEW\"].blocked_by" "$GH_STUB")" = "[7000]" ]'
ok "the record names it, in one comment" '[ "$(jq "[.comments[\"7\"][] | select(.body | startswith(\"BP split\"))] | length" "$GH_STUB")" = 1 ] && jq -r ".comments[\"7\"][0].body" "$GH_STUB" | grep -qE "^\| 2 \| Remove .*\| #$NEW \|$"'
ok "and what was refused" 'jq -r ".comments[\"7\"][0].body" "$GH_STUB" | grep -qF "kind:none"'
db 'del(.refuse)'; cp "$GH_STUB" "$W/opened.json"
B issues 7 "$W/i2" "$W/issues.json"; ok "a second run opens nothing" '[ "$(jq ".issues | length" "$GH_STUB")" = 2 ]'
jq --slurpfile r "$W/recorded.json" '.comments["7"] = $r[0].comments["7"]' "$W/opened.json" > "$GH_STUB" # the first run stopped before it wrote the number
B issues 7 "$W/i3" "$W/issues.json"; expect "an earlier run stopped between the two" 0 $?
ok "its issue is found, and used" '[ "$(jq ".issues | length" "$GH_STUB")" = 2 ] && says "process 2: #$NEW, already opened" && jq -r ".comments[\"7\"][0].body" "$GH_STUB" | grep -qE "\| #$NEW \|$"'
ok "a link that was missing is set" '[ "$(jq ".issues[\"$NEW\"].parent" "$GH_STUB")" = 7 ] && [ "$(jq -c ".issues[\"$NEW\"].blocked_by" "$GH_STUB")" = "[7000]" ]'
jq --slurpfile r "$W/recorded.json" --arg n "$NEW" '.comments["7"] = $r[0].comments["7"] | .issues[$n].user.login = "stranger"' "$W/opened.json" > "$GH_STUB"
B issues 7 "$W/i4" "$W/issues.json"; ok "a stranger's issue that copies the mark is not it" '[ "$(jq ".issues | length" "$GH_STUB")" = 3 ]'

# ---- 11. the next process ------------------------------------------------------------------------------------
listed() { # <jq filter of the processes>: a record that names them, #7 keeps the first
  feature; local d; d="$(jq -nc --argjson b "[$(proc A N1), $(proc B N2), $(proc C N3), $(proc D N3)]" '{processes: ($b | to_entries | map(.value + {issue: (if .key == 0 then 7 else 70 + .key end)})), goal: 1, needs: [{id: "N1", words: "w", maintainer: false}], left_out: [], questions: [], unestablished: [], missing: [], from: "common", how: "h"}' | jq -c "$1")"
  say bot "$(printf 'BP split: 4 processes\n\nt\n\n<!-- design-bp: %s -->' "$d")"; db '.issues += ([71, 72, 73] | map({key: "\(.)", value: {id: (. * 1000), number: ., title: "t", body: "b", state: "open", user: {login: "bot"}}}) | from_entries)'
  B next 7 "$W/n"; }
dep() { echo ".processes[$1].depends_on = [$(printf '{"process": %s, "why": "w"},' "${@:2}" | sed 's/,$//')]"; }
listed "$(dep 0 2) | $(dep 2 2) | $(dep 3 2)"; ok "the only one that depends on no other" 'says "next: process 2, B, #71"'
ok "another issue: it says so" 'says "another issue than #7"'
listed "$(dep 1 3) | $(dep 3 3)"; ok "of several, the one that most others depend on" 'says "next: process 3, C, #72"'
listed .; ok "as many: the order of the list" 'says "next: process 1, A, #7" && ! says "another issue"'
listed '.processes[2].issue = null'; expect "a process without its issue" 12 $?

# ---- 12. the words of the issue the split came from ------------------------------------------------------------
cp "$W/opened.json" "$GH_STUB"
parent() { B mode "$NEW" "$W/p"; jq -c "$1" "$W/p/view.json"; }
ok "the new issue: a process of the split, not to be split again" '[ "$(parent ".place.here")" = 2 ] && says "split: process 2 of 2 of #7"'
ok "the maintainer's words there are a source" '[ "$(parent "[.parent.trusted, (.parent.body | contains(\"joins the company\"))]")" = "[true,true]" ]'
db '.issues["7"].user.login = "bot"'; ok "not when the agent wrote that issue" '[ "$(parent .parent.trusted)" = false ]'
jq '.comments["7"] = []' "$W/opened.json" > "$GH_STUB"; ok "nor when no split comment names the new issue" '[ "$(parent .parent)" = null ]'
jq '.comments["7"][0].user.login = "stranger"' "$W/opened.json" > "$GH_STUB"; ok "nor when a stranger posted it" '[ "$(parent .parent)" = null ]'
cp "$W/opened.json" "$GH_STUB"; HEAD2="$W/kid"; B brief "$NEW" "$HEAD2" "$W/brief.md"; expect "a process of a split has its own foundations" 12 $?; enough "$HEAD2" "$NEW"; B brief "$NEW" "$HEAD2" "$W/brief.md"; expect "the new issue is explored, in its own directory" 0 $?
exploration | claude "$HEAD2"; exploration > "$W/codex.json"; B codex "$HEAD2"
ok "each explorer reads the process, and the maintainer's own words" 'grep -qF "the outcome of Remove" "$W/stdin" && grep -qF "The person joins the company." "$W/stdin" && ! grep -qF "its titles" "$W/stdin"'
B decisions "$NEW" "$HEAD2" "$W/dec1.json"; expect "its decision file" 0 $?
ok "says at its head how the feature was split, with the record" 'sed -n 1,8p "$HEAD2/decisions-1.md" | grep -E "#7 .*split into 2 Business Processes.*https://github.invalid/issues/7#issuecomment"'
jq '.comments["7"][0].body |= sub("\"how\":\"[^\"]*\""; "\"how\":\"It is the common version: Codex did not take part.\"")' "$W/opened.json" > "$GH_STUB"
B decisions "$NEW" "$HEAD2" "$W/dec1.json"; ok "and when a model did not take part, that too" 'sed -n 3p "$HEAD2/decisions-1.md" | grep -qF "Codex did not take part" && sed -n 3p "$HEAD2/decisions-1.md" | grep -qF "https://github.invalid/issues/7#issuecomment"'
cp "$W/opened.json" "$GH_STUB"; B decisions "$NEW" "$HEAD2" "$W/dec1.json"
ok "and the defect that is not established, for its reviewers" '[ "$(jq -r "[.place.data.unestablished[].processes[]] | join(\",\")" "$HEAD2/view.json")" = 1 ] && ! grep -qF "X1" "$HEAD2/decisions-1.md"'
enough "$W/kept"; B brief 7 "$W/kept" "$W/brief.md"; exploration | claude "$W/kept"; exploration > "$W/codex.json"; B codex "$W/kept"; B decisions 7 "$W/kept" "$W/dec1.json"
ok "listed in the file of the process concerned" 'grep -qE "X1.*what is wrong" "$W/kept/decisions-1.md"'
B post 7 "$W/kept" decisions; cp "$GH_STUB" "$W/decided.json"

# ---- 13. the maintainer contests ----------------------------------------------------------------------------------
cp "$W/opened.json" "$GH_STUB"; say stranger "Split: one process only."; say bot "Split: one process only."; say maint "I would split it."
ok "another login, or other words: ignored" '[ "$(mode)" = explore ] && ! says "contests"'
say maint "Split:  "; ok "no word after it: ignored" 'mode > /dev/null; ! says "contests"'
say maint $'Split: joining is part of inviting,\nin one process.'
ok "the maintainer's: read" '[ "$(mode)" = explore ] && says "contests" && says "joining is part of inviting"'
B brief 7 "$W/con0" "$W/brief.md"; expect "nothing is explored on the contested split" 12 $?
B next 7 "$W/con0"; expect "nor continued" 12 $?
CON="$(jq -r '.comments["7"][-1].html_url' "$GH_STUB")"; cp "$GH_STUB" "$W/contested.json"
B mode "$NEW" "$W/p"; ok "the issue that this split opened: mode says it, with his comment" 'says "contests the split of #7" && says "$CON" && ! says "process 2 of 2 of #7"'
B brief "$NEW" "$W/kid1" "$W/brief.md"; expect "it is not explored" 12 $?; ok "  sent back to the issue that was split" 'says "#7" && says "$CON"'
B split "$NEW" "$W/kid2" "$W/brief3.md"; expect "nor split on its own" 12 $?; ok "  sent back too" 'says "#7" && says "$CON"'
B post "$NEW" "$HEAD2" decisions; expect "a decision file written before is not posted" 12 $?; ok "  sent back too" 'says "#7" && says "$CON"'
B decisions "$NEW" "$HEAD2" "$W/dec1.json"; expect "nor written" 12 $?; ok "  sent back too" 'says "#7" && says "$CON"'
jq '.comments["7"] |= .[:1]' "$W/opened.json" > "$GH_STUB"; B decisions "$NEW" "$HEAD2" "$W/dec1.json"; B post "$NEW" "$HEAD2" decisions; expect "posted before he contests" 0 $?
say maint "Split: one process."; B mode "$NEW" "$W/p"
ok "with its decision file posted: it goes on, and mode says it" 'says "mode: waiting" && says "contests the split of #7" && says "goes on"'
say maint "Q1 a" "$NEW"
B mode "$NEW" "$W/p"; ok "answered: it is written" 'says "mode: write" && says "contests the split of #7"'
cp "$W/contested.json" "$GH_STUB"
enough "$W/con"; B split 7 "$W/con" "$W/brief3.md"; expect "split again" 0 $?
two '.left_out = [{need: "N4", reason: "no"}]' | codex con proposal; expect "his words are a need that cannot be left out" 5 $?
ok "named" 'says N4 && grep -qF "joining is part of inviting" "$W/stdin"'
two '.processes[0].needs += ["N4"] | .processes[1].title = "Suspend" | .processes[1].actor = "x"' > "$W/con.json"
copy con con1; claude "$W/con1" proposal < "$W/con.json"; fails con1 proposal
B post 7 "$W/con1" split; expect "a second record" 0 $?
issue_ '.issues[0].title = "Suspend"'; B issues 7 "$W/con1" "$W/issues.json"; expect "its issues" 0 $?
ok "the issue of a dropped process is named, and left open" 'says "dropped: #$NEW" && [ "$(jq -r ".issues[\"$NEW\"].state" "$GH_STUB")" = open ]'
ok "nothing is contested any more" '[ "$(mode)" = explore ] && ! says "contests"'
cp "$W/decided.json" "$GH_STUB"; say maint "Split: three processes."
ok "after the decision file: not a new split, his words" '[ "$(mode)" = waiting ] && ! says "contests" && [ "$(jq -r ".words[0].text" "$W/m/view.json")" = "Split: three processes." ]'
copy one late; feature; say maint "Split: two processes."; B brief 7 "$W/late" "$W/brief.md"; expect "he contests before the explorations: the split of this directory is void" 12 $?

# ---- 14. a comment of the former form --------------------------------------------------------------------------------
feature; say bot $'BP split: 2 processes\n\n**Q0** Do we split it this way?\n\n<!-- design-bp: {"first":1} -->'
ok "a former split, with Q0: explore, nobody is waited for" '[ "$(mode)" = explore ] && ! grep -q "^unanswered" "$W/log"'
say maint "Q0 a"; ok "answered too" '[ "$(mode)" = explore ]'
enough "$W/former"; B split 7 "$W/former" "$W/brief3.md"; expect "and the split is made" 0 $?

# ---- 15. an issue that already exists for a process (issue #26) ---------------------------------------------------------
exists() { # a feature whose split is recorded, and #30, which the maintainer opened before any split
  cp "$W/${1:-recorded}.json" "$GH_STUB"
  db '.issues["30"] = {id: 30000, number: 30, title: "Take somebody out", body: "Whoever leaves the company is taken out.", state: "open", html_url: "https://github.invalid/issues/30", user: {login: "maint"}, labels: ["old"], type: "Epic", parent: 3, blocked_by: []} | .comments["30"] = []'; }
give() { jq -n '{issues: [{process: 2, issue: 30}]}' | jq "${1:-.}" > "$W/give.json"; }
thirty() { jq -cS '.issues["30"] | del(.blocked_by)' "$GH_STUB"; }
record_() { jq -r '[.comments["7"][] | select(.body | startswith("BP split"))][-1].body' "$GH_STUB"; }
origins() { jq '[.comments["30"][] | select(.body | startswith("BP origin: "))] | length' "$GH_STUB"; }
exists; give; BEFORE="$(thirty)"; B issues 7 "$W/g" "$W/give.json"; expect "an existing issue, given for a process" 0 $?
ok "no issue is opened" '[ "$(jq ".issues | length" "$GH_STUB")" = 2 ] && says "process 2: #30, which existed already"'
ok "its title, body, labels, type and parent are as they were" '[ "$(thirty)" = "$BEFORE" ]'
ok "it is linked" '[ "$(jq -c ".issues[\"30\"].blocked_by" "$GH_STUB")" = "[7000]" ]'
ok "the record names it" 'record_ | grep -qE "^\| 2 \| Remove .*\| #30 \|$" && [ "$(record_ | sed -n "s/^<!-- design-bp: \(.*\) -->$/\1/p" | jq ".processes[1].issue")" = 30 ]'
ok "one comment there names the issue that was split" '[ "$(origins)" = 1 ] && jq -r ".comments[\"30\"][0].body" "$GH_STUB" | grep -qF "#7"'
cp "$GH_STUB" "$W/given.json"
B issues 7 "$W/g" "$W/give.json"; expect "the same command again" 0 $?
ok "changes nothing" '[ "$(jq -cS . "$GH_STUB")" = "$(jq -cS . "$W/given.json")" ]'
db '.issues["30"].state = "closed"'; B issues 7 "$W/g" "$W/give.json"; expect "and again, once it is closed" 0 $?
jq --slurpfile r "$W/recorded.json" '.comments["7"] = $r[0].comments["7"]' "$W/given.json" > "$GH_STUB"
B issues 7 "$W/g" "$W/give.json"; ok "an earlier run stopped before the record: named, with one comment still" 'record_ | grep -qE "\| #30 \|$" && [ "$(origins)" = 1 ]'
exists; db '.refuse = ["POST issues/30/comments"]'; B issues 7 "$W/g" "$W/give.json"; expect "its comment is refused: the run stops" 2 $?
ok "and the record does not name it yet" '! record_ | grep -qF "#30"'

unfit() { # name, filter on GitHub, filter on issues.json, text named
  exists; db "$2"; give "$3"; cp "$GH_STUB" "$W/was.json"; B issues 7 "$W/g" "$W/give.json"; expect "refused: $1" 5 $?
  ok "  named, and nothing written" 'says "'"$4"'" && cmp -s "$GH_STUB" "$W/was.json"'; }
unfit "a closed issue" '.issues["30"].state = "closed"' . "#30 is closed"
unfit "a pull request" '.issues["30"].pull_request = {}' . "#30 is a pull request"
unfit "the issue that was split" . '.issues[0].issue = 7' "#7 is the issue that was split"
unfit "an issue that does not exist" . '.issues[0].issue = 99' "#99 does not exist"
unfit "what is not a number" . '.issues[0].issue = "30"' "process 2: issue is the number of an issue"
unfit "a number beside a title" . '.issues[0].title = "Remove"' "process 2: an existing issue is given by its number alone"
unfit "a number beside labels" . '.issues[0].labels = ["area"]' "process 2: an existing issue is given by its number alone"
four() { # a split of four processes, whose issues are still to be named but for those of the filter
  exists; db --argjson b "[$(proc A N1), $(proc B N2), $(proc C N3), $(proc D N3)]" '.comments["7"][0].body = "BP split: 4 processes\n\n| 2 | B | to open |\n\n<!-- design-bp: \({processes: ($b | to_entries | map(.value + {issue: (if .key == 0 then 7 else null end)})), goal: 1, needs: [], left_out: [], questions: [], unestablished: [], missing: [], from: "common", how: "h"} | '"${1:-.}"' | tojson) -->"'; cp "$GH_STUB" "$W/was.json"; }
four; give '.issues = [{process: 2, issue: 30}, {process: 3, issue: 30}, {process: 4, issue: 7}]'; B issues 7 "$W/g" "$W/give.json"; expect "refused: one issue for two processes" 5 $?
ok "  named, and nothing written" 'says "#30: given for processes 2 and 3" && cmp -s "$GH_STUB" "$W/was.json"'
four '.processes[2].issue = 30 | .processes[3].issue = 7'; give; B issues 7 "$W/g" "$W/give.json"; expect "refused: the issue that the record gives to another process" 5 $?
ok "  named" 'says "#30: the record gives it to process 3"'
exists opened; give; B issues 7 "$W/g" "$W/give.json"; expect "refused: another issue than the one the record names" 5 $?
ok "  named" 'says "process 2: the record names #$NEW"'

cp "$W/given.json" "$GH_STUB"
at30() { B mode 30 "$W/p30"; jq -c "$1" "$W/p30/view.json"; }
ok "run, it finds its place in the split" '[ "$(at30 "[.place.here, .place.from, .parent.number]")" = "[2,7,7]" ] && says "split: process 2 of 2 of #7"'
ok "its own words are a source, the maintainer wrote them" '[ "$(at30 "[.issue.trusted, .parent.trusted]")" = "[true,true]" ]'
B split 30 "$W/p31" "$W/brief3.md"; expect "it is not split again" 12 $?
enough "$W/kid30" 30; B brief 30 "$W/kid30" "$W/brief.md"; expect "it is explored" 0 $?
exploration > "$W/codex.json"; B codex "$W/kid30"; ok "as that process" 'grep -qF "the outcome of Remove" "$W/stdin" && grep -qF "Whoever leaves the company" "$W/stdin"'
db '.issues["30"].user.login = "bot"'; ok "not a source when the agent wrote it" '[ "$(at30 .issue.trusted)" = false ]'
jq '.comments["30"][0].user.login = "stranger"' "$W/given.json" > "$GH_STUB"; ok "a stranger's comment gives no place" '[ "$(at30 "[.parent, .orphan]")" = "[null,null]" ] && says "split: none yet"'
cp "$W/given.json" "$GH_STUB"; say maint "Split: one process."; ok "the maintainer contests that split: it is not designed" '[ "$(at30 .place)" = null ] && says "contests the split of #7"'
again() { # <the process>: a second record on #7, whose issues are to be named
  local b; b="$(jq -r '.comments["7"][0].body' "$W/recorded.json" | sed "s/Remove/$1/g")"; say bot "$b"; }
again Suspend; issue_ '.issues[0].title = "Suspend"'; B issues 7 "$W/g" "$W/issues.json"; expect "a new split without its process" 0 $?
ok "it is named as dropped, and left as it was" 'says "dropped: #30, Remove" && [ "$(thirty)" = "$BEFORE" ] && at30 .orphan.number | grep -qx 7'
cp "$W/given.json" "$GH_STUB"; say maint "Split: again."; again Remove; issue_; B issues 7 "$W/g" "$W/issues.json"; expect "a new split that still has its process" 0 $?
ok "it is used again, never doubled, and still not edited" '[ "$(jq ".issues | length" "$GH_STUB")" = 2 ] && record_ | grep -qE "\| #30 \|$" && [ "$(thirty)" = "$BEFORE" ] && [ "$(origins)" = 1 ]'

# ---- 16. an issue that a new split no longer names (issue #26) -------------------------------------------------------------
cp "$W/opened.json" "$GH_STUB"; say maint "Split: suspend, not remove."; again Suspend; REC="$(jq -r '.comments["7"][-1].html_url' "$GH_STUB")"
left() { # <when>
  B mode "$NEW" "$W/p"; ok "$1: mode says that the last split does not name it, with the record" 'says "mode: explore" && says "split: the last split of #7 does not name this issue ($REC)" && ! says "none yet"'
  B split "$NEW" "$W/o1" "$W/brief3.md"; expect "$1: it is not split" 12 $?; ok "  names the origin" 'says "run bp.sh issues on #7" && says "$REC"'
  rm -rf "$W/o2"; B brief "$NEW" "$W/o2" "$W/brief.md"; expect "$1: nor explored" 12 $?; ok "  names the origin" 'says "run bp.sh issues on #7"'
  B decisions "$NEW" "$HEAD2" "$W/dec1.json"; expect "$1: no decision file is written" 12 $?; ok "  names the origin" 'says "run bp.sh issues on #7"'
  B post "$NEW" "$HEAD2" decisions; expect "$1: nor posted" 12 $?; ok "  names the origin" 'says "run bp.sh issues on #7"'
  cp -r "$W/rec" "$W/o3"; B post "$NEW" "$W/o3" split; expect "$1: nor a split" 12 $?; ok "  names the origin" 'says "run bp.sh issues on #7"'; rm -rf "$W/o3"; }
left "before the new issues are named"
issue_ '.issues[0].title = "Suspend"'; B issues 7 "$W/o" "$W/issues.json"; left "after"
cp "$GH_STUB" "$W/left.json"
say maint "Split: three."; B mode "$NEW" "$W/p"; ok "when he contests that split too, it is made again first" 'says "does not name this issue" && says "contests it"'
cp "$W/left.json" "$GH_STUB"; say bot "$(jq -r '.comments["7"][0].body' "$W/recorded.json")" "$NEW"; B next "$NEW" "$W/o6"; ok "nor continued, when it was split itself" 'says "run bp.sh issues on #7"'
cp "$W/left.json" "$GH_STUB"; db --arg n "$NEW" '.issues[$n].user.login = "maint"'; B mode "$NEW" "$W/p"; ok "the mark in an issue that the agent did not write: a feature like another" 'says "split: none yet"'
cp "$W/opened.json" "$GH_STUB"; B decisions "$NEW" "$HEAD2" "$W/dec1.json"; B post "$NEW" "$HEAD2" decisions; expect "a decision file, posted while it was named" 0 $?
say maint "Split: suspend."; again Suspend; B mode "$NEW" "$W/p"
ok "it goes on, and mode says it" 'says "mode: waiting" && says "the last split of #7 does not name this issue" && says "goes on"'
say maint "Q1 a" "$NEW"; B mode "$NEW" "$W/p"; ok "answered: it is written" 'says "mode: write"'
cp "$W/left.json" "$GH_STUB"; say maint "Split: remove, after all."; again Remove; issue_; B issues 7 "$W/o4" "$W/issues.json"; expect "named again by issues" 0 $?
ok "the issue it had" 'says "process 2: #$NEW, already opened"'
B mode "$NEW" "$W/p"; ok "and its place is back" 'says "split: process 2 of 2 of #7" && ! says "does not name"'
rm -rf "$W/o5"; enough "$W/o5" "$NEW"; B brief "$NEW" "$W/o5" "$W/brief.md"; expect "it is explored" 0 $?

echo "== $pass passed, $fail failed"
[ "$fail" -eq 0 ]
