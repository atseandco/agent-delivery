#!/usr/bin/env bash
# Tests for contract.sh (the design-bp skill, issue #19), through bp.sh: from two validated documents to
# the software contract. Each state from fixtures of GitHub's answers, a run that resumes after an
# interruption at each step, the request, its approval, the design, the review inputs, the push. The
# fixtures are those of fixtures.sh. Nothing reaches GitHub or Codex, and no model is called.
#
#   bash plugins/agent-delivery/skills/design-bp/contract.test.sh      # from the repository root
set -u
HERE="$(cd "$(dirname "$(realpath "$0")")" && pwd)"
S="$HERE/bp.sh"
. "$HERE/fixtures.sh"
export BP_TODAY=2026-02-03

# ---- the product: BP-003's two documents are validated on main, and their issue is #7 -----------
F3=docs/bp/BP-003-invite; K="$F3/contract.md"
scen() { printf '**BP%s-AC-01 — One**\n- Given a\n- When b\n- Then c\n\n**BP%s-AC-02 — Two**\n- Given a\n- When b\n- Then c\n' "$1" "$1"; }
mkdir -p "$P/$F3" "$P/docs/adr"; doc BP-003 validated '- **BP003-R1** — Only the owner invites.' > "$P/$F3/process.md"; doc BP-003-acceptance validated "$(scen 003)" > "$P/$F3/acceptance.md"
sed -i 's/^applies: \[\]/issue: 40\napplies: []/' "$P/docs/bp/BP-001-found/process.md"
printf '| ADR-2 | Two | superseded by ADR-1 |\n' >> "$P/docs/decisions.md"
G add -A; G commit -qm documents; G push -q origin main; MAIN0="$(G rev-parse HEAD)"
HEAD_="$MAIN0"; split_brief "An owner invites someone." > "$W/one.md"
contract_doc() { # [<sed expression>]
  { printf -- '---\nid: BP-003-contract\nstatus: validated\nvalidated_by: the two reviewers\nvalidated_on: 2026-02-03\napplies: [ADR-1]\n---\n\n# BP-003 — Contract\n\n## 1. Owner\n\nThe end is computed when it is read.\n\n## 2. Guarantors\n\n| Scenario | Guarantor | Proof |\n|---|---|---|\n| BP003-AC-01 | The store | Integration |\n| BP003-AC-02 | The clock | Domain |\n\n## 3. Open points\n\n- How long it is kept.\n'; } | sed "${1:-}"; }

# A decision file, as this version posts it, then as one before it did: no contract among its paths
D="$W/dec"; mkdir -p "$D"
jq -n --arg c "$(git -C "$P" rev-parse HEAD)" '{issue: 7, commit: $c, calls: [{n:1,name:"explore-claude",by:"claude",attempt:1,status:"accepted"},{n:2,name:"explore-codex",by:"codex",attempt:1,status:"accepted"}]}' > "$W/state.json"
exploration | jq '.situations[0].id = "A-S1" | .questions[0].id = "A-Q1"' > "$W/a.json"; jq '.situations[0].id = "B-S1" | .questions[0].id = "B-Q1"' "$W/a.json" > "$W/b.json"
render_dec() { # <bp> <filter>
  reset; rm -rf "$D"; one_process "$D" > /dev/null; cp "$W/state.json" "$D/state.json"; cp "$W/a.json" "$D/explore-claude.json"; cp "$W/b.json" "$D/explore-codex.json"
  decisions 1 "$2" > "$W/dec.json"; B decisions 7 "$D" "$W/dec.json"; }
render_dec BP-009 '.bp = "BP-009" | .paths = ["docs/bp/BP-009-x/process.md", "docs/bp/BP-009-x/acceptance.md"]'; expect "a decision file of a new process" 0 $?
ok "it asks for contract.md with the two documents, so that he approves once" 'grep -qF -- "- \`docs/bp/BP-009-x/contract.md\`" "$D/decisions-1.md" && [ "$(grep -cF "Paths: yes" "$D/decisions-1.md")" -ge 1 ]'
render_dec BP-001 '.kind = "change" | .bp = "BP-001" | .paths = ["docs/bp/BP-001-found/process.md", "docs/bp/BP-001-found/acceptance.md"]'; expect "of a change to one" 0 $?
ok "it asks for its contract.md too" 'grep -qF -- "- \`docs/bp/BP-001-found/contract.md\`" "$D/decisions-1.md"'

file() { # <with the contract: 1|""> <kind> <bp> <folder>: the comment, technical questions "when" and "where"
  printf 'BP decisions: 1 question asked\n\nText.\n\n## Left to the contract\n\n- When an invitation ends is computed\n- How long it is kept\n\n%s\n' \
    "<!-- design-bp: $(jq -cn --arg f "$4" --arg k "$2" --arg b "$3" --arg c "$1" '{kind: $k, bp: $b, branch: "docs/bp-003-invite", paths: ["\($f)/process.md", "\($f)/acceptance.md"], series: 1, questions: [{id: "Q1", title: "t1", options: ["a", "b"]}], proposed: [], situations: [{id: "S1", title: "sent"}]} + (if $c == "" then {} else {contract: "\($f)/contract.md"} end)') -->"; }
start() { # <with the contract> [<kind>]: the documents merged, his answers given
  reset; say bot "$(file "$1" "${2:-new}" BP-003 "$F3")"; say maint $'Q1 a\nPaths: yes'
  db '.pulls = [{number: 50, html_url: "https://github.invalid/pull/50", state: "closed", merged_at: "2026-01-02", user: {login: "bot"}, head: {ref: "docs/bp-003-invite", repo: {full_name: "o/r"}}}]'; }
state() { B mode "${1:-7}" "$W/m"; sed -n 's/^contract: //p' "$W/log"; }
has() { grep -qE -- "$1" "$W/log"; }

# ---- 1. the state, from nothing to a request -------------------------------------------------------
start 1
ok "the documents validated: a contract to write" '[ "$(state)" = write ]'
ok "the mode of the documents stays what it was" 'has "^mode: done$" && has "^next: .*contract"'
ok "its path, new" 'has "^contract of: BP-003, $K, new"'
ok "each technical question of the decision file, under an identifier" 'has "^technical: T1, When an invitation ends is computed" && has "^technical: T2, How long it is kept"'
ok "no request yet, and contract.md approved already" 'has "^request: none" && has "^approval: https"'
start ""
ok "a decision file posted before this version is still read" '[ "$(state)" = write ] && has "^technical: T2, "'
ok "contract.md is not approved by it" 'has "^approval: missing, for $K"'
db '.comments["7"] = []'
ok "documents validated without a decision file on the issue, nor a header that names it: as before" '[ "$(mode)" = explore ] && ! has "^contract:"'
db '.issues["40"] = {id: 40000, number: 40, title: "Found", body: "b", user: {login: "maint"}} | .comments["40"] = []'
ok "a process validated before design-bp: its header names the issue" '[ "$(state 40)" = write ] && has "^mode: done$" && has "^contract of: BP-001, docs/bp/BP-001-found/contract.md, new"'
ok "approval missing, nothing technical left" 'has "^approval: missing" && ! has "^technical:"'
say maint "Split: two processes" 40; ok "unless he asks for a split there" '[ -z "$(state 40)" ] && has "^mode: explore"'
db '.comments["40"] = []'

sed -i 's/^applies: \[\]/issue: 40\napplies: []/' "$P/$F3/process.md"; G commit -qam two; G push -q origin main
ok "two processes name the issue: none is chosen, and it says so" '[ "$(state 40)" != write ] && has "^mode: explore" && has "^contract: .*BP-001, BP-003"'
G reset -q --hard "$MAIN0"; G push -qf origin main

# ---- 2. the request -------------------------------------------------------------------------------------
settled() { jq -n '[{id: "T1", by: "choice", how: "computed when it is read", why_ordinary: "one place, easy to undo"}, {id: "T2", by: "open", how: "no process erases anything yet"}]'; }
req() { # [<jq filter>]
  jq -n --argjson s "$(settled)" --arg k "$K" '{branch: "docs/bp-003-contract", paths: [$k], raised: [], settled: $s, design: null, questions: []}' | jq "${1:-.}" > "$W/req.json"; B contract 7 "$W/m" "$W/req.json"; }
kq='{title: "who reads it", situation: "an invitation holds a phone number", question: "who may read it?", options: [{option: "the owner.", consequence: "c1"}, {option: "everyone", consequence: "c2"}], recommended: "a", reason: "r", kind: "security", no_source: "docs/domain says nothing"}'
start 1; state > /dev/null
no() { req "$2"; expect "refused: $1" 5 $?; ok "  named" 'grep -qF -- "'"$3"'" "$W/log"'; }
no "a technical question lost" '.settled |= .[:1]' "T2"
no "settled twice" '.settled += [.settled[0]]' "T1"
no "an unknown question" '.settled += [{id: "T9", by: "open", how: "x"}]' "T9"
no "settled by an inactive decision" '.settled[0] = {id: "T1", by: "decision", how: "h", source: "ADR-2"}' "ADR-2"
no "settled by an unknown decision" '.settled[0] = {id: "T1", by: "decision", how: "h", source: "ADR-7"}' "ADR-7"
no "settled by code that does not exist" '.settled[0] = {id: "T1", by: "code", how: "h", source: "src/none.cs"}' "src/none.cs"
no "an ordinary choice that does not say why it is not structural" 'del(.settled[0].why_ordinary)' "structural"
no "a structural choice without a design" '.settled[0] = {id: "T1", by: "structural", how: "h", source: "D1"}' "design"
no "a design that is not on the issue" '.design = "https://github.invalid/other"' "https://github.invalid/other"
no "his answer, to a question that is not asked" '.settled[0] = {id: "T1", by: "maintainer", how: "h", source: "Q9"}' "Q9"
no "a technical question put to him" ".questions = [$kq | .kind = \"technical\"]" "technical"
no "a question without a recommendation" ".questions = [$kq | .recommended = \"d\"]" "Q2"
no "a question with one option" ".questions = [$kq | .options |= .[:1]]" "Q2"
no "a request without contract.md" '.paths = []' "$K"
no "a business document among the paths" ".paths += [\"$F3/process.md\"]" "$F3/process.md"
no "code among the paths" '.paths += ["src/a.cs"]' "src/a.cs"
no "the branch of the documents" '.branch = "docs/bp-003-invite"' "docs/bp-003-invite"
no "main as the branch" '.branch = "main"' "branch"
req; expect "a request that asks nothing" 0 $?
R="$W/m/contract-request-1.md"
ok "it says that nothing is asked, and how each question is settled" 'head -1 "$R" | grep -qE "^BP contract: 0 questions asked, 2 technical questions" && grep -qi "nothing is asked" "$R" && grep -qF "one place, easy to undo" "$R" && grep -qF "no process erases anything yet" "$R" && ! grep -qF "Paths: yes" "$R"'
sed -i '1s/0/1/' "$R"; B post 7 "$W/m" contract; expect "changed since it was rendered" 5 $?
req; B post 7 "$W/m" contract; expect "posted" 0 $?
ok "resumed after it: to write, on its branch, without another word of his" '[ "$(state)" = write ] && has "^request: https" && has "^approval: https" && has "^branch: docs/bp-003-contract, not on origin"'
req; expect "a second request needs something to ask" 5 $?

# asked: one question, and a record to approve
jq '.protected_paths[0].patterns += ["docs/adr/**", "docs/decisions.md"]' "$W/profile.json" > "$W/profile2.json"; export AGENT_PROFILE="$W/profile2.json"
start 1; state > /dev/null; req ".questions = [$kq] | .raised = [\"Who may read the number\"] | .settled += [{id: \"T3\", by: \"maintainer\", how: \"his answer\", source: \"Q2\"}] | .paths += [\"docs/adr/ADR-3.md\", \"docs/decisions.md\"]"; expect "a question and a decision record, in one request" 0 $?
ok "each question with its options, consequences and recommendation; each path to approve once" 'grep -qF "**Q2**" "$R" && grep -qF "a. the owner: c1" "$R" && grep -qF "Recommended: a" "$R" && grep -qF -- "docs/adr/ADR-3.md" "$R" && grep -qF "Paths: yes" "$R"'
B post 7 "$W/m" contract; cp "$GH_STUB" "$W/asked.json"
ok "waiting: neither answer" '[ "$(state)" = waiting ] && has "^unanswered: Q2"'
say maint "Q2 a"; ok "waiting: the question answered, the record not approved" '[ "$(state)" = waiting ] && ! has "^unanswered" && has "^approval: missing, for docs/adr/ADR-3.md, docs/decisions.md"'
say stranger "Paths: yes"; say bot "Paths: yes"; ok "waiting: an approval of another login is none" '[ "$(state)" = waiting ]'
say maint "Paths: no"; ok "waiting: the paths refused" '[ "$(state)" = waiting ] && has "^approval: refused"'
say maint "Paths: yes"; ok "write: answered and approved" '[ "$(state)" = write ] && has "^technical: T3, Who may read the number" && [ "$(jq -r ".answers.Q2.option" "$W/m/view.json")" = a ]'
cp "$W/asked.json" "$GH_STUB"; say maint $'Q2 a\nPaths: yes'; ok "both in one comment" '[ "$(state)" = write ]'
say maint "Q2 pourquoi ?"; ok "waiting: a question back" '[ "$(state)" = waiting ]'
cp "$W/asked.json" "$GH_STUB"; say maint $'Q2 a\nPaths: yes'; state > /dev/null
req ".settled = [] | .questions = [$kq | .opened_by = null]"; expect "a second request says what opened it" 5 $?
req ".settled = [] | .questions = [$kq | .opened_by = \"review\"] | .branch = \"docs/other\""; expect "a second request, opened by the review" 0 $?
B post 7 "$W/m" contract; ok "waiting again, its question numbered after the others" '[ "$(state)" = waiting ] && has "^unanswered: Q3"'
ok "the branch stays the first one's" 'has "^branch: docs/bp-003-contract,"'
say maint "Q3 a"; state > /dev/null; req ".settled = [] | .questions = [$kq | .opened_by = \"Q3\"]"; expect "never a third" 12 $?
export AGENT_PROFILE="$W/profile.json"

# files alone to approve: no word of a question
start ""; state > /dev/null; req; expect "a request that only asks to approve" 0 $?
ok "it says so once, and speaks of no question to answer" '[ "$(grep -cF "Paths: yes" "$R")" = 1 ] && ! grep -qF "A question that you leave out" "$R"'

# without a decision file: the request names the process
start 1; db '.comments["7"] = []'; state > /dev/null
req '.settled = []'; expect "no process is named: nothing to write a contract for" 12 $?
req '.settled = [] | .bp = "BP-009"'; expect "a process that is not validated" 5 $?
req ".settled = [] | .bp = \"BP-003\" | .raised = [\"When it ends\"] | .settled = [{id: \"T1\", by: \"code\", how: \"h\", source: \"docs/decisions.md\"}]"; expect "a validated process, named by the request" 0 $?
B post 7 "$W/m" contract; ok "waiting for the approval of contract.md, which no decision file asked" '[ "$(state)" = waiting ] && has "^mode: done$" && has "^approval: missing, for $K"'
say maint "Paths: yes"; ok "then to write" '[ "$(state)" = write ]'

# ---- 3. the design of the structural choices ----------------------------------------------------------
start 1; state > /dev/null
printf '## Need\nx\n\n## What must be true at the end\nyes\n\n## Constraints\nNone found.\n\n## Active decisions\nNone found.\n\n## Commit\n%s\n' "$(G rev-parse HEAD)" > "$W/b0.md"; { cat "$W/b0.md"; printf '\n## Choices\n- D1: when it ends\n- D2: where it is kept\n'; } > "$W/b1.md"
B design 7 "$W/m" "$W/b0.md"; expect "a design names its choices" 10 $?
B design 7 "$W/m" "$W/b1.md"; expect "one design, by the design skill's script" 0 $?
ok "structural, for this issue, in this run's directory" '[ "$(jq -r "\"\(.level) \(.issue)\"" "$W/m/design/state.json")" = "structural 7" ]'
B calls "$W/m"; ok "its calls are reported with the others, and bounded" 'has "Design: 0 of at most 6"'
B design 7 "$W/m" "$W/b1.md"; expect "not two" 12 $?
record() { say bot "$(printf 'Design record: %s\n\nLevel structural.\n\n## Decisions\n\n### D1. When it ends: signed\n\n- Decision: x\n\n### D2. Where it is kept: %s\n\n## Checks\n\nNone.\n' "$1" "$2")"; say bot $'Design record details\n\n### D9. Not one: signed'; }
record signed signed; URL="$(jq -r '.comments["7"][-2].html_url' "$GH_STUB")"
ok "resumed after the design: the record is found on the issue" '[ "$(state)" = write ] && has "^design: $URL, D1 signed, D2 signed" && ! has "D9"'
rm -rf "$W/m/design"; B design 7 "$W/m" "$W/b1.md"; expect "and not made again" 12 $?
req ".design = \"$URL\" | .settled = [{id: \"T1\", by: \"structural\", how: \"h\", source: \"D1\"}, {id: \"T2\", by: \"open\", how: \"h\"}]"; expect "a choice of the design that nothing takes up" 5 $?
ok "named" 'has "D2"'
req ".design = \"$URL\" | .settled = [{id: \"T1\", by: \"structural\", how: \"h\", source: \"D1\"}, {id: \"T2\", by: \"structural\", how: \"h\", source: \"D2\"}]"; expect "both taken up" 0 $?
ok "each with its record" 'grep -E "T1.*D1" "$R" | grep -qF "$URL"'
start 1; record partial open; URL="$(jq -r '.comments["7"][-2].html_url' "$GH_STUB")"; state > /dev/null
req ".design = \"$URL\" | .settled = [{id: \"T1\", by: \"structural\", how: \"h\", source: \"D1\"}, {id: \"T2\", by: \"structural\", how: \"h\", source: \"D2\"}]"; expect "a choice that nobody signed is not settled" 5 $?
req ".design = \"$URL\" | .settled = [{id: \"T1\", by: \"structural\", how: \"h\", source: \"D1\"}, {id: \"T2\", by: \"open\", how: \"h\", source: \"D2\"}]"; expect "it is an open point" 0 $?
start 1; record partial "maintainer (security)"; URL="$(jq -r '.comments["7"][-2].html_url' "$GH_STUB")"; state > /dev/null
req ".design = \"$URL\" | .settled = [{id: \"T1\", by: \"structural\", how: \"h\", source: \"D1\"}, {id: \"T2\", by: \"structural\", how: \"h\", source: \"D2\"}]"; expect "a choice that waits for him, without its question" 5 $?
req ".design = \"$URL\" | .questions = [$kq | .from = [\"D2\"]] | .settled = [{id: \"T1\", by: \"structural\", how: \"h\", source: \"D1\"}, {id: \"T2\", by: \"structural\", how: \"h\", source: \"D2\"}]"; expect "with its question" 0 $?
say stranger $'Design record: signed\n\n### D5. X: signed'; state > /dev/null; ok "a record of another login is none" '! has "D5"'

# ---- 4. a contract that cannot be written -------------------------------------------------------------
start 1; state > /dev/null; echo "BP003-AC-02 needs what BP003-R1 forbids: docs/bp/BP-003-invite/process.md." > "$W/why.md"
B blocked 7 "$W/m" "$W/why.md"; expect "a contradiction, reported" 0 $?
B post 7 "$W/m" blocked; expect "posted on the issue" 0 $?
ok "waiting: it is said, with its URL" '[ "$(state)" = waiting ] && has "^blocked: https"'
cp "$GH_STUB" "$W/blocked.json"; say stranger "Go on."; ok "still: another login" '[ "$(state)" = waiting ]'
say maint "Leave the second scenario out."; ok "his words settle it" '[ "$(state)" = write ] && has "^settled: https"'
cp "$W/blocked.json" "$GH_STUB"; echo "more" >> "$P/$F3/process.md"; G commit -qam fix; G push -q origin main
ok "so does a document that changed on main" '[ "$(state)" = write ]'
G reset -q --hard "$MAIN0"; G push -qf origin main

# ---- 5. the check, the review, the push --------------------------------------------------------------------
ready() { start 1; state > /dev/null; req; B post 7 "$W/m" contract; rm -rf "$1"; B mode 7 "$1"; }
CK="$HERE/check-contract.sh"; CC() { (cd "$P" && bash "$CK" "$1" "$W/tr.json") > "$W/log" 2>&1; }
jq -n '{questions: [{id: "T1", section: "§1", words: "The end is computed when it is read."}, {id: "T2", section: "§3", words: "How long it is kept.", open: true}], new: []}' > "$W/tr.json"
R1="$W/r1"; ready "$R1"; G switch -qc docs/bp-003-contract
ok "an interruption while it is written: to write, not on origin" '[ "$(state)" = write ] && has "not on origin"'
contract_doc > "$P/$K"
B review 7 "$R1" 1; expect "no review of an unchecked contract" 12 $?
CC "$R1"; expect "the check, on what mode wrote" 0 $?
B review 7 "$R1" 1; expect "the first cycle's inputs" 0 $?
I="$R1/contract-c1-codex.in"
ok "an input holds both documents, the contract, the decision file, his answers, the request, the trace and the check" \
  '(for t in "Only the owner invites" "**BP003-AC-02 — Two**" "The end is computed when it is read." "BP decisions: 1 question" "Q1 a" "BP contract: 0 questions" "BP contract trace: BP-003" "check: clean"; do grep -qF -- "$t" "$I" || { echo "  absent: $t"; exit 1; }; done)'
ok "it asks for what a contract must hold, and not for the rules of the business documents" 'tr "\n" " " < "$I" | grep -F "structural" | grep -F "race" | grep -qF "plan" && ! grep -qF "the model constrains the technology" "$I"'
ok "marked, with an empty identifiers file, for both" '[ -s "$I.markers" ] && [ -f "$R1/contract-c1-claude.ids" ] && [ ! -s "$R1/contract-c1-claude.ids" ] && [ -s "$R1/contract-c1-claude.in.markers" ]'
B review 7 "$R1" 1; expect "a cycle's inputs are built once" 12 $?
jq -n '{verdict: "block", blocking_findings: [{title: "no retry", detail: "d", location: null, basis: {kind: "requirement", reference: "x"}, priority: "P1", trigger: "t", consequence: "c", regression: false, recommendation: "say it", escalation: null}], verification_obligations: [], resolutions: [], non_blocking_findings: [], read_markers: [], summary: "s"}' > "$R1/contract-c1-claude.json"
B ran "$R1" 1 --model m1 --tokens 500 --seconds 5; B calls "$R1"; ok "the cost of a call of this review" 'has "review 1, Claude . m1 .* 500 . 5" && has "Review cycles: 1 of at most 2"'
printf '### C1\nSaid it.\n' > "$W/changes.md"; B review 7 "$R1" 2 "$R1/contract-c1-claude.json" invalid "$W/changes.md"; expect "the second cycle" 0 $?
B review 7 "$R1" 3 invalid invalid "$W/changes.md"; expect "no third" 12 $?
G add -A; G commit -qm contract
pushed() { git -C "$W/origin.git" rev-parse -q --verify refs/heads/docs/bp-003-contract > /dev/null; }
cp "$GH_STUB" "$W/ready.json"; say maint "Paths: no"; B push 7 "$R1"; expect "the paths refused since: no push" 12 $?; ok "nothing pushed" '! pushed'
cp "$W/ready.json" "$GH_STUB"; echo x > "$P/z.md"; G add -A; G commit -qm z; B push 7 "$R1"; expect "a path that the request does not name" 12 $?; ok "named" 'has "z.md"'; G reset -q --hard HEAD~1
sed -i 's/more//; $a more' "$P/$F3/process.md"; G commit -qam doc; B push 7 "$R1"; expect "a business document changed" 12 $?; ok "named" 'has "process.md"'; G reset -q --hard HEAD~1
sed -i 's/The store/A store/' "$P/$K"; G commit -qam c; B push 7 "$R1"; expect "a contract changed since its check" 12 $?
B push 7 "$R1" --unfinished; expect "work that is not finished is pushed as such" 0 $?
ok "resumed after it: on origin, no trace" '[ "$(state)" = write ] && has "^branch: docs/bp-003-contract, on origin" && ! has "^trace:"'
CC "$R1"; B push 7 "$R1"; expect "checked again: pushed" 0 $?
ok "the first line of the pull request, with the approval" 'has "^Changes protected paths .*$K.*Opened by #7, approved in the maintainer.s comment https"'
ok "what the short view lists: what stays open" 'has "T2"'
B post 7 "$R1" trace; expect "the trace posted" 0 $?
ok "resumed after it: to write, its trace of the branch's contract" '[ "$(state)" = write ] && has "^trace: https.*, of the branch"'

# ---- 6. the pull request, revise, validated -----------------------------------------------------------------
pr() { db --arg s "$1" --argjson m "$2" --arg r "${3:-o/r}" '.pulls = [.pulls[] | select(.number == 50)] + [{number: 60, html_url: "https://github.invalid/pull/60", state: $s, merged_at: $m, user: {login: "bot"}, head: {ref: "docs/bp-003-contract", repo: {full_name: $r}}}]'; }
pr open null someone/fork; ok "a fork's pull request is not this one" '[ "$(state)" = write ]'
pr open null; ok "waiting: the pull request is open, nothing asked" '[ "$(state)" = waiting ] && has "pull/60"'
say maint "Say who erases it." 60; ok "revise: he asked for a change" '[ "$(state)" = revise ] && has "^request on it: .*Say who erases it"'
R2="$W/r2"; B mode 7 "$R2"; sed -i 's/^- How long it is kept\./&\n- Who erases it./' "$P/$K"; CC "$R2"; expect "a contract whose pull request is open keeps its day" 0 $?
B review 7 "$R2" 1; expect "revise: one cycle" 0 $?; ok "what he asked is in its input" 'grep -qF "Say who erases it." "$R2/contract-c1-claude.in"'
B review 7 "$R2" 2 invalid invalid "$W/changes.md"; expect "revise: no second" 12 $?
echo done > "$W/reply.md"; B revised 7 "$R2" "$W/reply.md"; expect "the reply" 0 $?; ok "waiting: what he asked is taken" '[ "$(state)" = waiting ]'
G checkout -q -- .; pr closed null; ok "closed without merge: to write, and it says so" '[ "$(state)" = write ] && has "closed without merge"'
G switch -q main; G merge -q --ff-only docs/bp-003-contract; G push -q origin main; pr closed '"2026-02-04"'
ok "validated on main" '[ "$(state)" = validated ] && has "^next: .*breakdown" && ! has "^next: the software contract"'
B push 7 "$W/m"; expect "nothing is pushed any more" 12 $?
start 1; ok "a contract that exists, validated, without a request: nothing to do" '[ "$(state)" = validated ]'

# ---- 7. a change to a process whose contract exists --------------------------------------------------------
echo "A new rule." >> "$P/$F3/process.md"; G commit -qam change; G push -q origin main; start 1 change
ok "its documents changed after it: the contract is to be changed" '[ "$(state)" = write ] && has "^contract of: BP-003, $K, on main: change it, never write it anew"'
req; B post 7 "$W/m" contract; ok "a request posted, the contract of main is not the end of it" '[ "$(state)" = write ]'
R3="$W/r3"; B mode 7 "$R3"; sed -i 's/The clock/The injected clock/' "$P/$K"; CC "$R3"; B review 7 "$R3" 1; expect "its review" 0 $?
ok "the reviewers get the whole contract, and what changes in it" 'grep -qF "+| BP003-AC-02 | The injected clock" "$R3/contract-c1-codex.in" && grep -qxF "| BP003-AC-01 | The store | Integration |" <(sed "s/A store/The store/" "$R3/contract-c1-codex.in")'
sed -i '/BP003-AC-02 |/d' "$P/$K"; CC "$R3"; expect "a scenario that the change loses" 8 $?
G checkout -q -- .; sed -i 's/^status: validated/status: draft/' "$P/$K"; G commit -qam draft; G push -q origin main; start 1
ok "a contract left as a draft on main is still to be written" '[ "$(state)" = write ] && has "never write it anew"'

echo "== $pass passed, $fail failed"
[ "$fail" -eq 0 ]
