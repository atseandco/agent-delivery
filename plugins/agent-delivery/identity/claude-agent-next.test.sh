#!/usr/bin/env bash
# Tests `claude-agent.sh next` (atseandco/agent-delivery#48): the next piece of work, started in a free workspace after a yes. The stable copy
# is a temporary one that holds the real scripts of the board; gh, claude and doppler are stand-ins, the remote a repository on disk, and
# `script` (util-linux) gives the command the terminal that it asks for. Nothing reaches GitHub, Doppler or Claude.
#
#   bash plugins/agent-delivery/identity/claude-agent-next.test.sh   # from the repository root
set -u
# Each section has a world of its own and runs beside the others: this file starts itself once for each
SECTIONS=11
if [ $# -eq 0 ]; then
  all="$(mktemp -d)"; trap 'rm -rf "${all:?}"' EXIT
  for ((k = 1; k <= SECTIONS; k++)); do bash "$0" "$k" > "$all/$k" 2>&1 & done; wait
  for ((k = 1; k <= SECTIONS; k++)); do sed '$d' "$all/$k"; tail -n 1 "$all/$k" | grep -E '^== [0-9]+ passed, [0-9]+ failed$' || { tail -n 1 "$all/$k"; echo "FAIL section $k did not end"; echo "== 0 passed, 1 failed"; }; done > "$all/said"
  # A helper that is missing would skip its tests in silence
  if grep 'command not found' "$all/said" > "$all/lost"; then sed 's/^/FAIL /' "$all/lost" >> "$all/said"; echo "== 0 passed, 1 failed" >> "$all/said"; fi
  grep -v '^== ' "$all/said"
  awk '/^== / { p += $2; f += $4 } END { printf "== %d passed, %d failed\n", p, f; exit f > 0 }' "$all/said"; exit
fi
. "$(dirname "$(realpath "$0")")/next-fixtures.sh"

no() { expect "$1: refused" "1 " "$(nx yes shop --issue "$2") $(ran)"; holds "$1: said" "$3"; expect "$1: no lock" "" "$(ls "$LOCKS" 2> /dev/null | grep -v "${4:-^$}")"; }
sleep 100 & BG+=($!); SL=$!   # a process that lives as long as its section

# 1. The first item, in the first free workspace, brought up to date
section_1() {
fresh; expect "started: claude's exit code" 0 "$(nx yes shop)"
expect "started: the first item, in the first workspace, with its command as the first prompt" "shop-dv1|/agent-delivery:fix-issue 4" "$(ran)"
expect "started: on an up-to-date main" "$(git -C "$W/src" rev-parse HEAD)" "$(git -C "$P/shop-dv1" rev-parse HEAD)"
holds "shown: the workspace" "shop-dv1"; holds "shown: the item" "#4 First"; holds "shown: the command" "/agent-delivery:fix-issue 4"
expect "the lock is there while the session runs" 4.json "$(cat "$W/locks.seen")"; expect "and freed when it ends" "" "$(ls "$LOCKS")"
fresh; echo 7 > "$W/claude.exit"; expect "claude's exit code is given back" 7 "$(nx y shop)"; expect "the lock is freed then too" "" "$(ls "$LOCKS")"
fresh; expect "a no: nothing starts" "1 " "$(nx no shop) $(ran)"; expect "a no: no lock" "" "$(ls "$LOCKS" 2> /dev/null)"
fresh; expect "no answer: nothing starts" "1 " "$(nx "" shop) $(ran)"
fresh; (cd "$W" && yes | bash "$LAUNCHER" next shop) > "$W/out" 2>&1; expect "without a terminal: refused, nothing read" "1  0" "$? $(ran) $(ls "$LOCKS" 2> /dev/null | wc -l)"; holds "without a terminal: said" "from a terminal"
fresh; expect "an issue is chosen" "0 shop-dv1|/agent-delivery:fix-issue 5" "$(nx yes shop --issue 5) $(ran)"
expect "usage: no name" 2 "$(nx yes)"; expect "usage: a name that the table does not hold" 2 "$(nx yes shoe)"; expect "usage: not a number" 2 "$(nx yes shop --issue x)"; expect "usage: something else" 2 "$(nx yes shop --force)"
}

# 2. A workspace that is not free
section_2() {
busy() { # <name> <words>: the first workspace is passed over, and why is said
  expect "$1: the next workspace is taken" "0 shop-dv2|/agent-delivery:fix-issue 4" "$(nx yes shop) $(ran)"; holds "$1: said" "$2"; }
fresh; echo x > "$P/shop-dv1/new"; busy "not clean" "shop-dv1 is not free: its work tree is not clean: new"
fresh; git -C "$P/shop-dv1" switch -qc feat/x; busy "on another branch" "shop-dv1 is not free: it is on feat/x, not on main"
fresh; git -C "$P/shop-dv1" switch -qc feat/x; pull "Refs #9" feat/x; busy "a pull request waits on its branch" "it is on feat/x, whose pull request #80 is open"
fresh; git -C "$P/shop-dv1" branch feat/x; pull "Refs #9" feat/x; busy "back on main, the pull request of its branch still waits" "its branch feat/x has an open pull request, #80"
fresh; git -C "$P/shop-dv1" checkout -q --detach; busy "a detached HEAD" "shop-dv1 is not free: it is on no branch"
fresh; jq -n --arg d "$P/shop-dv1" '[{cwd: $d, pid: 4242}]' > "$W/agents.json"; busy "an open session" "a Claude Code session is open in it (process 4242)"
fresh; git -C "$P/shop-dv1" commit -q --allow-empty -m own; busy "a commit of its own" "shop-dv1 is not free: "
fresh; git -C "$P/shop-dv1" config --unset credential.https://github.com.helper; busy "without its identity" "github-app-token.sh setup"
fresh; echo x > "$P/shop-dv1/new"; echo x > "$P/shop-dv2/new"; expect "none is free" "1 " "$(nx yes shop) $(ran)"; holds "none is free: said" "no workspace of shop is free"
fresh; touch "$W/token-fails"; expect "an identity that cannot be obtained" "1 " "$(nx yes shop) $(ran)"
}

# 3. An issue that cannot start
section_3() {
fresh; { issue 4 First "$AREA"none '.issue_dependencies_summary = {blocked_by: 1}'; issue 5 Second "$AREA"none; } | issues; echo '[{"number": 3, "state": "open", "repository_url": "https://x.invalid/repos/o/r"}]' | put repos/o/r/issues/4/dependencies/blocked_by
no "blocked" 4 "waits for #3"
fresh; echo '[{"user": {"login": "bot"}, "body": "Run stopped: review"}, {"user": {"login": "bot"}, "body": "Run stopped: failure"}]' | put repos/o/r/issues/4/comments; no "at its attempts" 4 "2 attempts out of 2"
fresh; pull "Closes #4" feat/x; no "a pull request closes it" 4 "#80"
fresh; no "not an open issue" 77 "#77 is not an open item"
fresh; sleep 60 & BG+=($!); lock 4 shop-dv2 $!; no "taken by another launch" 4 "#4 is taken: started in shop-dv2" 4.json
expect "taken: the next item is started, and it is said" "0 shop-dv1|/agent-delivery:fix-issue 5" "$(nx yes shop) $(ran)"; holds "taken: said" "#4 is taken"
expect "taken: its lock is left alone" "4.json" "$(ls "$LOCKS")"
fresh; lock 9 shop-dv1 $!; expect "a workspace that a launch holds is not free" "0 shop-dv2|/agent-delivery:fix-issue 4" "$(nx yes shop) $(ran)"
fresh; mkdir -p "$P/shop-dv2/.claude/logs/runs"; echo '{"status": "open", "issue": 4, "session_id": "s"}' > "$P/shop-dv2/.claude/logs/runs/run-s-1.json"; jq -n --arg d "$P/shop-dv2" '[{cwd: $d, pid: 4242}]' > "$W/agents.json"
no "taken by a run that was started by hand" 4 "#4 is taken: a run is open in shop-dv2"
echo '[]' > "$W/agents.json"; expect "a run file whose session has ended takes nothing" "0 shop-dv1|/agent-delivery:fix-issue 4" "$(nx yes shop) $(ran)"
}

# 4. Protected paths, by the forecast of the issue
section_4() {
paths() { fresh; { issue 4 First "- Code areas (forecast): $1"$'\n- Shared resources (forecast): none' '.user.login = "bot"'; issue 5 Second "$AREA"none; } | issues; approve "" ; }
approve() { jq -n --arg b "$1" '{data: {repository: {issue: {url: "u4", body: "x", author: {__typename: "User", login: "other"}, editor: null, lastEditedAt: null, comments: {pageInfo: {hasNextPage: false, endCursor: null},
    nodes: (if $b == "" then [] else [{url: "c1", body: $b, author: {__typename: "User", login: "maint"}, editor: null, lastEditedAt: null}] end)}}}}}' > "$W/api/graphql.json"
  jq -n --arg b "$1" 'if $b == "" then [] else [{user: {login: "maint"}, body: $b}] end' | put repos/o/r/issues/4/comments; }
paths '`infra/m.tf`'; no "a protected file that is not approved" 4 "not open: infra/m.tf"
holds "a protected file that is not approved: the comment to post" "Approved (ADR-ORG-009 §4)"
expect "not approved: the next item is started" "0 shop-dv1|/agent-delivery:fix-issue 5" "$(nx yes shop) $(ran)"
paths '`infra/m.tf`'; approve $'Approved\n- `infra/m.tf`'; expect "a protected file that is approved" "0 shop-dv1|/agent-delivery:fix-issue 4" "$(nx yes shop --issue 4) $(ran)"
paths '`src/db/**`'; no "a protected directory of which nothing is approved" 4 "src/db/**"
paths '`src/db/`'; approve $'Approved\n- `src/db/2-<name>.sql`'; expect "a protected directory of which a new file is approved" "0 shop-dv1|/agent-delivery:fix-issue 4" "$(nx yes shop --issue 4) $(ran)"
paths '`src/**`'; expect "an area that holds a protected file among others starts" "0 shop-dv1|/agent-delivery:fix-issue 4" "$(nx yes shop --issue 4) $(ran)"; holds "and it is said" "src/** holds protected paths too"
paths '`infra/m.tf`'; jq '.body |= sub("\n- Shared resources[^\n]*"; "")' "$W/api/repos_o_r_issues_4.json" > "$W/x" && cp "$W/x" "$W/api/repos_o_r_issues_4.json"
no "a protected file, though the line of the resources is missing" 4 "not open: infra/m.tf"
fresh '.protected_paths[0].patterns = ["infra/*"]'; { issue 4 First '- Code areas (forecast): `infra/**`
- Shared resources (forecast): none'; } | issues; approve ""
expect "a directory of which only the first level is protected starts" "0 shop-dv1|/agent-delivery:fix-issue 4" "$(nx yes shop) $(ran)"; holds "and it is said" "infra/** holds protected paths too"
fresh '.protected_paths[0].patterns = ["infra/m*.tf"]'; { issue 4 First '- Code areas (forecast): `infra/m**.tf`
- Shared resources (forecast): none'; } | issues; approve ""; no "a glob of which every path is protected" 4 "all of infra/m**.tf is protected"
fresh; { issue 4 First "no forecast"; } | issues; expect "an issue without a forecast starts" "0 shop-dv1|/agent-delivery:fix-issue 4" "$(nx yes shop) $(ran)"; holds "and it is said" "does not say its code areas"
}

# 5. The limits of the profile
section_5() {
fresh '.launch_limits = {in_progress: 1}'; lock 9 shop-dv2 $SL; expect "work in progress at its limit" "1 " "$(nx yes shop) $(ran)"; holds "work in progress: said" "1 of 1 under way: #9"
fresh '.launch_limits = {in_progress: 1}'; pull "Closes #9" feat/x; expect "an open pull request that closes an issue is work in progress" "1 " "$(nx yes shop) $(ran)"
fresh '.launch_limits = {in_progress: 2}'; lock 9 shop-dv2 $SL; expect "below the limit" "0 shop-dv1|/agent-delivery:fix-issue 4" "$(nx yes shop) $(ran)"
shared() { fresh '.launch_limits = {exclusive: ["staging"]}'; { issue 4 First "$AREA$1"; issue 5 Second "$AREA"none; issue 9 Other "$AREA$2"; } | issues; lock 9 shop-dv2 $SL; }
shared staging "port, staging"; no "an exclusive resource that is taken" 4 "staging is taken by #9" 9.json
expect "an exclusive resource: the next item is started" "0 shop-dv1|/agent-delivery:fix-issue 5" "$(nx yes shop) $(ran)"
shared staging staging; jq '.body |= sub("- Code areas[^\n]*\n"; "")' "$W/api/repos_o_r_issues_9.json" > "$W/x" && cp "$W/x" "$W/api/repos_o_r_issues_9.json"
no "an exclusive resource, though the line of the areas is missing" 4 "staging is taken by #9" 9.json
fresh '.launch_limits = {in_progress: 1}'; linked 9; expect "a pull request linked by hand counts as work in progress" "1 " "$(nx yes shop) $(ran)"; holds "a pull request linked by hand: said" "1 of 1 under way: #9"
fresh; linked 4; no "a pull request linked by hand closes it" 4 "#4 is taken: the open pull request #81 closes it"
shared port port; expect "a shared resource that is not exclusive" "0 shop-dv1|/agent-delivery:fix-issue 4" "$(nx yes shop) $(ran)"
}

# 6. A lock left by a session that died
section_6() {
sleep 0 & DEAD=$!; wait $DEAD
fresh; lock 4 shop-dv2 $DEAD; expect "a dead lock: a no leaves it" "1  4.json" "$(nx no shop) $(ran) $(ls "$LOCKS")"; holds "a dead lock: said, before the question" "left by a session that died"
expect "a dead lock: a yes takes its place" "0 shop-dv1|/agent-delivery:fix-issue 4" "$(nx yes shop) $(ran)"; expect "a dead lock: gone at the end" "" "$(ls "$LOCKS")"
fresh; lock 4 shop-dv2 $SL; jq '.started = "1"' "$LOCKS/4.json" > "$W/x" && cp "$W/x" "$LOCKS/4.json"; nx no shop > /dev/null; holds "a process number that another program has now is a dead lock" "left by a session that died"
fresh; lock 4 shop-dv2 $DEAD; jq -n --arg d "$P/shop-dv2" '[{cwd: $d, pid: 4242}]' > "$W/agents.json"; no "the launcher died, the session did not" 4 "#4 is taken" 4.json
fresh; mkdir -p "$LOCKS"; echo "{" > "$LOCKS/4.json"; no "a lock that cannot be read" 4 "cannot be read" 4.json
}

# 6b. A signal that reaches the launcher alone
section_9() {
fresh; touch "$W/hold"; (nx yes shop > "$W/rc") & A=$!
for _ in $(seq 100); do [ ! -s "$W/claude.runs" ] || break; sleep 0.1; done
kill -TERM "$(jq .pid "$LOCKS/4.json")"; sleep 1
expect "a signal to the launcher: the lock stays while the session goes on" 4.json "$(ls "$LOCKS")"
rm "$W/hold"; wait $A; expect "a signal to the launcher: the lock is freed when the session ends" "" "$(ls "$LOCKS")"
}

# 6c. What changes while the question waits
section_10() {
meanwhile() { expect "$1: nothing starts" "1 " "$(MEANWHILE="$2" nx yes shop --issue 4) $(ran)"; holds "$1: said" "$3"; expect "$1: no lock" "" "$(ls "$LOCKS")"; }
fresh; meanwhile "a pull request closes the issue" 'pull "Closes #4" feat/x' "#80"
fresh; meanwhile "the issue is blocked" '{ issue 4 First "$AREA"none ".issue_dependencies_summary = {blocked_by: 1}"; } | issues; echo "[{\"number\": 3, \"state\": \"open\", \"repository_url\": \"https://x.invalid/repos/o/r\"}]" | put repos/o/r/issues/4/dependencies/blocked_by' "waits for #3"
fresh '.launch_limits = {in_progress: 1}'; meanwhile "another issue reaches the limit" 'pull "Closes #9" feat/x' "1 of 1 under way: #9"
fresh; meanwhile "a commit on main" 'git -C "$P/shop-dv1" commit -q --allow-empty -m own' "shop-dv1 is no longer free"
fresh; git -C "$P/shop-dv1" branch feat/y; meanwhile "a pull request is opened from another of its branches" 'pull "Refs #9" feat/y' "its branch feat/y has an open pull request, #80"
fresh; meanwhile "a file is changed while GitHub is read" 'echo "echo x > $P/shop-dv1/new" > "$W/then"' "its work tree is not clean: new"
fresh; meanwhile "a commit is made while GitHub is read" 'echo "git -C $P/shop-dv1 commit -q --allow-empty -m own" > "$W/then"' "shop-dv1 is no longer free"
fresh; mkdir -p "$LOCKS"; (exec 8> "$LOCKS/.guard"; flock 8; touch "$W/guarded"; while [ -e "$W/guarded" ]; do sleep 0.1; done) & for _ in $(seq 50); do [ ! -e "$W/guarded" ] || break; sleep 0.1; done
old="$(git -C "$P/shop-dv1" rev-parse HEAD)"; (nx yes shop --issue 5 > "$W/rc") & A=$!; sleep 3; lock 4 shop-dv1 $SL; rm "$W/guarded"; wait $A
expect "a workspace that another launch takes meanwhile is not brought up to date beneath it" "$old 0 shop-dv2|/agent-delivery:fix-issue 5" "$(git -C "$P/shop-dv1" rev-parse HEAD) $(cat "$W/rc") $(ran)"
}

# 11. What is left of the second reviewer's quota (atseandco/agent-delivery#72)
section_11() {
T="$PLUG/skills/fix-issue/codex-quota.json"; r5="$(jq .refuse.five_hours "$T")" b5="$(jq .beside.five_hours "$T")" rw="$(jq .refuse.week "$T")"
fresh; expect "a quota that is not known refuses nothing" "0 shop-dv1|/agent-delivery:fix-issue 4" "$(nx yes shop) $(ran)"; holds "not known: said before the question" "Quota     : Second reviewer (Codex): quota not known"
fresh; left 90 85; expect "enough left: it starts" "0 shop-dv1|/agent-delivery:fix-issue 4" "$(nx yes shop) $(ran)"
holds "both limits are shown" "Quota     : Second reviewer (Codex): 90 % left for five hours, back "; holds "the week too" "85 % left for the week, back "
expect "shown before the question" yes "$(awk '/Quota     :/ { q = NR } /Start it/ { s = NR } END { print (q && s && q < s) ? "yes" : "no" }' "$W/out")"
expect "an account's identifier is never shown" 0 "$(grep -c SECRET "$W/out")"
fresh; left $((r5 - 1)) 85; expect "too little of five hours: nothing starts, and nothing is asked" "1  0" "$(nx yes shop) $(ran) $(grep -c 'Start it' "$W/out")"
holds "refused: the limit is named" "$((r5 - 1)) % left for five hours, below $r5 %"; holds "refused: how to start all the same" "claude-agent next shop --issue 4 --low-quota"; expect "refused: no lock" "" "$(ls "$LOCKS" 2> /dev/null)"
fresh; left 90 $((rw - 1)); expect "too little of the week: nothing starts" "1 " "$(nx yes shop) $(ran)"; holds "the week is named" "$((rw - 1)) % left for the week, below $rw %"
fresh; left $((r5 - 1)) 85; expect "the option: it starts all the same" "0 shop-dv1|/agent-delivery:fix-issue 4" "$(nx yes shop --low-quota) $(ran)"; holds "the option: said" "WARNING: "
fresh; left $((b5 - 1)) 85; expect "enough for one: it starts" 0 "$(nx yes shop)"; expect "and nothing is warned of" 0 "$(grep -c WARNING "$W/out")"
fresh; left $((b5 - 1)) 85; lock 5 shop-dv2 "$SL"; expect "other work under way, and not enough for two: it still starts" "0 shop-dv1|/agent-delivery:fix-issue 4" "$(nx yes shop --issue 4) $(ran)"
holds "the work under way is named" "is under way: #5"
expect "no model of the reviewer was called" no "$([ -e "$W/codex.model" ] && echo yes || echo no)"
}

# 7. Two launches at the same moment, each answered at once
section_7() {
fresh; touch "$W/hold"; issue 4 First "$AREA"none | issues
(OUT="$W/a" nx yes shop > "$W/a.rc") & A=$!; (OUT="$W/b" nx yes shop > "$W/b.rc") & B=$!
for _ in $(seq 500); do [ ! -s "$W/a.rc" ] && [ ! -s "$W/b.rc" ] || break; sleep 0.1; done; rm "$W/hold"; wait $A $B   # the session lasts until the other launch has ended
expect "two launches: one starts" "0 1" "$(sort "$W/a.rc" "$W/b.rc" | paste -sd ' ' -)"; expect "two launches: one session" 1 "$(grep -c . "$W/claude.runs")"
cat "$W/a" "$W/b" > "$W/out"; holds "two launches: the other one says it" "#4 is taken"
}

# 8. A workspace whose identity comes through doppler
section_8() {
fresh; git clone -q "$W/origin.git" "$P/till-dv1"; expect "doppler: started" "0 till-dv1|/agent-delivery:fix-issue 4" "$(nx yes till) $(ran)"
expect "doppler: every call without its fallback" "" "$(grep -v "^run --no-fallback --project project --config prd -- " "$W/doppler.calls")"
}

"section_$1"
echo "== $pass passed, $fail failed"
[ "$fail" -eq 0 ]
