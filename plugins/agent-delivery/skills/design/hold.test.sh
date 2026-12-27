#!/usr/bin/env bash
# Tests for a design on hold (issue #39): a call of design.sh to Codex that got no answer at all, the design
# taken up later from its directory alone, and what is no hold. fixtures.sh says what they run on.
#
#   bash plugins/agent-delivery/skills/design/hold.test.sh      # from the repository root
set -u
. "$(dirname "$(realpath "$0")")/fixtures.sh"

LIMITED="You’ve hit your usage limit. Upgrade to Pro (https://chatgpt.com/explore/pro), visit https://chatgpt.com/settings/usage to purchase more credits or try again at Dec 26th, 2026 11:06 PM."
limited() { STUB_LIMIT="$LIMITED" D codex "$1" "$2"; }   # <dir> <call>
st() { jq -r "$2" "$1/state.json"; }
counted() { sed -n 's/^design: \(call [0-9]* of [0-9]*\) at most.*/\1/p' "$W/log"; }
c D1; proposed "$W/g3" structural   # one choice, for what is no hold
c D2; vv D1 agreed; vv D2 approach_fails
brief > "$W/brief.md"; D brief "$W/h" structural "$W/brief.md"; answer | claude "$W/h" answer

# each of the three Codex calls, unavailable, then available
limited "$W/h" answer; expect "answer: unavailable" 6 $?
ok "answer: recorded as unavailable, with its time" '[ "$(st "$W/h" ".calls[-1] | [.name, .status, (.ended | type)] | join(\",\")")" = "answer-codex,unavailable,number" ]'
ok "hold: says that the design is not ended" 'grep -qF "ON HOLD, not ended" "$W/log"'
ok "hold: what Codex reported, once" '[ "$(grep -cF "design: Codex reported: $LIMITED" "$W/log")" = 1 ]'
ok "hold: nothing kept for a dispatcher in a supervised session" '[ -z "$(find "$W" -name "s9.reviewer")" ]'
ok "hold: the time of the reset" 'grep -qF "design: Codex gives the reset at Dec 26th, 2026 11:06 PM" "$W/log"'
ok "hold: the calls done" 'grep -qxF "design: done, and not made again: answer (Claude)" "$W/log"'
ok "hold: the exact line, alone on its line" 'grep -qxF "/agent-delivery:design $W/h" "$W/log"'
rm -f "$W/codex-calls"
D codex "$W/h" answer; expect "on hold: the call is refused until the maintainer takes it up" 12 $?
ok "on hold: it says so, with the line to type" 'grep -qF "on hold" "$W/log" && grep -qF "/agent-delivery:design $W/h" "$W/log"'
ok "on hold: Codex was not called" '[ "$(calls)" = 0 ]'
D resume "$W/h"; expect "taken up: the answer" 0 $?
ok "taken up: the one call that is next" '[ "$(grep -c "^design: next, " "$W/log")" = 1 ] && grep -qF "design: next, answer, Codex" "$W/log"'
answer | codex "$W/h" answer; expect "answer: then available" 0 $?
ok "the call taken up is the only one made" '[ "$(calls)" = 1 ]'
ok "the limit does not count the call without an answer" '[ "$(counted)" = "call 2 of 6" ]'
D prepare "$W/h" answer; expect "an accepted call is still not made again" 12 $?
echo none > "$W/facts.md"; D facts "$W/h" "$W/facts.md"; proposal "$W"/c-D*.json | claude "$W/h" proposal

limited "$W/h" verdict; expect "verdict: unavailable" 6 $?
ok "hold: every call done, and the facts" 'grep -qxF "design: done, and not made again: answer (Claude), answer (Codex), facts, proposal (Claude)" "$W/log"'
cp -r "$W/h" "$W/hv"
D record "$W/h"; expect "an unavailable reviewer is no agreement: no record" 12 $?
D resume "$W/h"; expect "taken up: the verdict" 0 $?
export AGENT_DELIVERY_DISPATCH=x AGENT_DELIVERY_SESSION=s9; KEPT="$P/.claude/logs/runs/s9.reviewer"   # as in a session of `claude-agent dispatch`
limited "$W/h" verdict; expect "verdict: unavailable a second time" 6 $?
ok "a session of the dispatcher: what Codex said is kept for it" '[ "$(cat "$KEPT")" = "ERROR: $LIMITED" ]'
ok "on hold again" 'grep -qF "ON HOLD, not ended" "$W/log" && [ "$(st "$W/h" ".calls[-1].status")" = unavailable ]'
D codex "$W/h" verdict; expect "the second hold is lifted by nobody else either" 12 $?
D resume "$W/h"; expect "taken up a second time" 0 $?
ok "taken up: the verdict is next" 'grep -qF "design: next, verdict, Codex" "$W/log"'
verdict "$W"/v-D*.json | codex "$W/h" verdict; expect "verdict: then available" 0 $?
ok "a session of the dispatcher: nothing is kept once Codex has answered" '[ ! -e "$KEPT" ]'; unset AGENT_DELIVERY_DISPATCH AGENT_DELIVERY_SESSION
ok "twice unavailable: still the fourth call" '[ "$(counted)" = "call 4 of 6" ]'
choice D2 ".decision = \"revised D2\" | .revision = {replacement_taken: true, why: \"it holds\"}" > "$W/r.json"
proposal "$W/r.json" | claude "$W/h" revision; expect "the revision still has its place in the limit" 0 $?

limited "$W/h" last-verdict; expect "last verdict: unavailable" 6 $?
ok "hold: both ways are given" 'grep -qxF "/agent-delivery:design $W/h" "$W/log" && grep -qE "design.sh record $W/h\$" "$W/log"'
cp -r "$W/h" "$W/hr"
D resume "$W/h"; expect "taken up: the last verdict" 0 $?
ok "taken up: the last verdict is next, not the record" 'grep -qF "design: next, last-verdict, Codex" "$W/log"'
v D2 agreed > "$W/second.json"
verdict "$W/second.json" | codex "$W/h" last-verdict; expect "last verdict: then available" 0 $?
ok "six calls counted, as in a design without a stop" '[ "$(counted)" = "call 6 of 6" ]'
D record "$W/h"; expect "record of a design taken up" 0 $?
ok "signed, on the last version" 'head -1 "$W/h/record.md" | grep -qxF "Design record: signed" && grep -qF "version 2" "$W/h/record.md"'
ok "the record shows the calls without an answer" '[ "$(grep -c "| unavailable |$" "$W/h/record.md")" = 4 ]'
D resume "$W/h"; expect "a design already recorded is not taken up" 12 $?
ok "says that it is recorded" 'grep -qF "already recorded" "$W/log"'
D codex "$W/h" last-verdict; expect "nor is its last verdict asked" 12 $?
cp -r "$W/h" "$W/hp"; jq '.posted = {record: "https://x/1", details: "https://x/2"}' "$W/h/state.json" > "$W/hp/state.json"
D resume "$W/hp"; expect "a design already posted is not taken up" 12 $?
ok "says where it is posted" 'grep -qF "already posted: https://x/1" "$W/log"'

# after an unavailable last verdict, the record stands on the first version
D record "$W/hr"; expect "record after an unavailable last verdict" 0 $?
ok "on the first version, its failed choice open" 'grep -qF "version 1" "$W/hr/record.md" && [ "$(jq -r "map(.outcome) | join(\",\")" "$W/hr/outcome.json")" = "signed,open" ]'
D resume "$W/hr"; expect "then it is not taken up either" 12 $?

# a new session: another process, another temporary directory, and only the design's directory
mkdir "$W/only" "$W/tmp2"; cp -r "$W/hv" "$W/only/d"
TMPDIR="$W/tmp2" D resume "$W/only/d"; expect "a new session takes it up, with only the directory" 0 $?
TMPDIR="$W/tmp2"; verdict "$W"/v-D*.json | codex "$W/only/d" verdict; expect "and goes on" 0 $?; TMPDIR="$W/tmp"

# main moved meanwhile: the command says it, changes nothing, and the commit put back is enough
git clone -q "$P" "$W/p2"; G() { git -C "$W/p2" -c user.name=t -c user.email=t@example.com "$@"; }
main="$(G branch --show-current)"
for moved in "with another file" "with the same files"; do
  if [ "$moved" = "with another file" ]; then echo x > "$W/p2/new"; G add -A; G commit -qm moved; else G switch -q -C same "$HEADSHA"; G commit -q --allow-empty -m same; fi
  rm -rf "$W/hm"; cp -r "$W/hv" "$W/hm"; before="$(cat "$W/hm/state.json"; ls "$W/hm")"; at="$(G rev-parse HEAD)"
  IN="$W/p2" D resume "$W/hm"; expect "main moved, $moved" 4 $?
  ok "main moved, $moved: the commit and the way back" 'grep -qF "$HEADSHA" "$W/log" && grep -qxF "git switch --detach $HEADSHA" "$W/log" && grep -qxF "/agent-delivery:design $W/hm" "$W/log"'
  ok "main moved, $moved: nothing changed" '[ "$(cat "$W/hm/state.json"; ls "$W/hm")" = "$before" ] && [ "$(G rev-parse HEAD)" = "$at" ] && [ -z "$(G status --porcelain)" ]'
  G switch -q --detach "$HEADSHA"
  IN="$W/p2" D resume "$W/hm"; expect "the clone put back on the commit, $moved" 0 $?
  verdict "$W"/v-D*.json > "$W/codex.json"; IN="$W/p2" D codex "$W/hm" verdict; expect "its fingerprint passes, $moved" 0 $?
done
echo x > "$W/p2/untracked"; rm -rf "$W/hm"; cp -r "$W/hv" "$W/hm"
IN="$W/p2" D resume "$W/hm"; expect "on the commit, with a file more: the fingerprint is not loosened" 4 $?
git init -q "$W/p3"; git -C "$W/p3" -c user.name=t -c user.email=t@example.com commit -q --allow-empty -m other
IN="$W/p3" D resume "$W/hm"; expect "a clone that does not hold the commit" 4 $?
ok "says to fetch it first" 'grep -qxF "git fetch origin $HEADSHA" "$W/log"'

# a file of the design changed meanwhile
for f in brief.md facts.md answer-codex.json proposal-1.json; do
  rm -rf "$W/hf"; cp -r "$W/hv" "$W/hf"; echo " " >> "$W/hf/$f"
  D resume "$W/hf"; expect "$f changed while on hold" 11 $?
  ok "$f: the design stays on hold" '[ "$(st "$W/hf" ".calls[-1].resumed // \"no\"")" = no ]'
done

# what is no hold: an answer of Codex, a second refusal, the bound exceeded, no design
for late in file stderr; do
  rm -rf "$W/hl"; cp -r "$W/g3" "$W/hl"; verdict "$W/v-D1.json" > "$W/codex.json"
  STUB_LATE=$late D codex "$W/hl" verdict; expect "exit 6 with an answer ($late)" 6 $?
  ok "an answer ($late): the call failed" '[ "$(st "$W/hl" ".calls[-1].status")" = failed ] && ! grep -qF "ON HOLD" "$W/log"'
  D resume "$W/hl"; expect "an answer ($late): not taken up" 12 $?
done
rm -rf "$W/hl"; cp -r "$W/g3" "$W/hl"; STUB_EXIT=124 D codex "$W/hl" verdict; expect "the bound exceeded" 8 $?
D codex "$W/hl" verdict; expect "the bound exceeded: not made again" 12 $?
D resume "$W/hl"; expect "the bound exceeded: not taken up" 12 $?
rm -rf "$W/hl"; cp -r "$W/g3" "$W/hl"
verdict "$W/v-D1.json" | jq '.verdicts = []' | codex "$W/hl" verdict; expect "refused once" 5 $?
limited "$W/hl" verdict; expect "its repeat unavailable" 6 $?
D resume "$W/hl"; expect "its repeat taken up" 0 $?
verdict "$W/v-D1.json" | jq '.verdicts = []' | codex "$W/hl" verdict; expect "refused a second time, a hold between" 5 $?
ok "the repeat was told the reason" 'grep -qF "was refused" "$W/stdin"'
D codex "$W/hl" verdict; expect "a second refusal still ends the call" 12 $?
D resume "$W/hl"; expect "a second refusal: not taken up" 12 $?
rm -rf "$W/hl"; cp -r "$W/g3" "$W/hl"; STUB_EXIT=1 D codex "$W/hl" verdict; expect "unavailable without a word" 6 $?
ok "says that no time was given" 'grep -qF "Codex gives no time for the reset" "$W/log"'
# two more ways to give no answer: a turn that completes without a message, and a sandbox that cannot start over
# a mount whose folder was deleted, as in review.test.sh, so that Codex is not called at all
rm -rf "$W/hl"; cp -r "$W/g3" "$W/hl"; STUB_NOTHING=1 D codex "$W/hl" verdict; expect "completed without a message" 6 $?
ok "completed without a message: on hold" '[ "$(st "$W/hl" ".calls[-1].status")" = unavailable ] && grep -qF "design: Codex reported: Warning: no last agent message" "$W/log"'
printf '#!/usr/bin/env bash\nsrc="$1" at="$2"; shift 2; mount --bind "$src" "$at" && rmdir "$src" && exec "$@"\n' > "$W/dead.sh"
rm -rf "$W/hl"; cp -r "$W/g3" "$W/hl"; mkdir "$W/at" "$P/mounted"; rm -f "$W/codex-calls"
run=(env "PATH=$W/bin:$PATH" "HOME=$HOME" "TMPDIR=$TMPDIR" "RUN_LOG_DIR=$RUN_LOG_DIR" "AGENT_PROFILE=$AGENT_PROFILE" bash "$S" codex "$W/hl" verdict)
if unshare -Urm mount --bind "$W" "$W" 2>/dev/null; then (cd "$P" && unshare -Urm bash "$W/dead.sh" "$P/mounted" "$W/at" "${run[@]}") > "$W/log" 2>&1
else (cd "$P" && sudo -n unshare -m bash "$W/dead.sh" "$P/mounted" "$W/at" sudo -n -u "#$(id -u)" "${run[@]}") > "$W/log" 2>&1; fi; expect "Codex not called: a mount of a deleted folder" 6 $?
ok "not called: on hold, with what to repair" '[ "$(calls)" = 0 ] && [ "$(st "$W/hl" ".calls[-1].status")" = unavailable ] && grep "^design: Codex reported: " "$W/log" | grep -qF "To repair"'
mkdir "$W/empty"; D resume "$W/empty"; expect "a directory that holds no design" 2 $?
ok "says so" 'grep -qF "no design in $W/empty" "$W/log"'
echo '{"calls": []}' > "$W/empty/state.json"; D resume "$W/empty"; expect "a state that is not a design's" 2 $?
ok "says so too" 'grep -qF "no design in $W/empty" "$W/log"'
D resume "$W/none"; expect "no directory" 2 $?

# where a design is kept
export AGENT_DESIGNS_DIR="$W/designs"
D dir 448; expect "a directory for a design" 0 $?
one="$(sed -n 's/^directory: //p' "$W/log")"; D dir; two="$(sed -n 's/^directory: //p' "$W/log")"
ok "under the repository's name, with the issue's number" 'case "$one" in "$W/designs/o__r/448-"*/design) true;; *) false;; esac'
ok "one per design" '[ -n "$two" ] && [ "$one" != "$two" ] && [ -d "$(dirname "$one")" ] && [ -d "$(dirname "$two")" ]'
ok "readable by its owner only" '[ "$(stat -c %a "$(dirname "$one")")" = 700 ]'
D brief "$one" structural "$W/brief.md"; expect "a design starts in it" 0 $?
D prepare "$one" answer; ok "all that it writes is under one directory" '[ "$(find "$W/designs/o__r" -mindepth 1 -maxdepth 1 | wc -l)" = 2 ]'
AGENT_DESIGNS_DIR="$P/designs" D dir 448; expect "never inside the repository" 2 $?
(unset AGENT_DESIGNS_DIR; XDG_STATE_HOME="$W/state" D dir 448); ok "by default, under the user's state directory" 'grep -qF "directory: $W/state/agent-delivery/designs/o__r/448-" "$W/log"'
D dir x; expect "an issue is a number" 2 $?
ok "a quota that is not known is said, and refuses nothing" 'D dir 448 && grep -q "^quota: Second reviewer (Codex): quota not known" "$W/log" && grep -q "^directory: " "$W/log"'

# the second reviewer's quota, before a design is given a place (atseandco/agent-delivery#72). This CLI answers what $W/quota.json holds
mkdir -p "$W/qbin"; cat > "$W/qbin/codex" <<X
#!/usr/bin/env bash
case "\${1:-}" in --version) echo "codex-cli 0.180.0"; exit ;; app-server) ;; *) echo "\$*" >> "$W/codex.model"; exit 1 ;; esac
while IFS= read -r line; do
  id="\$(jq -r '.id // empty' <<< "\$line")"
  case "\$(jq -r .method <<< "\$line")" in initialize) echo "{\\"id\\":\$id,\\"result\\":{}}" ;; account/rateLimits/read) jq -c --argjson id "\$id" '. + {id: \$id}' "$W/quota.json" ;; esac
done
X
chmod +x "$W/qbin/codex"
left() { jq -n --argjson a "$1" --argjson b "$2" --argjson t "$(($(date +%s) + 3600))" '{result: {rateLimits: {primary: {usedPercent: (100 - $a), windowDurationMins: 300, resetsAt: $t}, secondary: {usedPercent: (100 - $b), windowDurationMins: 10080, resetsAt: ($t + 86400)}}}}' > "$W/quota.json"; }
Q() { (cd "$P" && XDG_STATE_HOME="$W/qstate" PATH="$W/qbin:$W/bin:$PATH" bash "$S" "$@") > "$W/log" 2>&1; }
T="$(dirname "$S")/../fix-issue/codex-quota.json"; r5="$(jq .refuse.five_hours "$T")" b5="$(jq .beside.five_hours "$T")"
made() { find "$W/designs/o__r" -mindepth 1 -maxdepth 1 | wc -l; }
left 90 85; Q dir 448; expect "enough of the second reviewer's quota" 0 $?
ok "both limits are shown before the place" 'grep -q "^quota: Second reviewer (Codex): 90 % left for five hours, back .*; 85 % left for the week, back " "$W/log" && [ "$(tail -n 1 "$W/log" | cut -c 1-11)" = "directory: " ]'
before="$(made)"; left $((r5 - 1)) 85; Q dir 448; expect "too little of it: no design starts" 16 $?
ok "no place is made, and why is said, with the limit" '[ "$(made)" = "$before" ] && grep -q "^quota: REFUSED: $((r5 - 1)) % left for five hours" "$W/log" && grep -q "^design: .*--low-quota" "$W/log"'
Q dir 448 --low-quota; expect "the maintainer's option starts it all the same" 0 $?
ok "and says so" 'grep -q "^quota: WARNING: " "$W/log" && grep -q "^directory: " "$W/log"'
Q dir --low-quota; expect "the option without an issue" 0 $?
Q dir 448 449; expect "one issue only" 2 $?
# A launch that claude-agent holds for this product, when the quota does not carry two
mkdir -p "$W/qstate/agent-delivery/locks/o--r"; sleep 60 & live=$!
jq -n --argjson p "$live" --arg s "$(sed 's/^.*) //' "/proc/$live/stat" | cut -d ' ' -f 20)" '{pid: $p, started: $s}' > "$W/qstate/agent-delivery/locks/o--r/554.json"
left $((b5 - 1)) 85; Q dir 448; expect "work under way for the product, and not enough for two: it starts" 0 $?
ok "and warns, with the work that is under way" 'grep -q "^quota: WARNING: .*#554" "$W/log"'
left 95 95; Q dir 448; ok "enough for two: the work under way is still named" 'grep -q "^quota: Also under way: #554" "$W/log" && ! grep -q WARNING "$W/log"'
kill "$live" 2> /dev/null; wait "$live" 2> /dev/null
ok "no model of the reviewer was called for it" '[ ! -e "$W/codex.model" ]'
unset AGENT_DESIGNS_DIR
end_suite
