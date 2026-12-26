#!/usr/bin/env bash
# Tests the production board: the rules of board.jq on saved snapshots, then board.sh against a stand-in for gh
# that answers GET alone, in two products marked in two ways. No network, no token.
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
  jq -n '{repository: "o/r", head: "abcdef1234", issues: [], pulls: [], blockers: {}, documents: [], main: [], attempts: {},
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
one() { place '.issues = [$i] | .attempts = {"5": {total: 0, limit: 3, last: null}}' --argjson i "$1"; }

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

# 2. A feature and its documents
docs() { jq -nc --arg c "$1" '[{bp: "BP-001", file: "process.md", issue: 5, status: "validated"}, {bp: "BP-001", file: "contract.md", issue: 5, status: $c}]'; }
with() { place '.issues = [$i] | .documents = $d' --argjson i "$1" --argjson d "$2"; }
expect "contract not validated: still its design" "04 Design|ready|/agent-delivery:design-bp 5" "$(with "$(issue 5 Invite '["story"]')" "$(docs draft)")"
expect "validated, tied by the documents' header" "05 Planning|ready|/deliver-bp BP-001" "$(with "$(issue 5 Invite '["story"]')" "$(docs validated)")"
expect "validated, tied by the title" "05 Planning|ready|/deliver-bp BP-001" "$(with "$(issue 9 "Implement BP-001 (invite)" '["story"]')" "$(docs validated)")"
expect "validated and derived: a container" "06 Engineering|container|nothing: its sub-issues carry the work" "$(with "$(issue 9 "Implement BP-001" '["story"]' 3 1)" "$(docs validated)")"

# 3. Pull requests and main
pr() { jq -nc --argjson d "$1" --argjson f "$2" --argjson p "$3" --argjson ok "$4" '{number: 8, title: "feat: x", body: "Closes #5", draft: $d, labels: [], checks: {failed: $f, pending: $p, passed: $ok}}'; }
pull() { place '.issues = [$i] | .pulls = [$p]' --argjson i "$(issue 5 Fix '[]')" --argjson p "$1"; }
expect "green: to merge, and its issue is not listed twice" "07 Quality|yours|read, approve and merge" "$(pull "$(pr false 0 0 4)")"
expect "a failed check is not the maintainer's" "07 Quality|moving|the run that opened it corrects it" "$(pull "$(pr false 1 0 4)")"
expect "a running check" "07 Quality|moving|wait" "$(pull "$(pr false 0 2 4)")"
expect "no check yet is not green" "07 Quality|moving|wait" "$(pull "$(pr false 0 0 0)")"
expect "draft" "07 Quality|yours|read its first lines, then decide" "$(pull "$(pr true 0 0 4)")"
expect "main is red, first of all" "08 Delivery|yours|open u" "$(place '.issues = [$i] | .main = [{name: "Deliver", conclusion: "failure", url: "u"}] | .attempts = {"5": {total: 0, limit: 3, last: null}}' --argjson i "$(issue 5 Fix '["p0"]')" | head -n 1)"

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
echo "$*" >> "$GH_LOG"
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
git -C "$W/p" add -A; git -C "$W/p" -c user.name=t -c user.email=t@t commit -qm x; H="$(git -C "$W/p" rev-parse HEAD)"
put() { cat > "$W/api/$(sed 's#/#_#g' <<< "$1").json"; }
echo '{"default_branch": "main"}' | put repos/o/r
jq -n --arg h "$H" '{sha: $h}' | put repos/o/r/commits/main
{ issue 3 Invite '["story"]'; issue 4 Fix '["p0"]'; issue 5 Later '[]' | jq '.issue_dependencies_summary = {blocked_by: 1}'; issue 6 Tired '[]'; issue 8 PR '[]' | jq '.pull_request = {}'; } | jq -s . | put repos/o/r/issues
jq -n '[{number: 8, title: "PR", body: "x", draft: false, labels: [], head: {sha: "s8"}}]' | put repos/o/r/pulls
echo '{"check_runs": [{"status": "completed", "conclusion": "success"}]}' | put repos/o/r/commits/s8/check-runs
echo '[{"number": 1, "state": "open", "repository_url": "https://api.invalid/repos/o/other"}]' | put repos/o/r/issues/5/dependencies/blocked_by
echo '{"workflow_runs": [{"workflow_id": 1, "run_number": 1, "name": "CI", "status": "completed", "conclusion": "failure", "html_url": "u1"}, {"workflow_id": 1, "run_number": 2, "name": "CI", "status": "completed", "conclusion": "success", "html_url": "u2"}]}' | put repos/o/r/actions/runs
for n in 4 6; do echo '[]' | put "repos/o/r/issues/$n/timeline"; done
echo '[]' | put repos/o/r/issues/4/comments
echo '[{"user": {"login": "a"}, "body": "Run stopped: failure"}, {"user": {"login": "a"}, "body": "Run stopped: review\nmore"}]' | put repos/o/r/issues/6/comments
board() { ( cd "$W/p" && PATH="$W/bin:$PATH" bash "$HERE/board.sh" "$@" 2>&1; echo "exit $?" ); }
out="$(board --json | sed '$d')"
expect "collected: each item at its place" \
  '["#3 05 Planning ready","#4 06 Engineering ready","#5 06 Engineering blocked","#6 06 Engineering yours","#8 07 Quality yours"]' \
  "$(jq -c '[.rows[] | "#\(.number) \(.station) \(.group)"] | sort' <<< "$out")"
expect "collected: a blocker of another repository is named whole" "waits for o/other#1" "$(jq -r '.rows[] | select(.number == 5) | .why' <<< "$out")"
expect "collected: the last stop is told" "2 attempts out of 2, last stop: review" "$(jq -r '.rows[] | select(.number == 6) | .why' <<< "$out")"
expect "a workflow that a later run repaired is not red" "0" "$(jq '[.rows[] | select(.kind == "main")] | length' <<< "$out")"
holds "text: what waits comes first" $'Waits for you (2)\n' "$(board)"
holds "item: why, and the next command" $'station: 05 Planning\ngroup: ready' "$(board item 3)"
expect "item: not open" $'board: #77 is not an open item\nexit 4' "$(board item 77)"
expect "only GET was asked of GitHub" "0" "$(grep -vc -- '--method GET' "$GH_LOG")"
rm "$W/api/repos_o_r_issues_4_comments.json"
expect "an issue whose comments cannot be read is not called ready" "unknown" "$(board --json | sed '1{/^gh:/d}; $d' | jq -r '.rows[] | select(.number == 4) | .group')"
rm "$W/api/repos_o_r_pulls.json"
holds "a listing that cannot be read ends the board" "exit 2" "$(board)"
jq 'del(.repository)' "$W/p/.claude/agent-profile.json" > "$W/x" && cp "$W/x" "$W/p/.claude/agent-profile.json"
holds "an invalid profile is refused" "exit 3" "$(board)"
holds "usage" "exit 2" "$(board item)"

echo "== $pass passed, $fail failed"
[ "$fail" -eq 0 ]
