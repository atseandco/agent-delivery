#!/usr/bin/env bash
# Tests of the step that says whether the foundations are enough for a feature (atseandco/agent-delivery#52): foundations.sh, its
# record on the issue, the links it sets, and what `bp.sh mode` says of it. The fixtures are those of fixtures.sh.
# Nothing reaches GitHub, and no model is called.
#
#   bash plugins/agent-delivery/skills/design-bp/foundations.test.sh      # from the repository root
set -u
HERE="$(cd "$(dirname "$(realpath "$0")")" && pwd)"
S="$HERE/bp.sh"
. "$HERE/fixtures.sh"
says() { grep -qF -- "$1" "$W/log"; }
F="$W/f.json"
lacks() { foundations '.answer = "missing" | .missing = [{kind: "storage", what: "a place for photographs", paths: ["docs/domain/access.md"], why: "it holds text only", issue: 12, decision: null}] | .not_needed |= map(select(.kind != "storage"))' | jq "${1:-.}"; }
gap() { rm -rf "$W/g"; lacks "${1:-.}" > "$F"; B foundations 7 "$W/g" "$F"; }
posted() { jq '.comments["7"] | length' "$GH_STUB"; }
twelve() { db '.issues["12"] = {id: 12000, number: 12, title: "Store photographs", body: "", state: "open", html_url: "https://github.invalid/issues/12", user: {login: "maint"}, labels: [], blocked_by: []} | .comments["12"] = []'; }
start() { reset; twelve; }

# ---- 1. what exists is enough: nothing is asked, posted nor sent to a model -----------------------
start; cp "$GH_STUB" "$W/before.json"
foundations > "$F"; B foundations 7 "$W/e" "$F"; expect "enough" 0 $?
ok "  it says so, with the paths" 'says "foundations: enough" && says "docs/domain/access.md"'
ok "  nothing is written on GitHub, and no model is called" 'cmp -s "$GH_STUB" "$W/before.json" && [ "$(calls)" = 0 ]'
ok "  nothing waits" '[ "$(mode)" = explore ] && ! grep -q "^foundation" "$W/log"'
B post 7 "$W/e" foundations; expect "  and there is nothing to post" 12 $?
B split 7 "$W/none" "$W/one.md"; expect "no split before this step" 12 $?; ok "  named" 'says "bp.sh foundations"'
B split 7 "$W/e" "$W/one.md"; expect "the split follows it, in the same directory" 0 $?

# ---- 2. the form: a claim without a path is refused -------------------------------------------------
bad() { # name, filter, text named [, the base]
  "${4:-foundations}" "$2" > "$F"; rm -rf "$W/b"; B foundations 7 "$W/b" "$F"; expect "refused: $1" 5 $?; ok "  named" 'says "'"$3"'"'; }
bad "an answer that is neither of the two" '.answer = "perhaps"' "answer"
bad "enough, with nothing that shows it" '.stands_on = [] | .not_needed += [{kind: "security", why: "w"}]' "stands_on"
bad "a claim without a path" '.stands_on[0].paths = []' "stands_on 1"
bad "a path that main does not hold" '.stands_on[0].paths += ["docs/domain/nowhere.md"]' "docs/domain/nowhere.md"
bad "the whole repository as a path" '.stands_on[0].paths = ["."]' "stands_on 1"
bad "a path of this machine" '.stands_on[0].paths = ["/etc/hosts"]' "/etc/hosts"
bad "a path out of the repository" '.stands_on[0].paths = ["../x"]' "../x"
bad "an unknown kind" '.stands_on[0].kind = "business rule"' "business rule"
bad "a kind that nobody looked at" '.not_needed |= map(select(.kind != "quota"))' "quota"
bad "a kind both needed and not" '.not_needed += [{kind: "security", why: "w"}]' "security"
bad "a kind left out without why" '.not_needed[0].why = ""' "not_needed 1"
bad "an extension that does not say why reuse does not do" '.stands_on[0].use = "extend"' "reuse"
bad "neither reused nor extended" '.stands_on[0].use = "new"' "use"
bad "enough, with something missing" '.answer = "enough"' "missing" lacks
bad "missing, without a line" '.answer = "missing"' "missing"
bad "a missing line without a path" '.missing[0].paths = []' "missing 1" lacks
bad "a missing line with a path that main does not hold" '.missing[0].paths = ["src/photos"]' "src/photos" lacks
bad "a missing line that does not say why what exists does not do" '.missing[0].why = " "' "missing 1" lacks
bad "a missing line that names neither a decision nor an issue" '.missing[0].issue = null' "missing 1" lacks
bad "a missing line with an empty issue beside its decision" '.missing[0] |= (.issue = "" | .decision = "where")' "missing 1" lacks
bad "a missing line with a decision that is no text" '.missing[0] |= (.issue = null | .decision = 3)' "missing 1" lacks
bad "a missing line that names both" '.missing[0].decision = "where"' "missing 1" lacks
bad "an issue that does not exist" '.missing[0].issue = 99' "#99" lacks
bad "the feature itself" '.missing[0].issue = 7' "#7" lacks
db '.issues["12"].state = "closed"'; bad "a closed issue" . "#12 is closed" lacks; start
db '.issues["12"].pull_request = {}'; bad "a pull request" . "#12 is a pull request" lacks; start
echo '[]' > "$F"; B foundations 7 "$W/b" "$F"; expect "refused: not an object" 5 $?
ok "nothing was posted on the way" '[ "$(posted)" = 0 ]'

# ---- 3. a foundation that is missing: the record, the link, and the wait ----------------------------
gap; expect "missing, with its issue" 0 $?
ok "  it names the gap, and says to post it" 'says "foundations: missing, 1" && says "a place for photographs"'
B split 7 "$W/g" "$W/one.md"; expect "  no split" 12 $?
B post 7 "$W/g" foundations; expect "posted" 0 $?
body() { jq -r '.comments["7"][-1].body' "$GH_STUB"; }
ok "  its first line" '[ "$(body | head -1)" = "BP foundations: 1 missing, the design waits" ]'
ok "  the gap, what was looked at, why it does not do, what it needs" 'body | grep -F "a place for photographs" | grep -F "docs/domain/access.md" | grep -F "it holds text only" | grep -qF "#12"'
ok "  the feature is blocked by it, by GitHub's own link" '[ "$(jq -c ".issues[\"7\"].blocked_by" "$GH_STUB")" = "[12000]" ]'
ok "waiting: mode names the foundation, its issue and the record" '[ "$(mode)" = waiting ] && says "foundation: storage, a place for photographs: waits for #12" && says "$(jq -r ".comments[\"7\"][-1].html_url" "$GH_STUB")"'
cp "$GH_STUB" "$W/gap.json"
B foundations 7 "$W/g2" "$F"; expect "not looked at again while it waits" 12 $?
B post 7 "$W/g" foundations; expect "posted again: only the links are looked at" 0 $?; ok "  one record" '[ "$(posted)" = 1 ]'
db '.issues["7"].blocked_by = []'; B post 7 "$W/new" foundations; expect "a run that stopped before its links: the next one sets them, from the record" 0 $?
ok "  the link, and no second record" '[ "$(jq -c ".issues[\"7\"].blocked_by" "$GH_STUB")" = "[12000]" ] && [ "$(posted)" = 1 ]'
foundations > "$W/e.json"; mkdir -p "$W/x"; B split 7 "$W/e2" "$W/one.md"; expect "no split while it waits" 12 $?
db '.issues["12"].state = "closed"'; ok "its issue closed: the run resumes from GitHub, and looks again" '[ "$(mode)" = explore ] && ! says "waits for #12" && grep -q "^foundations: to look at again" "$W/log"'
B foundations 7 "$W/again" "$W/e.json"; expect "  now enough" 0 $?
B split 7 "$W/again" "$W/one.md"; expect "  and the split follows" 0 $?
db '.issues["12"].state = "open"'; ok "opened again: it waits again" '[ "$(mode)" = waiting ]'
say stranger "Foundations: go on without it."; say bot "Foundations: go on without it."; ok "another login does not settle it" '[ "$(mode)" = waiting ]'
say maint "Foundations: what is this?"; ok "a question back does not either" '[ "$(mode)" = waiting ]'
say maint "I will look at the foundations on Monday."; ok "nor a comment that says something else" '[ "$(mode)" = waiting ]'
say maint $'> Foundations: go on\n\nNo.'; ok "nor a quoted line" '[ "$(mode)" = waiting ]'
say maint "Foundations:"; ok "nor an answer without a word" '[ "$(mode)" = waiting ]'
say maint $'Foundations: where do we keep them?\n\nQ1: a'; ok "nor a question followed by another answer" '[ "$(mode)" = waiting ]'
say maint $'Foundations:\nQ1: a'; ok "nor another answer in its place" '[ "$(mode)" = waiting ]'
say maint $'Thanks.\n**Foundations:** go on without photographs.'; ok "the maintainer's own words do" '[ "$(mode)" = explore ] && grep -qE "^foundations: to look at again, .*https://github.invalid/c" "$W/log"'

db '.issues["7"].blocked_by = []'; B post 7 "$W/g" foundations; expect "the same record, posted again once it is settled" 0 $?
ok "  is not posted, sets no link, and the wait stays ended" '[ "$(jq -c ".issues[\"7\"].blocked_by" "$GH_STUB")" = "[]" ] && [ "$(mode)" = explore ]'
n="$(posted)"; gap; B post 7 "$W/g" foundations; ok "looked at again, and still missing: a new record waits" '[ "$(posted)" = $((n + 1)) ] && [ "$(mode)" = waiting ]'

start; gap '.missing[0] |= (.issue = null | .decision = "where photographs are kept")'; expect "missing, with a decision to take" 0 $?
B post 7 "$W/g" foundations; expect "posted" 0 $?
ok "  no link, and the decision named" '[ "$(jq -c ".issues[\"7\"].blocked_by // []" "$GH_STUB")" = "[]" ] && body | grep -qF "a decision: where photographs are kept"'
ok "  it waits for the maintainer" '[ "$(mode)" = waiting ] && says "waits for a decision: where photographs are kept"'
start; gap '.missing[0].issue = "Keep photographs"'; B post 7 "$W/g" foundations; expect "missing, with an issue to open" 0 $?
ok "  named by its title" 'body | grep -qF "an issue to open: Keep photographs" && [ "$(mode)" = waiting ] && says "waits for an issue to open: Keep photographs"'
start; gap '.missing += [.missing[0] | .what = "a budget" | .kind = "cost" | .issue = null | .decision = "how much"] | .not_needed |= map(select(.kind != "cost"))'; B post 7 "$W/g" foundations
db '.issues["12"].state = "closed"'; ok "two lines, one issue closed: the other still waits" '[ "$(mode)" = waiting ] && says "a budget" && ! says "a place for photographs"'

# A link that GitHub refuses is named, and the record still says it; a link that exists is not made again
start; db '.refuse = ["POST issues/7/dependencies/blocked_by"]'; gap; B post 7 "$W/g" foundations; expect "a link refused does not lose the record" 0 $?
ok "  it is named" 'says "refused: #7 blocked by #12" && [ "$(mode)" = waiting ]'
start; db '.issues["7"].blocked_by = [12000]'; gap; B post 7 "$W/g" foundations; ok "a link that exists is not made again" '[ "$(jq -c ".issues[\"7\"].blocked_by" "$GH_STUB")" = "[12000]" ]'

# What is posted is what was rendered, and holds nothing that is withheld, no secret and no path of this machine
start; gap; echo x >> "$W/g/foundations.md"; B post 7 "$W/g" foundations; expect "a record that was edited" 5 $?
mkdir -p "$AGENT_WITHHELD_DIR/o__r"; jq -n '{id: "W1", session: "", titles: ["a place for photographs"], quotes: [], places: [], words: []}' > "$AGENT_WITHHELD_DIR/o__r/W1.json"
gap; B post 7 "$W/g" foundations; expect "a withheld point" 15 $?; ok "  nothing posted, nothing linked" '[ "$(posted)" = 0 ] && [ "$(jq -c ".issues[\"7\"].blocked_by // []" "$GH_STUB")" = "[]" ]'; rm -r "$AGENT_WITHHELD_DIR"
say stranger $'BP foundations: 1 missing\n\n<!-- design-bp: {"missing": [{"kind": "cost", "what": "x", "issue": null}]} -->'; ok "a record of an untrusted login is not one" '[ "$(mode)" = explore ] && ! says foundation'

# ---- 4. found missing later: the run comes back to this step, and stops there ------------------------------
start
say bot "BP decisions: 1 question asked"$'\n\n''<!-- design-bp: {"kind":"new","bp":"BP-003","branch":"docs/bp-003-invite","paths":["docs/bp/BP-003-invite/process.md","docs/bp/BP-003-invite/acceptance.md"],"series":1,"questions":[{"id":"Q1","title":"t1","options":["a","b"]}],"proposed":[],"situations":[]} -->'
B foundations 7 "$W/l" "$W/e.json"; expect "not while the maintainer's answers are awaited" 12 $?
say maint "Q1 a, Paths: yes"; ok "write" '[ "$(mode)" = write ]'
gap; expect "missing, seen while the documents are written" 0 $?
B post 7 "$W/g" foundations; expect "  posted" 0 $?
ok "  the design waits, its answers kept" '[ "$(mode)" = waiting ] && says "foundation: storage" && [ "$(answer Q1)" = "a|-" ]'
db '.issues["12"].state = "closed"'; ok "  then goes on where it was" '[ "$(mode)" = write ] && grep -q "^foundations: to look at again" "$W/log"'
B foundations 7 "$W/l2" "$W/e.json"; expect "  enough" 0 $?
db '.issues["12"].state = "open" | .pulls = [{number: 50, html_url: "https://github.invalid/pull/50", state: "open", merged_at: null, user: {login: "bot"}, head: {ref: "docs/bp-003-invite", repo: {full_name: "o/r"}}}]'; say maint "Shorter, please." 50; G push -q origin main:docs/bp-003-invite
ok "  with a change asked on its pull request: it is told, never that nothing is asked" '[ "$(mode)" = waiting ] && says "Shorter, please." && ! says "nothing is asked on it"'
db '.comments["50"] = []'; ok "  with nothing asked on it: never said to be merged" '[ "$(mode)" = waiting ] && says "not to merge yet" && ! says "read and merge"'
db '.pulls = []'; decisions 1 '.questions[0].opened_by = "Q1"' > "$W/second.json"; B decisions 7 "$W/l3" "$W/second.json"; expect "no second series while it waits" 12 $?; ok "  named" 'says "a foundation is missing"'
# In the contract that follows the documents
mkdir -p "$P/docs/bp/BP-003-invite"; for f in process acceptance; do doc BP-003 validated > "$P/docs/bp/BP-003-invite/$f.md"; done; G add -A; G commit -qm documents; G push -q origin main
db '.comments["7"] |= .[:2] | .issues["12"].state = "open"'; ok "the contract is to write" '[ "$(mode)" = done ] && says "contract: write"'
gap; B post 7 "$W/g" foundations; expect "missing, seen while the contract is written" 0 $?
ok "  the contract waits" '[ "$(mode)" = done ] && says "contract: waiting" && says "foundation: storage"'
cp "$GH_STUB" "$W/c.json"; say bot $'BP contract: 0 questions\n\n<!-- design-bp: {"bp":"BP-003","branch":"docs/c","paths":["docs/bp/BP-003-invite/contract.md"],"raised":[],"settled":[],"questions":[],"design":null} -->'
G push -q origin main:docs/c; db '.pulls = [{number: 51, html_url: "https://github.invalid/pull/51", state: "open", merged_at: null, user: {login: "bot"}, head: {ref: "docs/c", repo: {full_name: "o/r"}}}]'
ok "  its pull request is not said to be merged" '[ "$(mode)" = done ] && says "pull/51" && says "not to merge yet" && ! says "read and merge"'; cp "$W/c.json" "$GH_STUB"
db '.issues["12"].state = "closed"'; ok "  then goes on" '[ "$(mode)" = done ] && says "contract: write"'

echo "== $pass passed, $fail failed"
[ "$fail" -eq 0 ]
