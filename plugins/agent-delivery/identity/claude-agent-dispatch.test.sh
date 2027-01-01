#!/usr/bin/env bash
# Tests `claude-agent.sh dispatch` (atseandco/agent-delivery#49): the work that goes on without anyone watching. The world is that of the tests of
# `next` (next-fixtures.sh); `claude -p` is a stand-in that plays a session, and stat, id, sudo and docker are stand-ins too, since a test can
# create no file of root. Nothing reaches GitHub, Doppler, Docker or Claude, and no session is started.
#
#   bash plugins/agent-delivery/identity/claude-agent-dispatch.test.sh   # from the repository root
set -u
# Each section has a world of its own and runs beside the others: this file starts itself once for each
SECTIONS=25
if [ $# -eq 0 ]; then
  all="$(mktemp -d)"; trap 'rm -rf "${all:?}"' EXIT
  # As many at once as there are processors: beyond that they only wait for each other
  for ((k = 1; k <= SECTIONS; k++)); do
    [ "$(jobs -rp | wc -l)" -lt "$(nproc)" ] || wait -n
    bash "$0" "$k" > "$all/$k" 2>&1 &
  done; wait
  for ((k = 1; k <= SECTIONS; k++)); do sed '$d' "$all/$k"; tail -n 1 "$all/$k" | grep -E '^== [0-9]+ passed, [0-9]+ failed$' || { tail -n 1 "$all/$k"; echo "FAIL section $k did not end"; echo "== 0 passed, 1 failed"; }; done > "$all/said"
  if grep 'command not found' "$all/said" > "$all/lost"; then sed 's/^/FAIL /' "$all/lost" >> "$all/said"; echo "== 0 passed, 1 failed" >> "$all/said"; fi
  grep -v '^== ' "$all/said"
  awk '/^== / { p += $2; f += $4 } END { printf "== %d passed, %d failed\n", p, f; exit f > 0 }' "$all/said"; exit
fi
. "$(dirname "$(realpath "$0")")/next-fixtures.sh"
unset AGENT_DELIVERY_SESSION AGENT_DELIVERY_DISPATCH
export PLUG
STATE="$HOME/.local/state/agent-delivery/dispatch"; REC="$STATE/o--r"
stop() { bash "$LAUNCHER" dispatch --stop; }
trap 'touch "$W/over"; [ "${#BG[@]}" -eq 0 ] || kill "${BG[@]}" 2> /dev/null; stop > /dev/null 2>&1; rm -rf "${W:?}"' EXIT

# ---- the machine: its file, and the commands that say what this user may do ---------------------------------------------
mkdir -p "$W/etc"
cat > "$W/bin/stat" <<'S'
#!/usr/bin/env bash
[ "$1 $2" = "-c %u %a" ] || exec /usr/bin/stat "$@"
awk -v p="$3" '$1 == p { print $2, $3; f = 1 } END { exit !f }' "$W/owners" 2> /dev/null || echo "0 755"
S
cat > "$W/bin/id" <<'S'
#!/usr/bin/env bash
case "$*" in -u) [ ! -e "$W/root" ] || { echo 0; exit; } ;; -Gn) cat "$W/groups"; exit ;; "-Gn "*) cat "$W/groups.db"; exit ;; esac
exec /usr/bin/id "$@"
S
cat > "$W/bin/sudo" <<'S'
#!/usr/bin/env bash
echo x >> "$W/sudo.log"
case "$*" in *true) [ -e "$W/sudo.free" ]; exit ;; *-l*) cat "$W/sudo.list" 2> /dev/null || { echo "sudo: a password is required" >&2; exit 1; }; exit ;; esac
exit 1
S
cat > "$W/bin/docker" <<'S'
#!/usr/bin/env bash
[ "$1" = info ] && cat "$W/docker.info" 2> /dev/null
S
# A session: what the stream says and what the hooks leave, as the documentation gives them. $W/play.<issue>, or $W/play, says how it goes
cat > "$W/bin/claude" <<'C'
#!/usr/bin/env bash
case "$*" in "agents --json") cat "$W/agents.json"; exit ;; --version) echo "$(cat "$W/version" 2> /dev/null || echo 2.1.358) (Claude Code)"; exit ;; esac
C="${*: -1}"; N="${C##* }"; BACK=""
case " $* " in *" --resume "*) S="$*"; S="${S#*--resume }"; S="${S%% *}"; N="$(cat "$W/issue.of.$S")"; BACK=1 ;; esac
date +%s >> "$W/claude.times"; env > "$W/env.seen"; umask > "$W/umask.seen"; ls "$HOME/.local/state/agent-delivery/locks/o--r" > "$W/locks.seen"
printf '%s|%s\n' "$PWD" "$*" >> "$W/claude.runs"
if [ -z "$BACK" ]; then S=""; while [ $# -gt 0 ]; do [ "$1" != --session-id ] || S="$2"; shift; done; echo "$N" > "$W/issue.of.$S"; fi
echo "$N${BACK:+back}" >> "$W/starts"
real() { jq -nc --arg s "$S" '{session_id: $s, tool_name: "Bash", tool_input: {command: "ls"}, source: "resume"}' | CLAUDE_PROJECT_DIR="$PWD" CLAUDE_PLUGIN_ROOT="$PLUG" bash "$PLUG/hooks/run-bounds.sh" "$1"; }   # the hook itself
bound() { real pre-tool-use > "$W/bound" 2>&1; }   # what it says of one more call: nothing when the call goes on
aged() { echo $(($(date +%s) - $1)) > ".claude/logs/runs/$S.start"; }   # <seconds>: the run began that long ago
again() { real session-start; hook SessionStart; }
hook() { jq -nc --arg e "$1" --arg s "$S" '{type: "system", subtype: "hook_response", hook_event: $e, hook_name: $e, outcome: "success", exit_code: 0, session_id: $s}'; }
start() { mkdir -p .claude/logs/runs; date +%s > ".claude/logs/runs/$S.start"; hook SessionStart; }
init() { jq -nc --arg s "$S" --arg m "${1:-auto}" --arg p "${2:-agent-delivery}" '{type: "system", subtype: "init", session_id: $s, permissionMode: $m, plugins: [{name: $p, path: "/x"}]}'; }
turn() { jq -nc '{type: "assistant", message: {content: [{type: "text", text: "x"}]}}'; }
ID=0
answer() { jq -nc --arg t "$1" --arg i "t$ID" '{type: "user", message: {content: [{type: "tool_result", tool_use_id: $i, content: $t}]}}'; }
tool() { # [<output> [<command>]]: a call that the plugin's guard has seen
  ID=$((ID + 1)); jq -nc --arg i "t$ID" --arg c "${2:-ls}" '{type: "assistant", message: {content: [{type: "tool_use", id: $i, name: "Bash", input: {command: $c}}]}}'
  echo "t$ID" >> ".claude/logs/runs/$S.guards"; hook PreToolUse; answer "${1:-done}"; }
reviewed() { echo "ERROR: You’ve hit your usage limit. Upgrade to Pro, or $1" > ".claude/logs/runs/$S.reviewer"; tool "Command running in background with ID: b1"; }   # what review.sh keeps
limit() { jq -nc --argjson t "$1" '{type: "system", subtype: "api_retry", error: "rate_limit", error_status: 429, attempt: 1, max_retries: 10, retry_delay_ms: (($t - now) * 1000 | floor), usage_limit: {resets_at: $t}}'; }
result() { jq -nc --argjson c "$1" "{type: \"result\", subtype: \"success\", is_error: false, api_error_status: null, result: \"x\", total_cost_usd: \$c, permission_denials: []} | ${2:-.}"; }
pr() { ( flock 7; f="$W/api/repos_o_r_pulls.json"; jq --arg n "$N" '. + [{number: (80 + ($n | tonumber)), title: "x", body: "Closes #\($n)", draft: false, labels: [], state: "open", html_url: "p", base: {ref: "main"}, head: {sha: "s80", ref: "feat/\($n)", repo: {full_name: "o/r"}}}]' "$f" > "$f.new" && mv "$f.new" "$f" ) 7> "$W/pulls.lock"; }
says() { ( flock 7; f="$W/api/repos_o_r_issues_${N}_comments.json"; jq --arg b "$1" --arg at "$(date -u +%FT%TZ)" '. + [{user: {login: "bot"}, body: $b, created_at: $at}]' "$f" > "$f.new" && mv "$f.new" "$f" ) 7> "$W/pulls.lock"; }
hold() { for _ in $(seq 300); do [ ! -e "$W/go" ] && [ ! -e "$W/over" ] || return 0; sleep 0.1; done; }
if [ -e "$W/play.$N" ]; then . "$W/play.$N"; elif [ -e "$W/play" ]; then . "$W/play"; else start; init; turn; tool; pr; result 2; fi
C
chmod +x "$W/bin"/*
if [ -e "$SID/dispatch.sh" ]; then   # its constants, and nothing else
  sed -i -E "s#^MACHINE=.*#MACHINE=$W/etc/machine.json#; s#^SOCKETS=.*#SOCKETS=$W/docker.sock#; s#^OPEN_SOCKETS=.*#OPEN_SOCKETS=$W/unix#; s#^TICK=.*#TICK=0.2#; s#^POLL=.*#POLL=1#; s#^GRACE=.*#GRACE=3#" "$SID/dispatch.sh"
  git -C "$ST" commit -qam constants
fi

BOUNDS='{isolated: true, sessions_at_once: 1, sessions_per_day: 9, usd_per_day: 90, usd_per_session: 5}'
write_machine() { rm -f "$W/etc/machine.json"; cat > "$W/etc/machine.json"; chmod 444 "$W/etc/machine.json"; }
machine() { jq -n "$1" > "$W/etc/next"; write_machine < "$W/etc/next"; }
world() { # [<bounds> [<profile edit>]]: two issues that can start, in an environment that is declared isolated
  stop > /dev/null 2>&1
  local f; for f in "$W"/{owners,root,sudo.free,sudo.list,docker.info,docker.sock,go,version,claude.times,env.seen,rc} "$W"/play* "$W"/{starts,bound,left}; do [ ! -e "$f" ] || rm -f "$f"; done
  echo "dev users" > "$W/groups"; echo "dev users" > "$W/groups.db"; echo "Num Path" > "$W/unix"
  fresh "${2:-.}"; machine "${1:-$BOUNDS}"; : > "$W/gh.log"; : > "$W/out"; }
go() { rm -f "$W/rc"; (cd "$W" && bash "$LAUNCHER" dispatch "$@" > "$W/out" 2>&1; echo $? > "$W/rc") & }
upto() { local i; for ((i = 0; i < 600; i++)); do ! eval "$1" 2> /dev/null || return 0; sleep 0.1; done; echo "  (waited in vain for: $1)" >&2; return 1; }
ended() { upto '[ -s "$W/rc" ]'; cat "$W/rc" 2> /dev/null || echo "still there"; }
sessions() { grep -c . "$W/claude.runs"; }
items() { grep -oE 'fix-issue [0-9]+$' "$W/claude.runs" | cut -d ' ' -f 2 | paste -sd ' ' -; }
locks() { ls "$LOCKS" 2> /dev/null | paste -sd ' ' -; }
record() { cat "$REC/$1"-*.json 2> /dev/null | jq -rs "last.$2"; }
finished() { [ "$(record "$1" state)" = ended ]; }
none() { grep -lzs "^AGENT_DELIVERY_DISPATCH=$STATE$" /proc/[0-9]*/environ | paste -sd ' ' -; }   # the processes that a dispatcher of this world left
daily() { (cd "$P/shop-dv1" && bash "$ST/plugins/agent-delivery/skills/board/daily.sh") > "$W/out" 2>&1; }
starts() { paste -sd ' ' "$W/starts" 2> /dev/null; }   # each start, in order: 4, or 4back when its session was taken up again
latest() { cat "$REC/$1"-*.json 2> /dev/null | jq -rs "sort_by(.at, .returns) | last.$2"; }
due_in() { local f; for f in "$REC/$1"-*.json; do jq --argjson t $(($(date +%s) + $2)) 'if .back then .back = $t else . end | if .limit_until then .limit_until = $t else . end' "$f" > "$W/due" && mv -f "$W/due" "$f"; done; }   # <issue> <seconds>: as if the reviewer had given that time.
socket() { python3 -c 'import socket, sys; socket.socket(socket.AF_UNIX).bind(sys.argv[1])' "$1"; }
clear_item() { script -qec "bash '$LAUNCHER' dispatch --clear $*" /dev/null > "$W/said" 2>&1; }

# 1. Outside an isolated environment: refused
section_1() {
refused() { # <name> <words>: nothing is read, taken nor started
  go shop; expect "$1: refused" 1 "$(ended)"; holds "$1: said" "$2"; expect "$1: no session, no lock, GitHub not read" "0  0" "$(sessions) $(locks) $(grep -c . "$W/gh.log")"; }
world; rm -f "$W/etc/machine.json"; refused "no file" "machine.json is missing"
world; echo "$W/etc/machine.json 1000 444" > "$W/owners"; refused "a file of another user" "machine.json can be written by another user than root"
world; echo "$W/etc/machine.json 0 664" > "$W/owners"; refused "a file that its group can write" "can be written by another user than root"
world; echo "$W/etc 1000 755" > "$W/owners"; refused "a directory of another user" "$W/etc can be written by another user than root"
world; mv "$W/etc/machine.json" "$W/etc/real"; ln -s real "$W/etc/machine.json"; refused "a link" "is a link"; rm -f "$W/etc/machine.json"
world; chmod 644 "$W/etc/machine.json"; refused "a file that this user can write" "this user can write"
world "$BOUNDS + {isolated: false}"; refused "not declared" "does not declare this environment isolated"
world "$BOUNDS | del(.isolated)"; refused "nothing said of it" "does not declare this environment isolated"
}

# 2. What this user may do, which would let an agent write that file; then the simulation
section_2() {
refused() { go shop; expect "$1: refused" 1 "$(ended)"; holds "$1: said" "$2"; expect "$1: no session, no lock" "0 " "$(sessions) $(locks)"; }
world; touch "$W/root"; refused "root" "this user is root"
for g in docker lxd incus-admin libvirt disk staff sudo; do
  world; echo "dev $g" > "$W/groups"; refused "the group $g" "in the $g group"
  world; echo "dev $g users" > "$W/groups.db"; refused "the group $g, at the next login" "in the $g group"
done
world; : > "$W/groups.db"; refused "groups that cannot be told" "the groups of this user cannot be told"
world; { echo "dev docker"; seq -f 'group%g' 30000; } | paste -sd ' ' - > "$W/groups"; refused "the docker group, before many others" "docker group"
world; { echo "    (root) NOPASSWD: /usr/bin/apt"; seq -f '    (root) /usr/bin/x%g' 30000; } > "$W/sudo.list"; refused "one command of sudo without a password, before many others" "sudo without a password"
world; touch "$W/sudo.free"; refused "sudo without a password" "sudo without a password"
world; echo "    (root) NOPASSWD: /usr/bin/apt" > "$W/sudo.list"; refused "one command of sudo without a password" "sudo without a password"
world; socket "$W/docker.sock"; refused "the socket of a root Docker" "$W/docker.sock"
world; socket "$W/docker-other.sock"; echo "0: 0 0 0 0 0 0 $W/docker-other.sock" >> "$W/unix"; refused "a root Docker that listens elsewhere" "$W/docker-other.sock"
world; echo '["name=seccomp,profile=builtin"]' > "$W/docker.info"; refused "a Docker that answers, and is not rootless" "not rootless"
world; echo 2.1.300 > "$W/version"; refused "a Claude Code that does not give the time of a quota" "2.1.348"
}
section_3() {
world; socket "$W/docker.sock"; echo "$W/docker.sock $(/usr/bin/id -u) 660" > "$W/owners"; echo '["name=seccomp,profile=builtin","name=rootless"]' > "$W/docker.info"; go shop
upto '[ "$(sessions)" = 2 ]'; expect "a rootless Docker of this user is accepted" 2 "$(sessions)"
world; echo "dev lxd-users mydisk adm incus sudoers" > "$W/groups"; go shop; upto '[ "$(sessions)" = 2 ]'; expect "a group whose name only holds one of them is accepted" 2 "$(sessions)"
world; echo "dev docker" > "$W/groups"; rm -f "$W/etc/machine.json"; old="$(git -C "$P/shop-dv1" rev-parse HEAD)"; go --dry-run shop; expect "the simulation, anywhere" 0 "$(ended)"
holds "the simulation: why a real run is refused" "docker group"; holds "the simulation: the item" "#4 First"; holds "the simulation: its workspace" "shop-dv1"; holds "the simulation: the bounds that it lacks" "cannot be read"
expect "the simulation: no session, no lock, no trace, the clone as it was" "0 $old" "$(sessions) $(ls -d "$HOME/.local" 2> /dev/null)$(git -C "$P/shop-dv1" rev-parse HEAD)"
world; go --dry-run shop; expect "the simulation on the machine itself starts nothing" "0 0 " "$(ended) $(sessions) $(locks)"
}

# 4. What is started, and how
section_4() {
world; go shop; upto 'finished 5'; expect "each item once, in order" "4 5" "$(items)"
expect "in a workspace, in print mode, with nobody to answer, the bound of a session and the item's command" "shop-dv1" "$(head -n 1 "$W/claude.runs" | grep -E -- '\|-p --session-id [0-9a-f-]{36} --output-format stream-json --verbose --include-hook-events --permission-prompts none --max-budget-usd 5 /agent-delivery:fix-issue 4$' | sed "s#^$P/##; s#|.*##")"
expect "no permission is given, no hook left out" 0 "$(grep -cE -- '--(bare|dangerously|allow|permission-mode|settings)' "$W/claude.runs")"
expect "it waits for a quota by itself" "CLAUDE_CODE_RETRY_WATCHDOG=1" "$(grep '^CLAUDE_CODE_RETRY_WATCHDOG=' "$W/env.seen")"
expect "the files of a session are made as this user makes them" "$(umask)" "$(cat "$W/umask.seen")"
expect "the lock is there while it works" 5.json "$(cat "$W/locks.seen")"; upto '[ -z "$(locks)" ]'; expect "and freed at the end" "" "$(locks)"
expect "on an up-to-date main" "$(git -C "$W/src" rev-parse HEAD)" "$(git -C "$P/shop-dv1" rev-parse HEAD)"
holds "said" "#4"; sleep 2.5; expect "nothing more is started" 2 "$(sessions)"
cp "$W/out" "$W/first"; expect "one dispatcher at a time" 1 "$(bash "$LAUNCHER" dispatch shop > "$W/out" 2>&1; echo $?)"; holds "one dispatcher at a time: said" "already"
world; expect "a session cannot be asked for by hand" "1 0 " "$(bash "$LAUNCHER" dispatch --session shop > "$W/out" 2>&1; echo $?) $(sessions) $(locks)"
expect "nor a dispatcher by a session" "1 0" "$(AGENT_DELIVERY_SESSION=x bash "$LAUNCHER" dispatch shop > "$W/out" 2>&1; echo $?) $(sessions)"
expect "usage: no name" 2 "$(bash "$LAUNCHER" dispatch > /dev/null 2>&1; echo $?)"; expect "usage: a name that the table does not hold" 2 "$(bash "$LAUNCHER" dispatch shoe > /dev/null 2>&1; echo $?)"
echo "dispatch ~/x app" > "$W/t"; expect "a workspace cannot take its name" 1 "$(AGENT_DELIVERY_WORKSPACES="$W/t" bash "$LAUNCHER" board > "$W/out" 2>&1; echo $?)"; holds "a workspace cannot take its name: said" "dispatch is a command"
}

# 5. The bounds
section_5() {
for k in sessions_at_once sessions_per_day usd_per_day usd_per_session; do for v in null '"9"' -1; do world "$BOUNDS + {$k: $v}"; go shop
  expect "$k = $v: refused" "1 0 " "$(ended) $(sessions) $(locks)"; holds "$k = $v: said" "the bound $k cannot be read"; done; done
world "$BOUNDS + {sessions_at_once: 1.5}"; go shop; expect "half a session: refused" "1 0" "$(ended) $(sessions)"
world; echo "{" | write_machine; go shop; expect "a file that is not JSON: refused" "1 0" "$(ended) $(sessions)"
}
section_6() {
HELD='start; init; turn; tool; hold; pr; result 2'
world; echo "$HELD" > "$W/play"; go shop; upto '[ "$(sessions)" = 1 ]'; sleep 2; expect "one session at once" 1 "$(sessions)"; touch "$W/go"; upto '[ "$(sessions)" = 2 ]'; expect "one session at once: the next one after it" "4 5" "$(items)"
world "$BOUNDS + {sessions_at_once: 2}"; echo "$HELD" > "$W/play"; go shop; upto '[ "$(sessions)" = 2 ]'; expect "two at once, each in its workspace" "shop-dv1 shop-dv2" "$(sed "s#^$P/##; s#|.*##" "$W/claude.runs" | paste -sd ' ' -)"
world "$BOUNDS + {sessions_per_day: 1}"; go shop; expect "the sessions of a day: it ends" "1 1" "$(ended) $(sessions)"; holds "the sessions of a day: said" "sessions_per_day"
go shop; expect "the sessions of a day: started again, it remembers them" "1 1" "$(ended) $(sessions)"
world "$BOUNDS + {usd_per_day: 8}"; echo 'start; init; turn; tool; pr; result 4' > "$W/play"; go shop; expect "the spending of a day: it ends before a session could pass it" "1 1" "$(ended) $(sessions)"; holds "the spending of a day: said" "usd_per_day"
}
section_7() {
world "$BOUNDS + {usd_per_day: 8, sessions_at_once: 2}"; echo 'start; init; turn; tool; hold; pr; result 1' > "$W/play"; go shop; upto '[ "$(sessions)" = 1 ]'; sleep 2; expect "a session under way counts for all that it may spend" 1 "$(sessions)"
touch "$W/go"; upto '[ "$(sessions)" = 2 ]'; expect "and for what it spent once it has ended" 2 "$(sessions)"
world; echo 'start; init; turn; tool; hold' > "$W/play"; go shop; upto '[ "$(sessions)" = 1 ]'; machine "$BOUNDS | del(.usd_per_day)"; expect "a bound that can no longer be read stops everything" "1 " "$(ended) $(locks)"; holds "and it is said" "the bound usd_per_day cannot be read"
world; echo 'start; init; turn; tool; pr; result 2' > "$W/play"; echo 'start; init; turn; tool; hold' > "$W/play.5"; go shop; upto '[ "$(sessions)" = 2 ]'; sleep 0.5; rm -f "${REC:?}"/4-*.json; expect "records that were taken away stop everything" "1 " "$(ended) $(locks)"; holds "records that were taken away: said" "records"
}

# 8. The plugin's hooks
section_8() {
unseen() { # <name> <play> <words>: the session is ended, and so is the other one that was at work
  world "$BOUNDS + {sessions_at_once: 2}"; echo 'start; init; turn; tool; hold' > "$W/play"; echo "$2; hold" > "$W/play.5"; go shop
  expect "$1: everything stops" "1 " "$(ended) $(locks)"; holds "$1: said" "$3"; expect "$1: no process is left" "" "$(none)"; }
unseen "no trace of the hook at the start" 'init; turn' "left no trace"
unseen "a plugin that is not loaded" 'start; init auto other; turn' "was not loaded"
unseen "a tool without its hook" 'start; init; turn; answer x' "without the plugin's guard"
unseen "a tool that another hook alone has seen" 'start; init; turn; hook PreToolUse; answer x' "without the plugin's guard"
unseen "a later tool that the guard has not seen" 'start; init; turn; tool; ID=77; hook PreToolUse; answer x' "without the plugin's guard"
unseen "a mode without checks" 'start; init bypassPermissions; turn' "bypassPermissions"
world; echo 'init; turn; pr; result 1' > "$W/play"; go shop; expect "a session that has ended by then" "1 1 " "$(ended) $(sessions) $(locks)"; holds "a session that has ended by then: said" "left no trace"
}

# 9. What waits for the maintainer
section_9() {
world; echo 'start; init; turn; tool; says "Run stopped: decision"; result 2' > "$W/play.4"; go shop; upto 'finished 5'
expect "an item that stops is set aside, the others go on" "4 5" "$(items)"; sleep 2.5; expect "it is not started again" 2 "$(sessions)"
daily; holds "daily: the heading" "Set aside by the dispatcher (1)"; holds "daily: the item, and why" "#4  First: its session ended without a pull request"; expect "daily: the one that has its pull request is not there" 0 "$(sed -n '/Set aside/,/^$/p' "$W/out" | grep -c '#5')"
stop > /dev/null; go shop; sleep 3; expect "nor by another dispatcher" 2 "$(sessions)"
OUT="$W/next.out" nx no shop --issue 4 > /dev/null; cp "$W/next.out" "$W/out"; holds "next says it to the person" "the dispatcher has started it already"
bash "$LAUNCHER" dispatch --clear shop 4 < /dev/null > "$W/said" 2>&1; expect "cleared from a terminal only" "1 2" "$? $(sessions)"
clear_item shop 4; upto '[ "$(sessions)" = 3 ]'; expect "once cleared, it starts again" "4 5 4" "$(items)"
clear_item shop 77; expect "nothing to clear" 1 "$(grep -c "nothing" "$W/said")"
}
section_10() {
world; { issue 4 First '- Code areas (forecast): `infra/m.tf`
- Shared resources (forecast): none'; issue 5 Second "$AREA"none; } | issues
echo '{"data": {"repository": {"issue": {"url": "u4", "body": "x", "author": {"__typename": "User", "login": "other"}, "editor": null, "lastEditedAt": null, "comments": {"pageInfo": {"hasNextPage": false, "endCursor": null}, "nodes": []}}}}}' > "$W/api/graphql.json"
go shop; upto 'finished 5'; expect "a protected path that is not approved: the next item" 5 "$(items)"
daily; holds "a protected path: named in daily" "#4  First: "; holds "a protected path: what is asked" "not open: infra/m.tf"
world; sleep 0 & DEAD=$!; wait $DEAD; lock 4 shop-dv2 $DEAD; go shop; upto 'finished 5 && [ "$(locks)" = 4.json ]'; expect "a lock that a dead session left is not taken: the next item" 5 "$(items)"; expect "it stays, for the person" 4.json "$(locks)"
daily; holds "a dead lock: named in daily" "left by a session that died"
world; echo 'start; init; turn; tool; result 5 ".is_error = true | .subtype = \"error_max_budget_usd\""' > "$W/play.4"; go shop; upto 'finished 5'; expect "a session cut at its bound: the others go on" "4 5" "$(items)"; expect "a session cut at its bound: said" 1 "$(record 4 why | grep -c usd_per_session)"
world; echo 'echo "Not logged in"; exit 1' > "$W/play"; go shop; expect "a session that could not work: no other is tried" "1 1 " "$(ended) $(sessions) $(locks)"; holds "a session that could not work: said" "#4"
world; echo 'start; init; result 0 ".is_error = true | .api_error_status = 401"' > "$W/play"; go shop; expect "an error of the API: no other is tried" "1 1" "$(ended) $(sessions)"
}

# 11. A quota
section_11() {
world "$BOUNDS + {sessions_at_once: 2}"; echo 'start; init; turn; tool; T=$(($(date +%s) + 5)); echo $T > "$W/until"; limit $T; sleep 6; turn; tool; pr; result 2' > "$W/play.4"
{ issue 4 First "$AREA"none; } | issues; rm -f "$W/until"; go shop; upto '[ -s "$W/until" ]'; sleep 1; { issue 4 First "$AREA"none; issue 5 Second "$AREA"none; } | issues
upto '[ "$(sessions)" = 2 ]'; expect "a quota exhausted: nothing starts before the time given" yes "$([ "$(sed -n 2p "$W/claude.times")" -ge "$(cat "$W/until")" ] && echo yes)"; holds "a quota exhausted: said" "quota"
upto 'finished 4 && finished 5'; expect "the session that waited goes on, and is not started again" "4 5" "$(items)"
world; echo 'start; init; turn; tool; jq -nc --argjson t $(($(date +%s) + 3)) "{type: \"rate_limit_event\", rate_limit_info: {status: \"rejected\", resetsAt: \$t}}"; result 1 ".is_error = true | .api_error_status = 429"' > "$W/play.4"; go shop
upto '[ "$(sessions)" = 2 ]'; expect "a session that a quota ended: the next one after the time given" yes "$([ $(($(sed -n 2p "$W/claude.times") - $(sed -n 1p "$W/claude.times"))) -ge 3 ] && echo yes)"
world; echo 'start; init; turn; tool; result 1 ".is_error = true | .api_error_status = 429"' > "$W/play"; go shop; expect "a quota without a time: it ends" "1 1" "$(ended) $(sessions)"; holds "a quota without a time: said" "no time"
STOPPED='says "Run stopped: reviewer-unavailable"; result 2'
world; echo "start; init; turn; reviewed \"try again at Dec 26th, 2099 11:06 PM.\"; $STOPPED" > "$W/play"; go shop; upto 'finished 4'; sleep 2; expect "the second reviewer's quota: no other item is started without it" 1 "$(sessions)"; holds "the second reviewer's quota: until when" "2099-12-26"
stop > /dev/null; go shop; sleep 2; expect "the second reviewer's quota: another dispatcher waits too" 1 "$(sessions)"
world; echo "start; init; turn; reviewed \"try again at $(LC_ALL=C date -d '-2 min' '+%b %-dth, %Y %-I:%M %p').\"; $STOPPED" > "$W/play.4"; go shop; upto 'finished 5'; expect "the second reviewer's quota comes back each time: no endless return, then the others go on" "4 4back 4back 4back 5" "$(starts)"
sleep 2; expect "no endless return: it is set aside" "5 null" "$(sessions) $(latest 4 back)"; daily; holds "no endless return: said to the person" "came back 3 times"; holds "no endless return: in daily" "Set aside by the dispatcher (1)"
world; echo "start; init; turn; tool x; $STOPPED" > "$W/play"; go shop; expect "a second reviewer that is missing, without a time: it ends" "1 1" "$(ended) $(sessions)"; holds "a second reviewer that is missing: said" "second reviewer"
}

# 12. The command that stops everything
section_12() {
world "$BOUNDS + {sessions_at_once: 2}"; echo 'start; init; turn; tool; hold' > "$W/play"; go shop; upto '[ "$(sessions)" = 2 ]'; expect "at work: two locks" "4.json 5.json" "$(locks)"
expect "stop: done" 0 "$(stop > "$W/said"; echo $?)"; expect "stop: the dispatcher has ended" 1 "$(ended)"; expect "stop: no lock, no process" " " "$(locks) $(none)"; expect "stop: said on the item" 1 "$(record 4 why | grep -c stopped)"
daily; holds "stop: named in daily" "Set aside by the dispatcher (2)"
world; echo 'trap "" TERM; start; init; turn; tool; hold; hold' > "$W/play"; go shop; upto '[ "$(sessions)" = 1 ]'; sleep 0.5; stop > /dev/null; expect "a session that does not listen is ended too" " " "$(locks) $(none)"
world; echo 'start; init; turn; tool; hold' > "$W/play"; go shop; upto '[ "$(sessions)" = 1 ]'; kill -KILL "$(jq .pid "$STATE/dispatcher.json")"; ended > /dev/null
go shop; expect "a dispatcher that died, its session at work: no other one starts" 1 "$(ended)"; holds "a dispatcher that died: said" "--stop"
expect "stop: without its dispatcher, nor the table" 0 "$(AGENT_DELIVERY_WORKSPACES=/none bash "$LAUNCHER" dispatch --stop > /dev/null 2>&1; echo $?)"; expect "stop without its dispatcher: no lock, no process" " " "$(locks) $(none)"
world; expect "stop: nothing runs" 0 "$(stop > "$W/out"; echo $?)"; holds "stop: nothing runs, said" "nothing"
world; echo 'start; init; turn; tool; hold' > "$W/play"; go shop; upto '[ "$(sessions)" = 1 ]'; for p in $(none | grep -oE '[0-9]+'); do kill -KILL "$p" 2> /dev/null; done; upto '[ "$(sessions)" = 2 ]'
expect "a session killed from outside: set aside, its lock freed" "4 5 5.json" "$(items) $(locks)"
sleep 100 & BG+=($!); lock 9 shop-dv2 $!; stop > /dev/null; expect "stop leaves the lock of a supervised session" 9.json "$(locks)"
}

# 13. What the dispatcher does while something is under way
section_13() {
world "$BOUNDS + {sessions_at_once: 2}"; rm -f "$W/then"; echo 'start; init; echo "sleep 3" > "$W/then"; sleep 1; result 0 ".is_error = true | .api_error_status = 401"' > "$W/play.4"; go shop
expect "it ends while another item is being prepared: that one does not start" "1 4" "$(ended) $(items)"; expect "nor is it abandoned: no lock, no process" " " "$(locks) $(none)"
world; echo 'start; init; turn; tool; hold' > "$W/play"; go shop; upto '[ "$(sessions)" = 1 ]'; sleep 0.5; : > "$W/sudo.log"; sleep 2; expect "sudo is not asked at every look" 0 "$(grep -c . "$W/sudo.log")"
}

# 14. A quota, seen as soon as it is met and in the right place; the bounds that hold at the start itself
section_14() {
world "$BOUNDS + {sessions_at_once: 2}"; echo 'start; init; turn; tool; jq -nc "{type: \"rate_limit_event\", rate_limit_info: {status: \"rejected\"}}"; touch "$W/met"; hold; result 1 ".is_error = true | .subtype = \"error_during_execution\" | .api_error_status = 429"' > "$W/play.4"
{ issue 4 First "$AREA"none; } | issues; rm -f "$W/met"; go shop; upto '[ -e "$W/met" ]'; sleep 1; { issue 4 First "$AREA"none; issue 5 Second "$AREA"none; } | issues; sleep 3
expect "a quota without a time, its session still trying: nothing more is started" 1 "$(sessions)"; touch "$W/go"; expect "and it ends" 1 "$(ended)"; expect "its record says why" 1 "$(record 4 why | grep -c 'gave no time')"
world; echo 'start; init; turn; tool "codex stderr: ERROR: You’ve hit your usage limit, or try again at Dec 26th, 2099 11:06 PM." "cat notes.md"; result 2' > "$W/play.4"; go shop; upto 'finished 5'; expect "words about a quota that the reviewer did not say stop nothing" "4 5" "$(items)"
world; jq -n "$BOUNDS + {usd_per_session: 100}" > "$W/etc/later"; echo 'rm -f "$W/etc/machine.json"; cp "$W/etc/later" "$W/etc/machine.json"; chmod 444 "$W/etc/machine.json"' > "$W/then"; go shop; upto 'grep -q "the bound usd_per_day is reached" "$STATE/.said" && [ -z "$(locks)" ]'; expect "bounds that change while an item is chosen hold for it" "0 " "$(sessions) $(locks)"
}

# 15. The stop and the start of another dispatcher; a session at work in daily
section_15() {
world; echo 'start; init; turn; tool; hold' > "$W/play"; go shop; upto '[ "$(sessions)" = 1 ]'; sleep 0.5; daily; expect "daily: a session at work is not set aside" 0 "$(grep -c 'Set aside' "$W/out")"
world; echo 'trap "" TERM; start; init; turn; tool; hold; hold' > "$W/play"; go shop; upto '[ "$(sessions)" = 1 ]'; sleep 0.5; kill -KILL "$(jq .pid "$STATE/dispatcher.json")"; ended > /dev/null
stop > "$W/said" & s=$!; sleep 1; go shop; expect "no dispatcher starts while one is being stopped" 1 "$(ended)"; holds "no dispatcher starts while one is being stopped: said" "already running, or being stopped"; wait $s; expect "and the stop is complete" " " "$(locks) $(none)"
world; go shop; upto '[ -e "$STATE/dispatcher.json" ]'; stop > /dev/null; flock "$STATE/.one" sleep 2 & sleep 0.3; at=$(date +%s%N); stop > /dev/null; expect "the stop waits for one that is starting" yes "$([ $(($(date +%s%N) - at)) -gt 1000000000 ] && echo yes)"
}

# 16. What another process does at the same moment
section_16() {
world "$BOUNDS + {sessions_at_once: 2}"; echo 'start; init; turn; tool; echo "sleep 4" > "$W/then"; sleep 1; jq -nc "{type: \"rate_limit_event\", rate_limit_info: {status: \"rejected\"}}"; hold; result 0 ".is_error = true | .api_error_status = 429"' > "$W/play.4"; go shop
upto 'grep -q "nothing more is to start after #4" "$STATE/.said" && [ "$(locks)" = 4.json ]'; expect "a quota without a time, met while an item is being prepared: it does not start" "4 4.json" "$(items) $(locks)"; touch "$W/go"; expect "and it ends" 1 "$(ended)"
world; printf '#!/bin/bash\n/bin/cat "$@"; r=$?; case "$*" in *.guards) sleep 0.5 ;; esac; exit $r\n' > "$W/bin/cat"; chmod +x "$W/bin/cat"   # the reading ends later than it was made
echo 'start; init; turn; for i in $(seq 40); do tool; done; pr; result 2' > "$W/play"; go shop; upto 'finished 4'; expect "calls that the guard notes while the dispatcher reads: seen" "a pull request closes it" "$(record 4 why)"; rm -f "$W/bin/cat"
world; mkdir -p "$STATE"; flock "$STATE/.stop" sleep 5 & sleep 0.3; go shop; expect "nothing starts while a stop is under way" "1 0" "$(ended) $(sessions)"; holds "nothing starts while a stop is under way: said" "being stopped"
}

# 17. The time that the stream gives as a wait for a quota, and the duration bound (9 minutes in this profile), told by the hook itself
section_17() {
WAIT='start; init; turn; tool; aged 534; T=$(($(date +%s) + 6)); limit $T; sleep 6; bound; turn; tool; pr; result 2'
world; echo "$WAIT" > "$W/play"; go shop; upto 'finished 4'; expect "a wait that would pass the bound: the next call goes on" "" "$(cat "$W/bound")"; expect "and the session ends as usual" "a pull request closes it" "$(record 4 why)"
expect "its record says how long it waited" yes "$(jq -n --argjson w "$(record 4 waited)" '$w >= 5 and $w <= 7' | sed 's/true/yes/')"
denied() { # <name> <play>
  world; echo "$2; bound; turn; pr; result 2" > "$W/play"; go shop; upto 'finished 4'; expect "$1: the bound stops it" deny "$(jq -r .hookSpecificOutput.permissionDecision "$W/bound" 2> /dev/null)"; }
denied "work beyond the bound" 'start; init; turn; tool; aged 534; sleep 7'
denied "work beyond the bound, after a wait" 'start; init; turn; tool; aged 560; limit $(($(date +%s) + 3)); sleep 3'
denied "the time after the one that the quota gave" 'start; init; turn; tool; aged 534; limit $(($(date +%s) + 1)); sleep 8'
denied "the time after the delay of the retry" 'start; init; turn; tool; aged 534; limit $(($(date +%s) + 60)) | jq -c ".retry_delay_ms = 1000"; sleep 8'
denied "a retry for another cause" 'start; init; turn; tool; aged 534; limit $(($(date +%s) + 60)) | jq -c "del(.usage_limit)"; sleep 7'
}
section_18() {
denied() { world; echo "$2; bound; turn; pr; result 2" > "$W/play"; go shop; upto 'finished 4'; expect "$1: the bound stops it" deny "$(jq -r .hookSpecificOutput.permissionDecision "$W/bound" 2> /dev/null)"; }
CALL='jq -nc "{type: \"assistant\", message: {content: [{type: \"tool_use\", id: \"slow\", name: \"Bash\", input: {command: \"x\"}}]}}"'
denied "a wait while a tool runs" "start; init; turn; tool; $CALL; aged 534; limit \$((\$(date +%s) + 9)); sleep 7"
denied "a wait that a quota gives without a time" 'start; init; turn; tool; aged 534; limit $(($(date +%s) + 60)) | jq -c ".usage_limit = {}"; sleep 7'
denied "a wait that a command prints" 'start; init; turn; tool; aged 534; tool "$(limit $(($(date +%s) + 60)))"; sleep 7'
denied "a limit that is met, without a retry" 'start; init; turn; tool; aged 534; jq -nc "{type: \"rate_limit_event\", rate_limit_info: {status: \"rejected\", resetsAt: (now + 60 | floor)}}"; sleep 7'
AGENT="${CALL/Bash/Agent}"
world; echo "start; init; turn; tool; $AGENT; aged 534; limit \$((\$(date +%s) + 6)); hook PostToolBatch; sleep 6; bound; turn; pr; result 2" > "$W/play"; go shop; upto 'finished 4'; expect "a wait inside a subagent, with the end of a hook beside it: left out" "" "$(cat "$W/bound")"
world; echo 'start; init; turn; tool; f="$(ls "$HOME"/.local/state/agent-delivery/dispatch/o--r/4-*.json)"; jq ".waited = 9999" "$f" > "$f.x"; mv "$f.x" "$f"; hold' > "$W/play"; go shop
expect "a session that writes a wait into its record: everything stops" "1 " "$(ended) $(locks)"; holds "a session that writes a wait: said" "its record was changed"
}

# 19. An item whose second reviewer was out of quota comes back by itself
FIRST='start; init; turn; git switch -qc feat/x; echo work > new.ts; echo more >> src/a.ts; reviewed "try again at Dec 26th, 2099 11:06 PM."; says "Run stopped: reviewer-unavailable"; result 2'
SECOND='again; init; cat new.ts src/a.ts > "$W/left"; git branch --show-current >> "$W/left"; [ ! -e ".claude/logs/runs/$S.reviewer" ] || echo stale >> "$W/left"; bound; turn; tool; pr; result 5'
back() { echo "if [ -z \"\$BACK\" ]; then ${1:-$FIRST}; else ${2:-$SECOND}; fi" > "$W/play.4"; }
section_19() {
world; back "${FIRST/turn;/turn; aged 520;}"; go shop; upto 'finished 4'; sleep 1.5; expect "before the time given, nothing starts" 4 "$(starts)"; expect "nothing else may start before it comes back" true "$(cat "$REC"/4-*.json | jq '.back != null and .back == .limit_until')"; daily; holds "daily: it comes back by itself" "Comes back by itself (1)"; expect "daily: it is not set aside" 0 "$(grep -c 'Set aside' "$W/out")"
stop > /dev/null; go shop; sleep 1; at=$(($(date +%s) + 22)); due_in 4 22; upto '[ "$(sessions)" -ge 2 ]'; expect "at that time, another dispatcher takes it up again, before any other item" "4 4back" "$(starts | cut -d ' ' -f 1,2)"
expect "not before that time" yes "$([ "$(sed -n 2p "$W/claude.times")" -ge "$at" ] && echo yes)"; upto 'finished 5'
expect "the same session, in the same workspace" "$(sed -n '1s/|.*--session-id \([^ ]*\).*/ \1/p' "$W/claude.runs")" "$(sed -n '2s/|.*--resume \([^ ]*\).*/ \1/p' "$W/claude.runs")"
expect "with the bounds and the refusals of any other" 1 "$(sed -n 2p "$W/claude.runs" | grep -cE -- '\|-p --resume [0-9a-f-]{36} --output-format stream-json --verbose --include-hook-events --permission-prompts none --max-budget-usd 5 [^/]')"
expect "on the work already done, and without the old words of the reviewer" "work more feat/x" "$(paste -sd ' ' "$W/left")"
expect "the time between the two does not count in the bound of the run" "" "$(cat "$W/bound")"; expect "what it spent is its own" 3 "$(latest 4 cost)"
expect "the first record stays" 2 "$(ls "$REC"/4-*.json | wc -l)"; expect "it ends with its pull request, and the next item follows" "4 4back 5" "$(starts)"; expect "in another workspace" shop-dv2 "$(sed -n "3s#^$P/##; 3s#|.*##p" "$W/claude.runs")"
}

# 20. No return for any other reason
settled() { upto "finished 5 || [ -s $W/rc ]"; }   # what comes back is tried first: once the next item has ended, or the dispatcher, it was
section_20() {
stays() { # <name> <play> [<what is done once it has ended>]: started once, the other item goes on
  world; back "$2"; go shop; upto 'finished 4'; eval "${3:-:}"; due_in 4 0; settled; expect "$1: it does not come back" 0 "$(grep -c back "$W/starts")"; }
RV='reviewed "try again at Dec 26th, 2099 11:06 PM."'; ST='start; init; turn; tool'
stays "another reason" "$ST; $RV; says 'Run stopped: decision'; result 2"
stays "another reason as well" "$ST; $RV; says 'Run stopped: failure'; says 'Run stopped: reviewer-unavailable'; result 2"
stays "no declared stop" "$ST; $RV; result 2"
stays "cut at its bound" "$ST; $RV; says 'Run stopped: reviewer-unavailable'; result 5 '.is_error = true | .subtype = \"error_max_budget_usd\"'"
stays "no time" "$ST; says 'Run stopped: reviewer-unavailable'; result 2"
stays "a quota of Claude that ended it" "$ST; limit \$((\$(date +%s) + 1)); result 1 '.is_error = true | .api_error_status = 429'"
}
section_21() {
stays() { world; back "$2"; go shop; upto 'finished 4'; eval "${3:-:}"; due_in 4 0; settled; expect "$1: it does not come back" 0 "$(grep -c back "$W/starts")"; }
stays "work that has changed since" "$FIRST" 'echo mine >> "$P/shop-dv1/new.ts"'; expect "work that has changed since: left as it is" "work mine feat/x" "$(paste -sd ' ' "$P/shop-dv1/new.ts") $(git -C "$P/shop-dv1" branch --show-current)"
daily; holds "work that has changed since: said" "its workspace has changed since"; holds "work that has changed since: set aside" "Set aside by the dispatcher (1)"
stays "a commit made since" "$FIRST" 'git -C "$P/shop-dv1" commit -qam mine'
stays "a branch that changes the profile" "${FIRST/echo work/jq \".run_bounds.attempts_per_issue = 99\" .claude\/agent-profile.json > \"\$W\/pf\"; cp \"\$W\/pf\" .claude\/agent-profile.json; echo work}"
}
section_22() {
stays() { world; back "$2"; go shop; upto 'finished 4'; eval "${3:-:}"; due_in 4 0; settled; expect "$1: it does not come back" 0 "$(grep -c back "$W/starts")"; }
stays "the attempts of the issue are used up" "$FIRST" 'N=4; for _ in 1 2; do jq --arg at "$(date -u +%FT%TZ)" ". + [{user: {login: \"bot\"}, body: \"Run stopped: failure\", created_at: \$at}]" "$W/api/repos_o_r_issues_4_comments.json" > "$W/c4"; cp "$W/c4" "$W/api/repos_o_r_issues_4_comments.json"; done'
daily; holds "the attempts of the issue are used up: daily says it" "attempts out of 2"; expect "the attempts of the issue are used up: daily promises no return" 0 "$(grep -c 'Comes back by itself' "$W/out")"
stays "a pull request closes it" "$FIRST" 'pull "Closes #4" feat/other'
world; back "$FIRST"; go shop; upto 'finished 4'; clear_item shop 4; due_in 4 0; upto '[ "$(sessions)" = 2 ]'; expect "a person cleared it: it starts afresh, elsewhere" "4 4 shop-dv2" "$(starts) $(sed -n "2s#^$P/##; 2s#|.*##p" "$W/claude.runs")"
stays "a person took it up" "$FIRST" 'stop > /dev/null; echo "start; init; result 0" > "$W/play.4"; OUT="$W/next.out" nx yes shop --issue 4 > /dev/null; go shop; sleep 0.5'
world; back "$FIRST" 'echo "No conversation found with session ID: $S" >&2; exit 1'; go shop; upto 'finished 4'; due_in 4 0; upto 'finished 5'; expect "a session that cannot be found again: set aside, the others go on" "4 4back 5" "$(starts)"; expect "a session that cannot be found again: said" 1 "$(latest 4 why | grep -c 'could not be taken up again')"
world; back "$FIRST" 'init; turn; hold'; go shop; upto 'finished 4'; due_in 4 0; expect "a return whose hooks left no trace: everything stops" "1 " "$(ended) $(locks)"; holds "a return whose hooks left no trace: said" "left no trace"
}

# 23. What the first review of this work found
section_23() {
stays() { world; back "$2"; go shop; upto 'finished 4'; eval "${3:-:}"; due_in 4 0; settled; expect "$1: it does not come back" 0 "$(grep -c back "$W/starts")"; }
stays "the profile of main has changed since" "$FIRST" 'profile ".run_bounds.minutes_per_run = 8"'; daily; holds "the profile of main has changed since: said" "its profile is not that of main"
stays "other work staged since, under the same files" "${FIRST/echo work > new.ts/echo staged > new.ts; git add new.ts; echo work > new.ts}" 'git -C "$P/shop-dv1" update-index --cacheinfo "100644,$(echo mine | git -C "$P/shop-dv1" hash-object -w --stdin),new.ts"'
stays "its branch has an open pull request that does not name the item" "$FIRST" 'pull "x" feat/x'; daily; holds "its branch has an open pull request: daily says it" "has an open pull request, #80"; holds "its branch has an open pull request: tried again" "Could not come back yet (1)"; expect "its branch has an open pull request: no advice to clear it" 0 "$(grep -c "Set aside" "$W/out")"
world; back; go shop; upto 'grep -q "#4: its session ended" "$W/out"'; f="$(ls "$REC"/4-*.json)"; jq '.waited = 9999' "$f" > "$W/x"; mv -f "$W/x" "$f"; due_in 4 0; expect "the time left out is changed before the return: everything stops" "1 4" "$(ended) $(starts)"; holds "the time left out is changed: said" "its record was changed"; expect "the time left out is changed: no other worker is started" 0 "$(grep -c "shop: nothing starts" "$W/out")"
world; back; go shop; upto 'finished 4'; stop > /dev/null; due_in 4 0; was="$(cat "$REC"/4-*.json | sha256sum) $(git -C "$P/shop-dv1" status --porcelain | sha256sum)"; go --dry-run shop; expect "the simulation of a return" 0 "$(ended)"
holds "the simulation of a return: the item, first" "#4 comes back: its session would be taken up again"; holds "the simulation of a return: its workspace" "shop-dv1, on feat/x"; expect "the simulation of a return: nothing is changed or started" "$was 1" "$(cat "$REC"/4-*.json | sha256sum) $(git -C "$P/shop-dv1" status --porcelain | sha256sum) $(sessions)"
}

# 24. What the second review found
section_24() {
world; back; go shop; upto 'grep -q "#4: its session ended" "$W/out"'; echo 'f="$(ls "$HOME"/.local/state/agent-delivery/dispatch/o--r/4-*.json)"; jq ".waited = 9999" "$f" > "$W/x"; mv -f "$W/x" "$f"' > "$W/then"; due_in 4 0; upto 'finished 5'
expect "a record that changes while its return is prepared: the time is that of the record that was checked" "4 4back 5 yes" "$(starts) $(jq -n --argjson w "$(latest 4 waited)" '$w < 200' | sed 's/true/yes/')"
world; back; git -C "$P/shop-dv1" branch feat/old; go shop; upto 'finished 4'; pull "x" feat/old; due_in 4 0; upto '[ "$(grep -c back "$W/starts")" = 1 ]'; expect "an open pull request of another branch of the workspace does not hold it back" "4 4back" "$(starts | cut -d ' ' -f 1,2)"
world; back; echo 'start; init; turn; tool; hold' > "$W/play.5"; git -C "$P/shop-dv1" branch feat/old; pull "x" none; go shop; upto 'finished 4'; stop > /dev/null; echo mine >> "$P/shop-dv1/new.ts"; due_in 4 0; go --dry-run shop; ended > /dev/null
expect "the simulation of a return that is refused does not announce it" 0 "$(grep -c 'would be taken up again' "$W/out")"; holds "the simulation of a return that is refused: said" "#4 does not come back"; holds "the simulation of a return that is refused: why" "its workspace has changed since"
# bash can lose a signal that comes while it expands a command substitution: a dispatcher that did not hear is asked again
world; mkdir -p "$STATE"; cat > "$W/deaf.sh" <<'DEAF'
n=0; trap 'n=$((n + 1)); echo "$n" > "$W/heard"; [ "$n" -lt 2 ] || exit 0' TERM
exec 8> "$1/.one"; flock 8
jq -n --argjson p "$$" --arg s "$(sed 's/.*) //' "/proc/$$/stat" | cut -d ' ' -f 20)" --arg b "$(cat /proc/sys/kernel/random/boot_id)" '{pid: $p, started: $s, boot: $b}' > "$1/dispatcher.json"
while :; do sleep 0.2 8>&-; done
DEAF
W="$W" bash "$W/deaf.sh" "$STATE" & BG+=($!); upto '[ -s "$STATE/dispatcher.json" ]'
at=$(date +%s); stop > /dev/null; expect "stop: a dispatcher that lost the first request is asked again, long before it is killed" "2 yes" "$(cat "$W/heard") $([ $(($(date +%s) - at)) -le 10 ] && echo yes)"
# The CI met it: a session that ends between two readings counted for all that it may spend, and no more as one under way, which ended the day
jq -n --arg at "$(date -u +%FT%TZ)" '{at: $at, state: "started", budget: 5, cost: null}' > "$W/rec"; jq '.state = "ended" | .cost = 1' "$W/rec" > "$W/rec.ended"
expect "the spending and the sessions under way are those of one moment" "5 1" "$(eval "$(sed -n '/^totals() {/,/^}/p' "$SID/dispatch.sh")"; every_record() { cat "$W/rec"; cp "$W/rec.ended" "$W/rec"; }; DAY="" FLOOR=0; totals; echo "$SPENT $LIVE")"
}

# 25. What is left of the second reviewer's quota, read before a start (atseandco/agent-delivery#72)
section_25() {
T="$PLUG/skills/fix-issue/codex-quota.json"; r5="$(jq .refuse.five_hours "$T")"
world; left $((r5 - 1)) 90; echo 'start; init; turn; tool; pr; result 2' > "$W/play"; go shop; sleep 8
expect "too little left of the second reviewer's quota: nothing starts" 0 "$(sessions)"; holds "too little left: said, with the limit" "the quota of the second reviewer is too low for a start: $((r5 - 1)) % left for five hours"
expect "and said once" 1 "$(grep -c "too low for a start" "$W/out")"
rm -f "$HOME/.local/state/agent-delivery/codex-quota.last.json"; left 90 90; upto '[ "$(sessions)" -ge 1 ]'; expect "once enough is left, the work starts by itself" yes "$([ "$(sessions)" -ge 1 ] && echo yes)"
}

"section_$1"
echo "== $pass passed, $fail failed"
[ "$fail" -eq 0 ]
