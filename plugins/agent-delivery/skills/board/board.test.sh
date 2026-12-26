#!/usr/bin/env bash
# Tests the production board: the rules of board.jq on saved snapshots, then board.sh against a stand-in for gh
# that answers GET alone, a repository on disk standing for the remote. No network, no token.
#
#   bash plugins/agent-delivery/skills/board/board.test.sh   # from the repository root
set -u
HERE="$(cd "$(dirname "$(realpath "$0")")" && pwd)"
W="$(mktemp -d)"; trap 'rm -rf "$W"' EXIT
pass=0; fail=0
expect() { if [ "$2" = "$3" ]; then echo "PASS $1"; pass=$((pass+1)); else printf 'FAIL %s\n  expected: %q\n  got:      %q\n' "$1" "$2" "$3"; fail=$((fail+1)); fi; }
holds() { case "$3" in *"$2"*) echo "PASS $1"; pass=$((pass+1)) ;; *) printf 'FAIL %s\n  not found: %q\n  in: %s\n' "$1" "$2" "$3"; fail=$((fail+1)) ;; esac; }

BODY='## Goal\n\nx\n\n## Done when\n\ny\n'
base() { # a snapshot with the profile's board and Business Processes
  jq -n '{repository: "o/r", default: "main", head: "abcdef1234", stale: [], designs: {}, issues: [], pulls: [], blockers: {}, documents: [], main: [], attempts: {},
    profile: {business_process: {directory: "bp"}, board: {feature: "story", priorities: ["p0", "p1"], by_hand: "hand", headings: ["Goal", "Done when"]}}}'
}
issue() { # <n> <title> <labels JSON> [<sub total> <sub closed> [<parent>]]
  jq -n --argjson n "$1" --arg t "$2" --argjson l "$3" --argjson st "${4:-0}" --argjson sc "${5:-0}" --arg p "${6:-}" --arg b "$(printf "$BODY")" \
    '{number: $n, title: $t, body: $b, labels: ($l | map({name: .})), type: null, issue_field_values: [], sub_issues_summary: {total: $st, completed: $sc},
      parent_issue_url: (if $p == "" then null else "https://api.invalid/repos/o/r/issues/\($p)" end)}'
}
place() { # <jq edit of the base> [<jq args>...]: "station|group|next" of each row
  local e="$1"; shift
  base | jq "$@" "$e" > "$W/s.json"
  bash "$HERE/board.sh" render --json "$W/s.json" | jq -r '.rows[] | "\(.station)|\(.group)|\(.next)"'
}
one() { place '.issues = [$i] | .attempts = {"5": {total: 0, limit: 3, last: null}} | .designs = {"5": $d}' --argjson i "$1" --argjson d "$(state "${2:-.}")"; }
state() { jq -nc '{mode: "explore", contract: null, stuck: false, unanswered: [], missing: [], pull: null, processes: []}' | jq -c "$1"; }

# 1. Issues
expect "ready issue" "06 Engineering|ready|/agent-delivery:fix-issue 5" "$(one "$(issue 5 Fix '["p1"]')")"
expect "feature without documents" "04 Design|ready|/agent-delivery:design-bp 5" "$(one "$(issue 5 Invite '["story"]')")"
expect "feature under a parent is work, not a design" "06 Engineering|ready|/agent-delivery:fix-issue 5" "$(one "$(issue 5 Invite '["story"]' 0 0 2)")"
expect "feature with an open sub-issue still stands at its design" "04 Design|ready|/agent-delivery:design-bp 5" "$(one "$(issue 5 Record '["story"]' 2 1)")"
expect "no Business Process in the product: no design station" "06 Engineering|ready|/agent-delivery:fix-issue 5" \
  "$(place 'del(.profile.business_process) | .issues = [$i] | .attempts = {"5": {total: 0, limit: 3, last: null}}' --argjson i "$(issue 5 Invite '["story"]')")"
expect "container" "06 Engineering|container|nothing: its sub-issues carry the work" "$(one "$(issue 5 Group '[]' 4 1)")"
expect "every sub-issue closed" "09 Validation|yours|check its proof, then close it" "$(one "$(issue 5 Group '[]' 4 4)")"
expect "by hand" "06 Engineering|yours|do what its Scope says" "$(one "$(issue 5 Console '["hand"]')")"
expect "a heading is missing" "05 Planning|yours|complete the issue" "$(one "$(issue 5 Bare '[]' | jq '.body = "## Goal\nx"')")"
expect "a heading with a carriage return counts" "06 Engineering|ready|/agent-delivery:fix-issue 5" "$(one "$(issue 5 Crlf '[]' | jq '.body = "## Goal\r\nx\r\n## Done when\r\ny"')")"
expect "a body that is null" "05 Planning|yours|complete the issue" "$(one "$(issue 5 Bare '[]' | jq '.body = null')")"
expect "blocked" "06 Engineering|blocked|nothing yet" "$(place '.issues = [$i] | .blockers = {"5": [{ref: "#4", state: "open"}]}' --argjson i "$(issue 5 Fix '[]')")"
expect "a closed blocker holds nothing back" "06 Engineering|ready|/agent-delivery:fix-issue 5" \
  "$(place '.issues = [$i] | .blockers = {"5": [{ref: "#4", state: "closed"}]} | .attempts = {"5": {total: 0, limit: 3, last: null}}' --argjson i "$(issue 5 Fix '[]')")"
expect "blocked through its parent" "06 Engineering|blocked|nothing yet" "$(place '.issues = [$i] | .blockers = {"2": [{ref: "#4", state: "open"}]}' --argjson i "$(issue 5 Fix '[]' 0 0 2)")"
expect "attempts used up" '06 Engineering|yours|settle the cause, then comment "Run attempts granted: <n>"' \
  "$(place '.issues = [$i] | .attempts = {"5": {total: 3, limit: 3, last: "review"}}' --argjson i "$(issue 5 Fix '[]')")"
expect "attempts not read: never said ready" "06 Engineering|unknown|run the board again" "$(place '.issues = [$i]' --argjson i "$(issue 5 Fix '[]')")"

expect "by hand comes before a design" "04 Design|yours|do what its Scope says" "$(one "$(issue 5 Invite '["story", "hand"]')")"
sub() { issue 5 Fix '[]' | jq --arg p "$1" '.parent_issue_url = "https://api.invalid/repos/\($p)"'; }
expect "a parent elsewhere: its blockers, not those of the local issue of that number" "06 Engineering|blocked|nothing yet" \
  "$(place '.issues = [$i] | .blockers = {"x/y#2": [{ref: "x/y#1", state: "open"}]}' --argjson i "$(sub x/y/issues/2)")"
expect "a parent elsewhere: the local issue of that number holds nothing back" "06 Engineering|ready|/agent-delivery:fix-issue 5" \
  "$(place '.issues = [$i] | .blockers = {"2": [{ref: "#4", state: "open"}], "x/y#2": []} | .attempts = {"5": {total: 0, limit: 3, last: null}}' --argjson i "$(sub x/y/issues/2)")"
expect "a parent elsewhere that cannot be read" "06 Engineering|unknown|look at x/y#2" "$(place '.issues = [$i] | .blockers = {"x/y#2": null}' --argjson i "$(sub x/y/issues/2)")"

# 2. A feature: what its title names, else what design-bp's script says
feat() { one "$(issue 5 Invite '["story"]' "${2:-0}" "${3:-0}")" "$1"; }
D="/agent-delivery:design-bp 5"
expect "design: not read, never said ready" "04 Design|unknown|run the board again" "$(place '.issues = [$i]' --argjson i "$(issue 5 Invite '["story"]')")"
expect "design: documents to write" "04 Design|ready|$D" "$(feat '.mode = "write"')"
expect "design: a question waits" "04 Design|yours|answer: u1" "$(feat '.mode = "waiting" | .unanswered = ["u1", "u2"]')"
expect "design: its pull request waits, though it says Refs" "04 Design|yours|read and merge p1" "$(feat '.mode = "waiting" | .pull = "p1"')"
expect "design: contested split, orphan or open question" "04 Design|yours|$D" "$(feat '.stuck = true')"
expect "design: several processes name the issue" "04 Design|yours|say which one it is about" "$(feat '.processes = ["BP-001", "BP-003"]')"
C='.mode = "done" | .contract = {state: "write", id: "BP-001", unanswered: [], missing: [], pull: null}'
expect "contract: to write" "04 Design|ready|$D" "$(feat "$C")"
expect "contract: a path to approve" "04 Design|yours|approve these paths on the issue" "$(feat "$C | .contract.state = \"waiting\" | .contract.missing = [\"a.md\"]")"
expect "contract: its pull request waits" "04 Design|yours|read and merge p2" "$(feat "$C | .contract.state = \"waiting\" | .contract.pull = \"p2\"")"
expect "contract validated: to derive" "05 Planning|ready|/deliver-bp BP-001" "$(feat "$C | .contract.state = \"validated\"")"
expect "contract validated and derived: a container" "06 Engineering|container|nothing: its sub-issues carry the work" "$(feat "$C | .contract.state = \"validated\"" 3 1)"
docs() { jq -nc --arg p "$1" '[["process", $p], ["acceptance", "validated"], ["contract", "validated"]] | map({bp: "BP-001", file: "\(.[0]).md", issue: 7, status: .[1]})'; }
titled() { place '.issues = [$i] | .documents = $d | .designs = {"5": {mode: "write"}} | '"${3:-.}" --argjson i "$1" --argjson d "$2"; }
I="$(issue 5 "Implement BP-001" '["story"]')"
expect "title: its three documents are validated" "05 Planning|ready|/deliver-bp BP-001" "$(titled "$I" "$(docs validated)")"
expect "title: one of the three is a draft" "04 Design|ready|$D" "$(titled "$I" "$(docs draft)")"
expect "title: one of the three is missing" "04 Design|ready|$D" "$(titled "$I" "$(docs validated | jq -c '.[1:]')")"
expect "title: the process changed after its contract" "04 Design|ready|$D" "$(titled "$I" "$(docs validated)" '.stale = ["BP-001"]')"
expect "title: a blocker comes before the breakdown" "05 Planning|blocked|nothing yet" "$(titled "$I" "$(docs validated)" '.blockers = {"5": [{ref: "#4", state: "open"}]}')"
expect "title: derived already" "06 Engineering|container|nothing: its sub-issues carry the work" "$(titled "$(issue 5 "Implement BP-001" '["story"]' 3 1)" "$(docs validated)")"

# 3. Pull requests and main
pr() { jq -nc --argjson d "$1" --argjson c "$2" --arg b "${3:-main}" '{number: 8, title: "feat: x", body: "Closes #5", draft: $d, base: $b, labels: [], checks: $c}'; }
ck() { echo "{\"total\": $1, \"open\": $2, \"failed\": $3}"; }
pull() { place '.issues = [$i] | .pulls = [$p] | .attempts = {"5": {total: 0, limit: 3, last: null}}' --argjson i "$(issue 5 Fix '[]')" --argjson p "$1"; }
expect "green: to merge, and its issue is not listed twice" "07 Quality|yours|read, approve and merge" "$(pull "$(pr false "$(ck 4 0 0)")")"
expect "a failed check waits for the maintainer: the run has ended" "07 Quality|yours|read the failure: run the check again, or open an issue for the correction" "$(pull "$(pr false "$(ck 4 1 1)")")"
expect "a check or a suite still running" "07 Quality|moving|wait" "$(pull "$(pr false "$(ck 4 1 0)")")"
expect "no check is not green" "07 Quality|yours|look at it" "$(pull "$(pr false "$(ck 0 0 0)")")"
expect "checks that cannot be read" "07 Quality|unknown|look at them on the pull request" "$(pull "$(pr false null)")"
expect "draft" "07 Quality|yours|read its first lines, then decide" "$(pull "$(pr true null)")"
expect "a pull request into another branch closes nothing: the issue stays" $'06 Engineering|ready|/agent-delivery:fix-issue 5\n07 Quality|yours|read, approve and merge' "$(pull "$(pr false "$(ck 4 0 0)" release)")"
expect "main is red, first of all" "08 Delivery|yours|open u" "$(place '.issues = [$i] | .main = [{name: "Deliver", conclusion: "failure", url: "u"}] | .attempts = {"5": {total: 0, limit: 3, last: null}}' --argjson i "$(issue 5 Fix '["p0"]')" | head -n 1)"
expect "workflows that cannot be read" "08 Delivery|unknown|look at the Actions page" "$(place '.main = null')"

# 4. Order, and native types and fields
order="$(base | jq --argjson a "$(issue 1 A '[]')" --argjson b "$(issue 2 B '["p1"]')" --argjson c "$(issue 3 C '[]' | jq '.issue_field_values = [{single_select_option: {name: "p0"}}]')" \
  '.issues = [$a, $b, $c] | .attempts = {"1": {total: 0, limit: 3}, "2": {total: 0, limit: 3}, "3": {total: 0, limit: 3}}' > "$W/s.json"; bash "$HERE/board.sh" render --json "$W/s.json" | jq -c '[.rows[].number]')"
expect "the most urgent first, a field's value counted" "[3,2,1]" "$order"
expect "a type is a mark" "04 Design|ready|/agent-delivery:design-bp 5" "$(one "$(issue 5 Invite '[]' | jq '.type = {name: "story"}')")"
expect "without the board key: listed, not ranked" "06 Engineering|ready|/agent-delivery:fix-issue 5" \
  "$(place 'del(.profile.board) | .issues = [$i] | .attempts = {"5": {total: 0, limit: 3, last: null}}' --argjson i "$(issue 5 Invite '["story"]')")"

# 5. board.sh itself: gh answers GET from files; anything else is logged and refused
mkdir -p "$W/bin" "$W/api"
cat > "$W/bin/gh" <<'G'
#!/usr/bin/env bash
echo "$(git rev-parse --show-toplevel) $*" >> "$GH_LOG"
slurp=0; q=""; path=""; shift
while [ $# -gt 0 ]; do case "$1" in --method) [ "$2" = GET ] || exit 1; shift 2 ;; --paginate) shift ;; --slurp) slurp=1; shift ;; --jq) q="$2"; shift 2 ;; -*) exit 1 ;; *) path="$1"; shift ;; esac; done
f="$GH_DIR/$(sed -E 's/\?.*//; s#/#_#g' <<< "$path").json"
[ -f "$f" ] || { echo "gh: HTTP 404: $path" >&2; exit 1; }
if [ "$slurp" = 1 ]; then jq '[.]' "$f"; elif [ -n "$q" ]; then jq -r "$q" "$f"; else cat "$f"; fi
G
chmod +x "$W/bin/gh"
export GH_DIR="$W/api" GH_LOG="$W/gh.log"; : > "$GH_LOG"
git init -q -b main "$W/p"; mkdir -p "$W/p/.claude" "$W/p/bp/BP-001-invite"
cat > "$W/p/.claude/agent-profile.json" <<'J'
{"schema": "agent-profile/1", "repository": "o/r", "logins": {"agent": "a", "maintainer": "m"}, "decisions_index": "d.md",
 "issues": {"convention": "c.md", "classification": "labels", "labels": []}, "protected_paths": [{"class": 6, "patterns": ["x"]}],
 "verification": [{"paths": ["**"], "commands": ["true"]}],
 "run_bounds": {"attempts_per_issue": 2, "main_moved_free_stops_per_issue": 2, "minutes_per_run": 9, "minutes_per_codex_review": 9},
 "business_process": {"directory": "bp", "domain": "dom", "situations": ["s"], "forbidden_terms": []},
 "board": {"feature": "story", "priorities": ["p0"], "headings": ["Goal"]}}
J
for f in process acceptance contract; do printf -- '---\nid: BP-001\nstatus: validated\nissue: 3\n---\n' > "$W/p/bp/BP-001-invite/$f.md"; done
git -C "$W/p" add -A; git -C "$W/p" -c user.name=t -c user.email=t@t commit -qm x; git clone -q --bare "$W/p" "$W/origin.git"; git -C "$W/p" remote add origin "$W/origin.git"
# The default branch goes on, and the checkout does not know it: the process of BP-002 changes after its contract.
git clone -q "$W/origin.git" "$W/other"; O() { git -C "$W/other" -c user.name=t -c user.email=t@t "$@"; }
mkdir "$W/other/bp/BP-002-join"; for f in process acceptance contract; do printf -- '---\nstatus: validated\n---\n' > "$W/other/bp/BP-002-join/$f.md"; done
O add -A; O commit -qm two; echo more >> "$W/other/bp/BP-002-join/process.md"; O commit -qam three; O push -q origin main
H="$(O rev-parse HEAD)"; BEFORE="$(git -C "$W/p" for-each-ref; ls -a "$W/p/.git")"
put() { cat > "$W/api/$(sed 's#/#_#g' <<< "$1").json"; }
echo '{"default_branch": "main"}' | put repos/o/r
jq -n --arg h "$H" '{sha: $h}' | put repos/o/r/commits/main
{ issue 3 Invite '["story"]'; issue 4 Fix '["p0"]'; issue 5 Later '[]' | jq '.issue_dependencies_summary = {blocked_by: 1}'; issue 6 Tired '[]'; issue 8 PR '[]' | jq '.pull_request = {}'; issue 9 "Implement BP-002" '["story"]'; issue 10 Far '[]' | jq '.parent_issue_url = "https://api.invalid/repos/x/y/issues/2"'; } | jq -s . | put repos/o/r/issues
jq -n '[{number: 8, title: "PR", body: "x", draft: false, labels: [], base: {ref: "main"}, head: {sha: "s8"}}]' | put repos/o/r/pulls
echo '{"check_runs": [{"status": "completed", "conclusion": "skipped"}]}' | put repos/o/r/commits/s8/check-runs
suites() { echo "{\"check_suites\": [{\"status\": \"queued\", \"latest_check_runs_count\": 0}, {\"status\": \"$1\", \"latest_check_runs_count\": 1}]}" | put repos/o/r/commits/s8/check-suites; }
suites completed
issue 3 Invite '["story"]' | jq '.user = {login: "m"} | .html_url = "u3"' | put repos/o/r/issues/3; echo '[]' | put repos/o/r/issues/3/comments
echo '[{"number": 1, "state": "open", "repository_url": "https://api.invalid/repos/o/other"}]' | put repos/o/r/issues/5/dependencies/blocked_by
echo '{"workflow_runs": [{"workflow_id": 1, "run_number": 1, "name": "CI", "status": "completed", "conclusion": "failure", "html_url": "u1"}, {"workflow_id": 1, "run_number": 2, "name": "CI", "status": "completed", "conclusion": "success", "html_url": "u2"}]}' | put repos/o/r/actions/runs
for n in 4 6; do echo '[]' | put "repos/o/r/issues/$n/timeline"; done
echo '[]' | put repos/o/r/issues/4/comments
echo '[{"user": {"login": "a"}, "body": "Run stopped: failure"}, {"user": {"login": "a"}, "body": "Run stopped: review\nmore"}]' | put repos/o/r/issues/6/comments
board() { ( cd "$W/p" && PATH="$W/bin:$PATH" bash "$HERE/board.sh" "$@" 2>&1; echo "exit $?" ); }
out="$(board --json | sed '$d')"
expect "collected: each item at its place" \
  '["#3 05 Planning ready","#4 06 Engineering ready","#5 06 Engineering blocked","#6 06 Engineering yours","#8 07 Quality yours","#9 04 Design ready","#10 06 Engineering unknown"]' \
  "$(jq -c '.rows | sort_by(.number) | map("#\(.number) \(.station) \(.group)")' <<< "$out")"
expect "collected: a blocker of another repository is named whole" "waits for o/other#1" "$(jq -r '.rows[] | select(.number == 5) | .why' <<< "$out")"
expect "collected: the last stop is told" "2 attempts out of 2, last stop: review" "$(jq -r '.rows[] | select(.number == 6) | .why' <<< "$out")"
expect "a workflow that a later run repaired is not red" "0" "$(jq '[.rows[] | select(.kind == "main")] | length' <<< "$out")"
holds "text: what waits comes first" $'Waits for you (2)\n' "$(board)"
holds "item: why, and the next command" $'station: 05 Planning\ngroup: ready' "$(board item 3)"
expect "item: not open" $'board: #77 is not an open item\nexit 4' "$(board item 77)"
expect "only GET was asked of GitHub" "0" "$(grep -cE -- '(-X|--method) *[^G ]|--input| -[fF] |-field' "$GH_LOG")"
expect "nothing changed in the checkout, FETCH_HEAD included" "$BEFORE" "$(git -C "$W/p" for-each-ref; ls -a "$W/p/.git")"
: > "$GH_LOG"; (cd "$W" && PATH="$W/bin:$PATH" bash "$HERE/board.sh" "$W/p" > "$W/away" 2>&1); expect "from elsewhere: it works" 0 $?
expect "from elsewhere: gh runs in the checkout, or in the board's own copy" "" "$(cut -d' ' -f1 "$GH_LOG" | sort -u | grep -vxF "$(realpath "$W/p")" | grep -v '/git$')"
suites in_progress; expect "a suite that has not ended, all its check runs done" "moving" "$(board --json | sed '$d' | jq -r '.rows[] | select(.number == 8) | .group')"; suites completed
mv "$W/api/repos_o_r_commits_s8_check-runs.json" "$W/api/repos_o_r_actions_runs.json" "$W/"
expect "without the permission on checks and workflows: the rest is there, those are unknown" '["main","#8"] 8' \
  "$(board --json | sed '$d' | jq -r '([.rows[] | select(.group == "unknown" and .number != 10) | if .number then "#\(.number)" else "main" end] | tojson) + " \(.rows | length)"')"
mv "$W/repos_o_r_commits_s8_check-runs.json" "$W/repos_o_r_actions_runs.json" "$W/api/"
rm "$W/api/repos_o_r_issues_4_comments.json"
expect "an issue whose comments cannot be read is not called ready" "unknown" "$(board --json | sed '1{/^gh:/d}; $d' | jq -r '.rows[] | select(.number == 4) | .group')"
rm "$W/api/repos_o_r_pulls.json"
holds "a listing that cannot be read ends the board" "exit 2" "$(board)"
jq 'del(.repository)' "$W/p/.claude/agent-profile.json" > "$W/x" && cp "$W/x" "$W/p/.claude/agent-profile.json"
holds "an invalid profile is refused" "exit 3" "$(board)"
holds "usage" "exit 2" "$(board item)"

echo "== $pass passed, $fail failed"
[ "$fail" -eq 0 ]
