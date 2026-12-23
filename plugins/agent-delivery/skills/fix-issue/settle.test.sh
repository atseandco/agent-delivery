#!/usr/bin/env bash
# Tests for an earlier P1 left open at the plan review (ADR-ORG-017 section 4, issue #25): the targeted
# check (review.sh targeted), what becomes of each point (review.sh settle), the obligations they leave,
# and three real stops of michaelatsey/saas-btp replayed from their public comments. The work tree is a
# small one made here, so that this suite writes nothing in the repository; a stub stands in for Codex.
# decide's own cases are in review.test.sh, the run record's in run-record.test.sh.
#
#   bash plugins/agent-delivery/skills/fix-issue/settle.test.sh      # from the repository root; needs pnpm
set -u
HERE="$(cd "$(dirname "$(realpath "$0")")" && pwd)"; R="$HERE/review.sh"
W="$(mktemp -d)"; trap 'rm -rf "$W"' EXIT
pass=0; fail=0
expect() { if [ "$2" = "$3" ]; then echo "PASS $1 (exit $3)"; pass=$((pass+1)); else echo "FAIL $1 (expected $2, got $3)"; fail=$((fail+1)); sed 's/^/  /' "$W/log" 2>/dev/null | tail -5; fi; }
ok() { if eval "$2"; then echo "PASS $1"; pass=$((pass+1)); else echo "FAIL $1"; fail=$((fail+1)); fi; }

# The product: a work tree, with a profile that protects some paths
P="$W/product"; mkdir -p "$P/.claude" "$P/src" "$W/bin"
jq -n '{run_bounds: {minutes_per_codex_review: 1}, protected_paths: [{class: 9, patterns: ["infra/**", ".github/**"]}, {class: 7, patterns: ["docs/decisions/**"]}]}' > "$P/.claude/agent-profile.json"
echo x > "$P/src/a.ts"; printf '.claude/logs/\n' > "$P/.gitignore"
git -C "$P" init -q; git -C "$P" add -A; git -C "$P" -c user.name=t -c user.email=t@example.invalid commit -qm x
export CLAUDE_PROJECT_DIR="$P" RUN_LOG_DIR="$W/runlog"; unset AGENT_PROFILE
cd "$P" || exit 1

# out <file> <blocking> <obligations> <resolutions>: an output. A blocking finding is [priority, regression,
# title, criterion, escalation], an obligation [title, criterion], a resolution [identifier, status].
out() {
  jq -n --argjson b "$2" --argjson o "$3" --argjson r "$4" '{
    verdict: (if ($b | length) > 0 or any($r[]; .[1] == "unresolved") then "block" else "approve" end), summary: "Fixture.",
    blocking_findings: [$b[] | {title: .[2], detail: "Detail of \(.[2])", location: "input:3", evidence: {source: "input", quote: "the quote of a fixture"},
      basis: {kind: "requirement", reference: "Done when, item 1"}, priority: .[0], trigger: "t", consequence: "c", regression: .[1],
      recommendation: .[3], escalation: (.[4] // null)}],
    verification_obligations: [$o[] | {title: .[0], detail: "d", location: null, basis: {kind: "requirement", reference: "Done when, item 1"}, priority: "P1", criterion: .[1]}],
    resolutions: [$r[] | {finding_id: .[0], status: .[1], evidence: "Evidence on \(.[0])"}], non_blocking_findings: [], read_markers: []}' > "$1"
}
NONE='[]'
# The criterion holds what a careless copy would change: quotes, a backslash, a dollar, a second line
CRIT='The cache keeps "one" entry per tenant (\d+, $x).
Shown by a test that reads two tenants.'
XF="$(jq -cn --arg c "$CRIT" '[["P1", false, "The cache mixes two tenants", $c]]')"
CF='[["P1",false,"The retry has no bound","The retry stops after three tries."]]'
# state <name> <claude c1> <codex c1> <claude c2 blocking> <claude c2 resolutions> <codex c2 blocking> <codex c2 resolutions>
state() {
  D="$W/$1"; mkdir -p "$D"
  out "$D/plan-c1-claude.json" "$2" "$NONE" "$NONE"; out "$D/plan-c1-codex.json" "$3" "$NONE" "$NONE"
  out "$D/plan-c2-claude.json" "$4" "$NONE" "$5"; out "$D/plan-c2-codex.json" "$6" "$NONE" "$7"
  bash "$R" idsfile "$D/plan-c2-claude.ids" C --previous "$D/plan-c1-claude.json" >/dev/null
  bash "$R" idsfile "$D/plan-c2-codex.ids" X --previous "$D/plan-c1-codex.json" >/dev/null
  printf 'The cache serves each tenant its own entries.\n' > "$D/issue.md"; printf 'Step 1: the revised cache keys entries by tenant.\n' > "$D/plan.md"
}
xopen() { state "$1" "$NONE" "$XF" "$NONE" "$NONE" "$NONE" '[["X1","unresolved"]]'; }      # Codex alone leaves X1
bopen() { state "$1" "$CF" "$XF" "$NONE" '[["C1","unresolved"]]' "$NONE" '[["X1","unresolved"]]'; }
# What the author writes for a point: its choice, then the answers on "local and reversible"
ANSWERS='{"reviewer_says":"Entries must be kept by tenant.","author_says":"The key already holds the tenant.","files":["src/a.ts"],"revert_is_enough":true,"revert_because":"It is code only.","reused_elsewhere":false,"reuse_because":"No other issue names the cache."}'
revise() { jq -cn --arg i "$1" --argjson a "$ANSWERS" '{id: $i, choice: "revise", change: "The key now holds the tenant."} + $a'; }
dispute() { jq -cn --arg i "$1" --argjson a "$ANSWERS" '{id: $i, choice: "dispute", evidence: "src/a.ts:1 already does it."} + $a'; }
points() { jq -s . <<< "$*" > "$D/points.json"; }
targeted() { bash "$R" targeted "$D" "$1" "$D/issue.md" "$D/plan.md" "$D/points.json" >"$W/log" 2>&1; }
settle() { bash "$R" settle "$D" "$D/points.json" >"$W/log" 2>&1; }
settled() { [ "$(sed -n 's/^settle: //p' "$W/log")" = "$1" ]; }
# Codex answers $W/answer.json, with the read markers of its input, which is kept
cat > "$W/bin/codex" <<STUB
#!/usr/bin/env bash
case "\$1" in --version) echo "codex-cli 0.0.0-stub"; exit;; login) echo "Logged in using ChatGPT"; exit;; esac
echo call >> "$W/calls"; cat > "$W/stdin"; out=""; while [ \$# -gt 0 ]; do [ "\$1" = "-o" ] && out="\$2"; shift; done
printf 'model: stub-model\nreasoning effort: high\ntokens used\n77\n' >&2
jq --argjson m "\$(grep -xE 'read-marker-[0-9]{10}' "$W/stdin" | jq -R . | jq -s .)" '.read_markers = \$m' "$W/answer.json" > "\$out"
STUB
chmod +x "$W/bin/codex"
codex() { PATH="$W/bin:$PATH" bash "$R" codex "$D/plan-targeted-codex.in" "$D/plan-targeted-codex.json" "$D/plan-targeted-codex" "$D/plan-targeted-codex.ids" >"$W/log" 2>&1; }
answered() { # <claude|codex> <blocking> <obligations> <resolutions>: the reviewer's answer to its targeted check
  out "$W/answer.json" "$2" "$3" "$4"
  if [ "$1" = codex ]; then codex
  else jq --argjson m "$(jq -R . "$D/plan-targeted-claude.in.markers" | jq -s .)" '.read_markers = $m' "$W/answer.json" > "$D/plan-targeted-claude.json"
    bash "$R" check "$D/plan-targeted-claude.json" "$D/plan-targeted-claude.ids" --markers "$D/plan-targeted-claude.in.markers" >"$W/log" 2>&1; fi
}
checked() { xopen "$1"; points "$(revise X1)"; targeted codex; answered codex "$2" "$3" "$4"; }  # one check by Codex, answered

# 1. The input of a targeted check: the issue, the revised plan and the points asked, no other
bopen both; points "$(revise X1)" "$(revise C1)"
targeted codex; expect "targeted: Codex's input" 0 $?
I="$D/plan-targeted-codex.in"
ok "  holds the issue and the revised plan" 'grep -qF "serves each tenant its own entries" "$I" && grep -qF "Step 1: the revised cache" "$I"'
ok "  holds its own point, with the criterion as the reviewer wrote it" 'grep -qxF -- "$(head -1 <<< "$CRIT")" "$I" && grep -qxF -- "$(tail -1 <<< "$CRIT")" "$I"'
ok "  and what the author changed" 'grep -qF "The key now holds the tenant." "$I"'
ok "  names no other identifier" '[ "$(grep -owE "[CXO][0-9]+" "$I" | sort -u)" = X1 ]'
ok "  its identifiers file holds that one, with its priority" '[ "$(cat "$D/plan-targeted-codex.ids")" = "$(printf "X1\tP1\tThe cache mixes two tenants")" ]'
ok "  is marked, ready for the call" '[ -s "$I.markers" ]'
ok "  says what this call is, since a product's AGENTS.md knows two cycles only" 'grep -F "targeted check" "$I" | grep -qF "no other"'
targeted claude; expect "targeted: the subagent's input, beside the other" 0 $?
ok "  names its own identifier alone" '[ "$(grep -owE "[CXO][0-9]+" "$D/plan-targeted-claude.in" | sort -u)" = C1 ]'
# 2. One call per reviewer
cp "$I" "$W/kept.in"; targeted codex; expect "targeted: a second one for the same reviewer" 12 $?
ok "  the first input is as it was" 'cmp -s "$I" "$W/kept.in"'
answered codex "$NONE" "$NONE" '[["X1","resolved"]]'; expect "targeted: Codex answers the point asked" 0 $?
codex; expect "  the call is not made twice" 12 $?
targeted codex; expect "  nor its input built again" 12 $?
settle; expect "settle: waits for the subagent's check" 2 $?
answered claude "$NONE" "$NONE" '[["C1","resolved"]]'; expect "targeted: the subagent answers the point asked" 0 $?
settle; expect "settle: both resolved" 0 $?
ok "  the run goes on, both points closed" 'settled continue && [ "$(grep -c "^closed: " "$W/log")" = 2 ]'
ok "  nothing is left for step 7" '[ "$(jq length "$D/plan-settled.json")" = 0 ]'
# 3. Its entry in the run record's log: a name of its own, and no cycle
ok "the call's entry tells it from a cycle" 'jq -e "select(.step == \"plan-targeted\") | has(\"cycle\") and .cycle == null and .tokens == 77 and .effort == \"high\"" "$RUN_LOG_DIR/codex-calls.jsonl" >/dev/null'

# 4. Unresolved, and local and reversible: a disagreement, carried with the reviewer's own criterion
checked unresolved "$NONE" "$NONE" '[["X1","unresolved"]]'; settle; expect "settle: unresolved, local and reversible" 0 $?
ok "  the run goes on" 'settled continue && grep "^disagreement: " "$W/log" | grep -qF "X1"'
ok "  the criterion is the reviewer's, character for character" '[ "$(jq -r ".[0].criterion" "$D/plan-settled.json")" = "$CRIT" ]'
ok "  its origin names the disagreement, and no finding identifier" 'jq -r ".[0].origin" "$D/plan-settled.json" | grep -F "disagreement" | grep -F "The cache mixes two tenants" | grep -qvwE "[CXO][0-9]+"'
ok "  both positions are printed for the pull request" 'grep "^pull request: " "$W/log" | grep -F "Entries must be kept by tenant." | grep -qF "The key already holds the tenant."'
out "$D/other.json" "$NONE" '[["Another","A test."]]' "$NONE"
echo '[{"title":"V","criterion":"c","origin":"design r V1","priority":"P1"}]' > "$D/design.json"
bash "$R" obligations "$D/other.json" --settled "$D/plan-settled.json" --design "$D/design.json" --out "$D/obligations.json" >"$W/log" 2>&1; expect "obligations --settled" 0 $?
ok "  numbered after the plan's, before the design's" '[ "$(jq -r "[.[] | .id + \" \" + .title] | join(\"; \")" "$D/obligations.json")" = "O1 Another; O2 The cache mixes two tenants; O3 V" ]'
bash "$R" obligations "$D/plan-c2-codex.json" --out "$D/o2.json" >"$W/log" 2>&1; expect "obligations: what was settled is never left out" 2 $?
bash "$R" obligations --settled "$D/issue.md" >"$W/log" 2>&1; expect "obligations --settled: not such a file" 2 $?

# 5. What else a targeted check may find
checked new-p1 '[["P1",false,"The key is not indexed","An index on the key."]]' '[["Shown","A test shows it."]]' '[["X1","resolved"]]'; settle; expect "settle: a new P1" 0 $?
ok "  is carried, with its criterion" 'settled continue && grep "^carried: " "$W/log" | grep -qF "The key is not indexed" && [ "$(jq -r ".[] | select(.title == \"The key is not indexed\") | .criterion + \" \" + .origin" "$D/plan-settled.json")" = "An index on the key. plan-targeted" ]'
ok "  and so is an obligation" '[ "$(jq -r ".[] | select(.title == \"Shown\") | .criterion + \" \" + .origin" "$D/plan-settled.json")" = "A test shows it. plan-targeted" ] && grep "^carried: " "$W/log" | grep -qF "obligation Shown"'
stops() { # <name> <blocking finding> <words of the reason>
  local n="$1" words="$3"; checked "$n" "$2" "$NONE" '[["X1","resolved"]]'; settle; expect "settle: $n" 0 $?
  ok "  stops, and says why" 'settled stop && grep "^reason: " "$W/log" | grep -qF "$words"'; ok "  and leaves no obligations file" '[ ! -e "$D/plan-settled.json" ]'; }
stops "a regression" '[["P1",true,"The revision drops the lock","x"]]' "The revision drops the lock"
stops "a P0" '[["P0",false,"A tenant reads another","x"]]' "A tenant reads another"
stops "an escalated finding" '[["P1",false,"Two meanings","x","requirement_meaning"]]' "requirement_meaning"
# 6. A refused output is asked for once more; refused twice, it stops
checked twice "$NONE" "$NONE" '[["X1","resolved"],["X2","resolved"]]'; expect "targeted: an answer to what was not asked" 5 $?
settle; expect "settle: waits for the repeat" 5 $?
bash "$R" repeat "$D/plan-targeted-codex" >"$W/log" 2>&1; expect "repeat of a targeted check" 0 $?
codex; expect "  refused again" 5 $?
settle; expect "settle: an output refused twice" 0 $?
ok "  stops" 'settled stop && grep -q "^reason: .*invalid" "$W/log"'
bash "$R" repeat "$D/plan-targeted-codex" >"$W/log" 2>&1; expect "  no third call" 12 $?

# 7. A disputed point: no call, and a disagreement at once
xopen disputed; points "$(dispute X1)"; targeted codex; expect "targeted: nothing to check for a disputed point" 2 $?
rm -f "$W/calls"; settle; expect "settle: disputed, local and reversible" 0 $?
ok "  carried with the reviewer's criterion, without a call" 'settled continue && [ "$(jq -r ".[0].criterion" "$D/plan-settled.json")" = "$CRIT" ] && [ ! -e "$W/calls" ]'
bopen mixed; points "$(dispute X1)" "$(revise C1)"; targeted claude; answered claude "$NONE" "$NONE" '[["C1","resolved"]]'; settle; expect "settle: one disputed, one resolved" 0 $?
ok "  one closed, one carried" 'settled continue && grep -q "^closed: .*C1" "$W/log" && grep -q "^disagreement: .*X1" "$W/log" && [ "$(jq length "$D/plan-settled.json")" = 1 ]'
# one held point holds the run, whatever becomes of the others
bopen one-held; points "$(dispute X1)" "$(dispute C1 | jq '.revert_is_enough = false')"; settle
ok "one held point stops the run, and names itself alone" 'settled stop && [ "$(grep -c "^held: " "$W/log")" = 1 ] && grep -q "^held: .*C1" "$W/log" && [ ! -e "$D/plan-settled.json" ]'

# 8. Local and reversible: held when an answer is missing, is no plain yes, or when a path is protected
xopen answers
held() { # <name> <change to the answers> <words of the reason>
  local n="$1" words="$3"; points "$(dispute X1 | jq -c "$2")"; settle
  ok "held: $n" 'settled stop && grep "^held: " "$W/log" | grep -qF -- "$words" && [ ! -e "$D/plan-settled.json" ]' || sed 's/^/  /' "$W/log"; }
for k in files revert_is_enough revert_because reused_elsewhere reuse_because reviewer_says author_says; do
  held "no $k" "del(.$k)" "$k"; done
held "no file named" '.files = []' "files"
held "a blank reason" '.revert_because = "  "' "revert_because"
held "a doubt in place of an answer" '.reused_elsewhere = "probably not"' "reused_elsewhere"
held "the revert is not enough" '.revert_is_enough = false | .revert_because = "A migration has run."' "A migration has run."
held "reused elsewhere" '.reused_elsewhere = true | .reuse_because = "Issue 12 copies it."' "Issue 12 copies it."
held "a protected path" '.files = ["src/a.ts", "infra/roles.sql"]' "infra/roles.sql"
held "a protected path that does not exist yet" '.files = ["docs/decisions/new.md"]' "docs/decisions/new.md"
for f in ./infra/roles.sql src/../infra/roles.sql infra//roles.sql /infra/roles.sql '**/*.sql' ' infra/roles.sql' src; do
  held "a path that hides what it touches: $f" ".files = [\"$f\"]" "$f"; done
points "$(dispute X1)"; mv "$P/.claude/agent-profile.json" "$W/profile.kept"; settle; expect "settle: a profile that cannot be read" 2 $?
ok "  nothing is carried" '[ ! -e "$D/plan-settled.json" ]'; mv "$W/profile.kept" "$P/.claude/agent-profile.json"

# 9. What the scripts refuse
xopen refusals; points "$(revise X1 | jq -c 'del(.change)')"; targeted codex; expect "targeted: a revision without what changed" 2 $?
points "$(dispute X1 | jq -c 'del(.evidence)')"; settle; expect "settle: a dispute without evidence" 2 $?
points; settle; expect "settle: an open point without a choice" 2 $?
points "$(revise X1)" "$(revise X2)"; settle; expect "settle: a point that is not open" 2 $?
points "$(revise X1)" "$(dispute X1)"; settle; expect "settle: two choices for one point" 2 $?
points "$(revise X1)"; printf 'As O2 asked.\n' >> "$D/plan.md"; targeted codex; expect "targeted: an identifier in the plan" 10 $?
ok "  no file left" '[ -z "$(ls "$D" | grep targeted)" ]'; echo "The plan." > "$D/plan.md"
points "$(revise X1 | jq -c '.change = "Same as C4."')"; targeted codex; expect "targeted: another identifier in what changed" 10 $?
points "$(revise X1)"; echo "see $P/src" >> "$D/plan.md"; targeted codex; expect "targeted: a path of the repository" 9 $?
ok "  no file left" '[ -z "$(ls "$D" | grep targeted)" ]'; echo "The plan." > "$D/plan.md"
targeted codex; answered codex "$NONE" "$NONE" '[["X1","unresolved"]]'; points "$(dispute X1)"; settle; expect "settle: a choice changed after the check" 2 $?
state hard "$NONE" "$XF" "$NONE" "$NONE" '[["P0",false,"A tenant reads another","x"]]' '[["X1","unresolved"]]'; points "$(revise X1)"
targeted codex; expect "targeted: a review that stops has none" 2 $?; settle; expect "settle: nor anything to settle" 2 $?
# settle never run: what is left open is not lost either
xopen never; O=("$D/plan-c1-claude.json" "$D/plan-c1-codex.json" "$D/plan-c2-claude.json" "$D/plan-c2-codex.json"); C2=("$D/plan-c2-claude.json" "$D/plan-c2-codex.json")
bash "$R" obligations "${O[@]}" --carry "${C2[@]}" --out "$D/o.json" >"$W/log" 2>&1; expect "obligations: a point left open, and settle never run" 2 $?
ok "  names what to run, and writes nothing" 'grep -qF "review.sh settle" "$W/log" && [ ! -e "$D/o.json" ]'
bash "$R" obligations --carry "${C2[@]}" >"$W/log" 2>&1; expect "  the same from --carry alone" 2 $?
bash "$R" obligations "${O[@]}" >"$W/log" 2>&1; expect "  the same without --carry" 2 $?
state ordinary "$NONE" "$XF" "$CF" "$NONE" "$NONE" '[["X1","resolved"]]'
ok "an ordinary run: decide continues" '[ "$(bash "$R" decide plan 2 "$D"/plan-c2-{claude,codex}.json "$D"/plan-c2-{claude,codex}.ids | head -1)" = "decide: continue" ]'
bash "$R" obligations "$D"/plan-c{1,2}-{claude,codex}.json --carry "$D"/plan-c2-{claude,codex}.json --out "$D/o.json" >"$W/log" 2>&1; expect "  its obligations need no --settled" 0 $?
ok "  and hold what was carried" '[ "$(jq -r "[.[] | .id + \" \" + .title] | join(\"; \")" "$D/o.json")" = "O1 The retry has no bound" ]'
# a first cycle that cannot be read matters only to a reviewer whose own point is open
for c in "not JSON" "missing"; do
  xopen "c1-$c"; if [ "$c" = missing ]; then rm "$D/plan-c1-claude.json"; else echo "I could not review." > "$D/plan-c1-claude.json"; fi
  points "$(revise X1)"; targeted codex; expect "targeted: the other reviewer's first cycle is $c" 0 $?
  points "$(dispute X1)"; rm -f "$D"/plan-targeted-codex.*; settle; expect "settle: the other reviewer's first cycle is $c" 0 $?
  ok "  the point is settled" 'settled continue && grep -q "^disagreement: .*X1" "$W/log"'
  xopen "own-$c"; if [ "$c" = missing ]; then rm "$D/plan-c1-codex.json"; else echo "I could not review." > "$D/plan-c1-codex.json"; fi
  points "$(revise X1)"; targeted codex; expect "targeted: its own first cycle is $c" 2 $?
  points "$(dispute X1)"; settle; expect "settle: its own first cycle is $c" 2 $?
done

# 10. Real stops of michaelatsey/saas-btp, replayed from their "Run plan:" comments. The comments give the
# verdicts, identifiers, priorities, titles and regressions; they do not hold the reviewers' outputs. The
# criterion of a finding is therefore the ledger's account of it, and the answers on "local and
# reversible", which nobody was asked then, are the most favourable ones but for what a comment says.
dec() { bash "$R" decide plan 2 "$D/plan-c2-claude.json" "$D/plan-c2-codex.json" "$D/plan-c2-claude.ids" "$D/plan-c2-codex.ids" >"$W/log" 2>&1; }
jq '.protected_paths = [{class: 9, patterns: ["infra/**"]}, {class: 6, patterns: [".github/**"]}, {class: 7, patterns: [".claude-context/context/decisions/**"]}]' "$P/.claude/agent-profile.json" > "$W/p.json" && cp "$W/p.json" "$P/.claude/agent-profile.json"
# saas-btp#284, comment 7873980391: X1 unresolved, and a new P1 that the ledger gives as a regression
state 284 "$NONE" '[["P1",false,"An accepted stop-code SMS can be permanently omitted from the daily volume","No accepted send is lost from the count."]]' "$NONE" "$NONE" \
  '[["P1",true,"The job would also count a mark whose send never reached the provider","None counted without proof of acceptance."]]' '[["X1","unresolved"]]'
dec; ok "saas-btp#284: still stops, on the regression" '[ "$(head -1 "$W/log")" = "decide: stop" ] && grep -q "^reason: codex: blocking P1 The job would also count" "$W/log"'
# saas-btp#288, comment 7914653808: X1 unresolved alone. Meeting it needs infra/supabase/roles.sql
state 288 "$NONE" '[["P1",false,"The identity runtime retains unrestricted deletion rights over protected records","Refuse ordinary deletion even of expired records, and delete the pair together."]]' "$NONE" "$NONE" "$NONE" '[["X1","unresolved"]]'
dec; ok "saas-btp#288: the point is to settle" '[ "$(head -1 "$W/log")" = "decide: settle" ]'
points "$(dispute X1 | jq -c '.files = ["infra/supabase/roles.sql"]')"; settle
ok "saas-btp#288: held by the protected path alone, it reaches the maintainer" 'settled stop && [ "$(grep -c "^held: " "$W/log")" = 1 ] && grep "^held: " "$W/log" | grep -qF "infra/supabase/roles.sql"'
# saas-btp#292, comment 7993196730: X1 and X2 unresolved, and a revision ready that nobody could check
state 292 "$NONE" '[["P1",false,"The skip can mistake a configured digest for the running one","Deployed by digest after the runner."],["P1",false,"The rolling update overlaps two instances","One instance, never two."]]' "$NONE" "$NONE" "$NONE" '[["X1","unresolved"],["X2","unresolved"]]'
dec; ok "saas-btp#292: both points are to settle" '[ "$(head -1 "$W/log")" = "decide: settle" ] && [ "$(grep -c "^open: " "$W/log")" = 2 ]'
points "$(revise X1)" "$(revise X2)"; targeted codex; expect "saas-btp#292: the revision goes to Codex, in one call" 0 $?
ok "  with both identifiers" '[ "$(cut -f1 "$D/plan-targeted-codex.ids" | paste -sd, -)" = X1,X2 ]'
cp -r "$D" "$W/292b"; answered codex "$NONE" "$NONE" '[["X1","resolved"],["X2","resolved"]]'; settle
ok "  if it is resolved, the run goes on" 'settled continue'
D="$W/292b"; points "$(revise X1 | jq -c '.files = [".github/workflows/deploy-identity-staging.yml"]')" "$(revise X2 | jq -c '.files = [".github/workflows/deploy-identity-staging.yml"]')"
answered codex "$NONE" "$NONE" '[["X1","unresolved"],["X2","unresolved"]]'; settle
ok "  if it is not, both are held: the workflow is protected" 'settled stop && [ "$(grep -c "^held: " "$W/log")" = 2 ]'

echo "== $pass passed, $fail failed"
[ "$fail" -eq 0 ]
