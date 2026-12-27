#!/usr/bin/env bash
# Tests for codex-quota.sh and codex-quota.json (issue #72): what is left of the second reviewer's quota, read from the CLI
# without a model, and what it lets start. A stub stands in for the CLI: it answers `--version` and `app-server`, and
# writes in $W/model-calls whatever else it is asked, which no test may cause.
#
#   bash plugins/agent-delivery/skills/fix-issue/codex-quota.test.sh      # from the repository root
set -u
HERE="$(cd "$(dirname "$(realpath "$0")")" && pwd)"
Q="$HERE/codex-quota.sh"
W="$(mktemp -d)"; trap 'rm -rf "$W"' EXIT
export XDG_STATE_HOME="$W/state" TMPDIR="$W/tmp" TZ=UTC CODEX_QUOTA_SECONDS=3 STUB_DIR="$W"
mkdir -p "$TMPDIR" "$W/bin"; PATH="$W/bin:$PATH"
pass=0; fail=0
ok() { if eval "$2"; then echo "PASS $1"; pass=$((pass+1)); else echo "FAIL $1"; fail=$((fail+1)); [ ! -f "$W/out" ] || sed 's/^/    /' "$W/out"; fi; }
expect() { ok "$1 (exit $2)" "[ $2 = $3 ]"; }

cat > "$W/bin/codex" <<'STUB'
#!/usr/bin/env bash
case "${1:-}" in
  --version) echo "codex-cli ${STUB_VERSION:-0.180.0}"; exit ;;
  app-server) ;;
  *) echo "$*" >> "$STUB_DIR/model-calls"; exit 1 ;;
esac
echo x >> "$STUB_DIR/reads"; pwd > "$STUB_DIR/cwd"
while IFS= read -r line; do
  id="$(jq -r '.id // empty' <<< "$line")"
  case "$(jq -r .method <<< "$line")" in
    initialize) echo '{"method":"configWarning","params":{"summary":"a warning"}}'; echo "not json at all"; echo "{\"id\":$id,\"result\":{\"userAgent\":\"stub\"}}" ;;
    account/rateLimits/read)
      [ "${STUB_SILENT:-}" != 1 ] || { sleep 30; exit; }
      echo '{"method":"account/rateLimits/updated","params":{}}'; jq -c --argjson id "$id" '. + {id: $id}' "$STUB_DIR/answer.json" ;;
  esac
done
STUB
chmod +x "$W/bin/codex"
NOW="$(date +%s)"; IN2H=$((NOW + 7200)); IN3D=$((NOW + 259200))
# answer <used of five hours, or -> <used of the week, or ->: what the CLI says, with an account's identifier that nothing may repeat
answer() {
  jq -n --arg a "$1" --arg b "$2" --argjson t1 "$IN2H" --argjson t2 "$IN3D" '
    def w($u; $m; $t): if $u == "-" then null else {usedPercent: ($u | tonumber), windowDurationMins: $m, resetsAt: $t} end;
    {result: {accountId: "acct-SECRET-1", rateLimits: {limitId: "codex", primary: w($a; 300; $t1), secondary: w($b; 10080; $t2)}}}' > "$W/answer.json"
}
read_q() { bash "$Q" read > "$W/out" 2> "$W/err"; }
check() { bash "$Q" check "$@" > "$W/out" 2> "$W/err"; }
reads() { if [ -f "$W/reads" ]; then grep -c . "$W/reads"; else echo 0; fi; }

# ---- the reading ----------------------------------------------------------------------------------------------------
answer 44 21; read_q; expect "both limits are read" 0 $?
ok "what is left of each, and when it comes back" 'jq -e --argjson a "$IN2H" --argjson b "$IN3D" ".five_hours == {left: 56, back: \$a} and .week == {left: 79, back: \$b} and .unknown == null and (.at | type) == \"number\"" "$W/out" > /dev/null'
ok "an account's identifier is never written" '! grep -rq "acct-SECRET" "$W/out" "$W/err" "$W/state" 2> /dev/null'
ok "the CLI is not run in the repository" '[ "$(cat "$W/cwd")" != "$PWD" ]'
# The slots are no windows: a window is told by its length
jq '.result.rateLimits |= {primary: .secondary, secondary: .primary}' "$W/answer.json" > "$W/a2" && mv "$W/a2" "$W/answer.json"
read_q; ok "a window is told by its length, not by its slot" 'jq -e ".five_hours.left == 56 and .week.left == 79" "$W/out" > /dev/null'
answer - 21; read_q; ok "one window alone is read, the other is null" 'jq -e ".five_hours == null and .week.left == 79 and .unknown == null" "$W/out" > /dev/null'
answer - -; read_q; expect "no window at all is said, not failed" 0 $?
ok "and nothing is known" 'jq -e ".five_hours == null and .week == null and (.unknown | test(\"neither window\"))" "$W/out" > /dev/null'
answer 130 -7; read_q; ok "a percentage beyond its bounds is brought back within them" 'jq -e ".five_hours.left == 0 and .week.left == 100" "$W/out" > /dev/null'
echo '{"error":{"code":-32600,"message":"codex account authentication required to read rate limits"}}' > "$W/answer.json"
read_q; ok "no login: not known, and why" 'jq -e ".unknown == \"Codex is not logged in\"" "$W/out" > /dev/null'
echo '{"error":{"code":-32601,"message":"method not found for acct-SECRET-1"}}' > "$W/answer.json"
read_q; ok "another error: not known, with its code and not its words" 'jq -e ".unknown | test(\"-32601\")" "$W/out" > /dev/null && ! grep -q SECRET "$W/out"'
echo '{"result":{"rateLimits":{"primary":{"usedPercent":"many","windowDurationMins":300}}}}' > "$W/answer.json"
read_q; ok "an answer that cannot be read: not known" 'jq -e ".unknown | test(\"cannot be read\")" "$W/out" > /dev/null'
answer 44 21
STUB_VERSION=0.181.0-alpha.2 read_q; ok "a later CLI is asked, whatever follows its three numbers" 'jq -e ".five_hours.left == 56" "$W/out" > /dev/null'
before="$(reads)"; STUB_VERSION=0.179.4 read_q; expect "an old CLI is said, not failed" 0 $?
ok "it is not asked at all" 'jq -e ".unknown | test(\"0.179.4\")" "$W/out" > /dev/null && [ "$(reads)" = "$before" ]'
STUB_VERSION=0.0.0-stub read_q; ok "nor is a stand-in of the other suites" 'jq -e ".unknown != null" "$W/out" > /dev/null && [ "$(reads)" = "$before" ]'
began="$(date +%s)"; STUB_SILENT=1 read_q; took=$(( $(date +%s) - began ))
ok "no answer: not known, within the seconds it is given ($took s)" 'jq -e ".unknown | test(\"no answer\")" "$W/out" > /dev/null && [ "$took" -le 8 ]'
PATH="$(dirname "$(command -v jq)"):/usr/bin:/bin" bash "$Q" read > "$W/out" 2> "$W/err"
ok "no CLI: not known" 'jq -e ".unknown | test(\"not found\")" "$W/out" > /dev/null'

# ---- what it lets start ---------------------------------------------------------------------------------------------
T="$HERE/codex-quota.json"
ok "the thresholds are in one file, said provisional, the refusal below the warning" 'jq -e ".provisional == true and ([.refuse, .warn, .beside] | all(.five_hours > 0 and .week > 0)) and .refuse.five_hours < .warn.five_hours and .refuse.week < .warn.week and .warn.five_hours <= .beside.five_hours and .warn.week <= .beside.week" "$T" > /dev/null'
r5="$(jq .refuse.five_hours "$T")" w5="$(jq .warn.five_hours "$T")" b5="$(jq .beside.five_hours "$T")" rw="$(jq .refuse.week "$T")"
answer 10 10; check; expect "enough left" 0 $?
ok "both are shown, with when each comes back" 'grep -q "90 % left for five hours, back " "$W/out" && grep -q "90 % left for the week, back " "$W/out" && ! grep -qE "WARNING|REFUSED" "$W/out"'
ok "a return is shown with its date: a week is not told by a weekday" 'grep -qF "left for five hours, back $(date -d "@$IN2H" "+%a %-d %b %H:%M %Z");" "$W/out" && grep -qF "left for the week, back $(date -d "@$IN3D" "+%a %-d %b %H:%M %Z")" "$W/out"'
answer $((100 - w5 + 1)) 10; check; expect "below the warning" 0 $?
ok "it warns, and names the limit" 'grep -q "^WARNING: .*five hours" "$W/out" && ! grep -q REFUSED "$W/out"'
answer $((100 - r5 + 1)) 10; check; expect "below the refusal" 16 $?
ok "it refuses, names the limit and the option" 'grep -q "^REFUSED: .*five hours" "$W/out" && grep -q -- "--low-quota" "$W/out"'
answer 10 $((100 - rw + 1)); check; expect "the week alone refuses too" 16 $?
ok "and is named" 'grep -q "^REFUSED: .*the week" "$W/out"'
check --low-quota; expect "the option starts all the same" 0 $?
ok "and says so" 'grep -q "^WARNING: .*--low-quota" "$W/out"'
answer $((100 - b5 + 1)) 10; check; expect "enough for one" 0 $?
ok "nothing is said when nothing else is under way" '! grep -qE "WARNING|REFUSED" "$W/out"'
check --beside "#554 #293"; expect "work under way, and not enough for two" 0 $?
ok "it warns and names the work" 'grep -q "^WARNING: .*#554 #293" "$W/out"'
answer - $((100 - rw + 1)); check; expect "one window alone decides" 16 $?
ok "and the other is said not known" 'grep -q "five hours: not known" "$W/out"'
STUB_VERSION=0.170.0 check; expect "a quota that is not known refuses nothing" 0 $?
ok "and is said" 'grep -q "not known: " "$W/out" && grep -q "0.170.0" "$W/out"'
bash "$Q" check --what > "$W/out" 2>&1; expect "an unknown option" 2 $?

# The work that the launcher holds for a product, and the calls to the reviewer on this computer
answer $((100 - b5 + 1)) 10
mkdir -p "$XDG_STATE_HOME/agent-delivery/locks/o--r"
started() { sed 's/^.*) //' "/proc/$1/stat" | cut -d ' ' -f 20; }
sleep 60 & live=$!
jq -n --argjson p "$live" --arg s "$(started $live)" '{pid: $p, started: $s, issue: 12}' > "$XDG_STATE_HOME/agent-delivery/locks/o--r/12.json"
jq -n '{pid: 999999, started: "1", issue: 13}' > "$XDG_STATE_HOME/agent-delivery/locks/o--r/13.json"
check --repository o/r; ok "a launch that is alive counts as work under way, a dead one does not" 'grep -q "^WARNING: .*#12" "$W/out" && ! grep -q "#13" "$W/out"'
check --repository o/other; ok "another product's does not" '! grep -q WARNING "$W/out"'
kill "$live" 2> /dev/null; wait "$live" 2> /dev/null

# ---- around a call --------------------------------------------------------------------------------------------------
answer 44 21; bash "$Q" begin $$ > "$W/out" 2>&1; expect "the start of a call is kept" 0 $?
answer $((100 - b5 + 1)) 10; check; ok "a call under way on this computer counts as work under way" 'grep -q "^WARNING: .*a call to the second reviewer" "$W/out"'
answer 47 22; bash "$Q" end $$ > "$W/out" 2> "$W/err"; expect "the end of a call" 0 $?
ok "it gives both pairs, and may serve to say what a call costs" 'jq -e ".before.five_hours.left == 56 and .after.five_hours.left == 53 and .before.week.left == 79 and .after.week.left == 78 and .beside == false and .window_back == false and .usable == true" "$W/out" > /dev/null'
ok "and leaves nothing behind" '[ -z "$(ls "$XDG_STATE_HOME/agent-delivery/codex-calls" 2> /dev/null)" ]'
# Another call at the same time, and a window that came back
answer 44 21; bash "$Q" begin $$ > /dev/null 2>&1
sleep 60 & other=$!; bash "$Q" begin "$other" > /dev/null 2>&1
answer 47 22; bash "$Q" end $$ > "$W/out" 2> "$W/err"
ok "another call meanwhile: said, and the measure is not used for one call" 'jq -e ".beside == true and .usable == false" "$W/out" > /dev/null'
kill "$other" 2> /dev/null; wait "$other" 2> /dev/null
answer 44 21; bash "$Q" begin $$ > /dev/null 2>&1
sleep 60 & other=$!; bash "$Q" begin "$other" > /dev/null 2>&1; bash "$Q" end "$other" > /dev/null 2>&1; kill "$other" 2> /dev/null; wait "$other" 2> /dev/null
answer 47 22; bash "$Q" end $$ > "$W/out" 2> "$W/err"
ok "another call that began and ended within this one is seen too" 'jq -e ".beside == true and .usable == false" "$W/out" > /dev/null'
answer 44 21; bash "$Q" begin $$ > /dev/null 2>&1; answer 2 22; bash "$Q" end $$ > "$W/out" 2> "$W/err"
ok "a window that came back: said, and not used either" 'jq -e ".window_back == true and .usable == false" "$W/out" > /dev/null'
ok "the call of a process that died is forgotten" '[ -z "$(ls "$XDG_STATE_HOME/agent-delivery/codex-calls" 2> /dev/null)" ]'
STUB_VERSION=0.1.0 bash "$Q" begin $$ > /dev/null 2>&1; STUB_VERSION=0.1.0 bash "$Q" end $$ > "$W/out" 2> "$W/err"
ok "not known at both ends: nulls, never a zero" 'jq -e ".before.five_hours == null and .after.week == null and .usable == false and .window_back == null" "$W/out" > /dev/null'
bash "$Q" end 4242 > "$W/out" 2> "$W/err"; ok "an end without a start gives what it can" 'jq -e ".before == null and .usable == false" "$W/out" > /dev/null'

ok "no model was ever called" '[ ! -e "$W/model-calls" ]'
ok "nothing was written on the standard error by a reading" '[ ! -s "$W/err" ]'
echo "== $pass passed, $fail failed"; [ "$fail" -eq 0 ]
