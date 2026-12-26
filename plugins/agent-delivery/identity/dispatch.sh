# Sourced by claude-agent.sh for `claude-agent dispatch` (atseandco/agent-delivery#49): the work goes on without anyone watching, in an isolated
# environment only (ADR-ORG-008 section 5). machine.md says what that machine needs.
#
#   dispatch <name>...                  for real: refused anywhere but there. It lasts until a bound, or --stop
#   dispatch --dry-run <name>...        anywhere: what it would start, once. No session, no lock, no write on GitHub, no clone changed
#   dispatch --stop                     ends everything, running sessions included, and leaves no lock behind
#   dispatch --clear <name> <issue>     from a terminal: a person lets it start again an item that it had set aside
#
# What it starts, where, under which limits and with which lock is what next.sh decides for `next`: product, choose and take are its own. What
# differs is that nobody answers.
#
# - An item is started once. However its session ended, it is not started again until a person clears it. The items still open, without a pull request
#   that closes them, are named by `daily`, with those that the board says can start and that need the maintainer first: a protected path that is
#   not approved, a lock that a dead session left.
# - The environment and the bounds are in one file, MACHINE, which root owns and this user cannot write. It is read again while sessions
#   run, and all of the environment before each start: once it no longer holds, everything stops.
# - A session is `claude -p` with the item's command (https://code.claude.com/docs/en/headless). It gets no permission from here: what would ask is denied, and
#   the mode is that of the settings, as in a supervised session. Everything stops when its stream or its workspace shows that the plugin's
#   hooks did not run, or when it starts in bypassPermissions.
# - The day is that of UTC. What a session spends is known at its end alone: until then it counts for its own bound, usd_per_session, which Claude Code
#   holds (--max-budget-usd). Estimates, at list price.
# - A quota that is exhausted: the session under way waits in its own process until the time given (CLAUDE_CODE_RETRY_WATCHDOG), and nothing else starts
#   before. The second reviewer's quota ends its run, which declares it: the item is set aside, and nothing starts before the time that
#   the reviewer gave, since every command needs it. A quota without a time ends the dispatcher. No reviewer or model takes the place of another.
#
# A process each: the dispatcher; for each session a worker (`dispatch --session`, which the dispatcher alone may start), which holds the lock; the
# session. The last two carry AGENT_DELIVERY_DISPATCH in their environment, and so does all that they start: that is how --stop finds them.
#
# The records are this user's, so that an agent could rewrite them: a running dispatcher stops when they say less than it saw itself.
#
# From the caller: what next.sh needs, and SELF.

MACHINE=/etc/agent-delivery/machine.json
SOCKETS="/run/docker.sock /var/run/docker.sock"
OPEN_SOCKETS=/proc/net/unix
TICK=5      # seconds between two looks at the sessions of this computer
POLL=600    # seconds between two readings of GitHub when nothing can start
GRACE=45    # seconds that a session has to end: its SessionEnd hooks have 30 (claude-agent.sh)
CLAUDE_MIN=2.1.348   # the first that gives the time of a quota in its stream: https://code.claude.com/docs/en/headless#handle-api-retries

nap() { sleep "$1" & wait $!; }   # a signal is served at once
now() { date +%s; }
plain() { tr '\n' ' ' | tr -d '\000-\037\177' | sed 's/ *$//'; }
say() { echo "$(date -u +%FT%TZ) $(plain <<< "$1")"; }
edit() { # <record> <jq arguments>...: in one move
  local f="$1"; shift; jq "$@" "$f" > "$f.new" && mv -f "$f.new" "$f"
}
every_record() { [ ! -d "$DISPATCH" ] || find "$DISPATCH" -mindepth 2 -maxdepth 2 -name '*.json' ! -name '*.held.json' "$@"; }

# ---- the environment ---------------------------------------------------------------------------------------------------
root_alone() { # <file>: fails, with ERR, unless root alone can write it, and every directory above it
  local p="$1" owner mode
  [ -e "$p" ] || { ERR="$p is missing"; return 1; }
  while :; do
    [ ! -L "$p" ] || { ERR="$p is a link"; return 1; }
    read -r owner mode < <(stat -c '%u %a' "$p") || { ERR="who can write $p cannot be told"; return 1; }
    [ "$owner" = 0 ] && [ $((8#$mode & 8#022)) -eq 0 ] || { ERR="$p can be written by another user than root"; return 1; }
    [ "$p" != / ] || break
    p="$(dirname "$p")"
  done
  [ -f "$1" ] && [ -r "$1" ] || { ERR="$1 is not a file that can be read"; return 1; }
  [ ! -w "$1" ] || { ERR="this user can write $1"; return 1; }
}

declared() { # fails, with ERR, unless the file of root says so
  root_alone "$MACHINE" || return 1
  jq -e '.isolated == true' "$MACHINE" > /dev/null 2>&1 || { ERR="$MACHINE does not declare this environment isolated"; return 1; }
}

not_isolated() { # why this environment is not an isolated one, a reason a line; nothing when it is
  local s uid owner said mine later
  uid="$(id -u)"
  [ "$uid" -ne 0 ] || echo "this user is root"
  declared || echo "$ERR"
  # The groups of this process, and those that its user gets at the next login
  # Every answer below is read whole before it is searched: under pipefail, a `grep -q` that ends first makes its pipe fail, and the refusal is lost
  mine="$(id -Gn)" && later="$(id -Gn "$(id -un)")" && [ -n "$mine" ] && [ -n "$later" ] || echo "the groups of this user cannot be told"
  [[ " $mine $later " != *" docker "* ]] || echo "this user is in the docker group, which gives the rights of root"
  if command -v sudo > /dev/null 2>&1; then
    said="$(LC_ALL=C sudo -n -l < /dev/null 2> /dev/null)"
    if sudo -n true < /dev/null > /dev/null 2>&1 || [[ "$said" == *NOPASSWD* ]]; then echo "this user can use sudo without a password"; fi
  fi
  while IFS= read -r s; do
    [ -S "$s" ] && [ -w "$s" ] || continue
    read -r owner _ < <(stat -c '%u %a' "$s")
    [ "$owner" = "$uid" ] || echo "this user can reach the Docker socket $s, which is not its own"
  done < <({ tr ' ' '\n' <<< "$SOCKETS"; awk '{ print $NF }' "$OPEN_SOCKETS" 2> /dev/null | grep -E '/docker[^/]*\.sock$'; } | sort -u)
  if command -v docker > /dev/null 2>&1 && said="$(timeout 20 docker info --format '{{json .SecurityOptions}}' < /dev/null 2> /dev/null)" && [ -n "$said" ]; then
    [[ "$said" == *rootless* ]] || echo "the Docker that answers this user is not rootless"
  fi
}

bounds() { # AT_ONCE, PER_DAY, USD_DAY and USD_SESSION; fails, with ERR
  local k v all=()
  for k in sessions_at_once sessions_per_day usd_per_day usd_per_session; do
    v="$(jq -er --arg k "$k" '.[$k] | select(type == "number" and . > 0 and (($k | startswith("usd")) or . == floor))' "$MACHINE" 2> /dev/null)" || { ERR="the bound $k cannot be read in $MACHINE"; return 1; }
    all+=("$v")
  done
  AT_ONCE="${all[0]}" PER_DAY="${all[1]}" USD_DAY="${all[2]}" USD_SESSION="${all[3]}"
}

machine_holds() { # fails, with ERR
  ERR="$(not_isolated | paste -sd ';' - | sed 's/;/; /g')"
  [ -z "$ERR" ] && bounds
}

# ---- the processes -----------------------------------------------------------------------------------------------------
marked() { # <variable>=<value>: the processes that carry it, but this one
  local p; grep -lzsxF -- "$1" /proc/[0-9]*/environ | while IFS= read -r p; do p="${p#/proc/}"; p="${p%/environ}"; [ "$p" = "$$" ] || echo "$p"; done
}
gone() { # <variable>=<value> <seconds>: whether none is left by then
  local end=$(($(now) + $2)); while [ -n "$(marked "$1")" ]; do [ "$(now)" -lt "$end" ] || return 1; sleep 0.2; done
}
end_marked() { # <variable>=<value>: asked first, then killed
  # shellcheck disable=SC2046
  kill -TERM $(marked "$1") 2> /dev/null
  until gone "$1" "$GRACE"; do kill -KILL $(marked "$1") 2> /dev/null; done
}

close_dead() { # the records whose worker is no more: what is known of them, and their lock
  local f pid started boot lock why="${1:-its session died, and nothing says how far it went}"
  while IFS= read -r f; do
    [ "$(jq -r .state "$f" 2> /dev/null)" = started ] || continue
    { read -r pid; read -r started; read -r boot; read -r lock; } < <(jq -r '.pid, .started, .boot, .lock' "$f")
    ! alive "$pid" "$started" "$boot" || continue
    [ "$(jq -r '"\(.pid) \(.started)"' "$lock" 2> /dev/null)" != "$pid $started" ] || rm -f "$lock"
    edit "$f" --arg at "$(date -u +%FT%TZ)" --arg why "$why" '.state = "ended" | .ended_at = $at | .why = $why'
  done < <(every_record)
}

stop_all() { # the workers first, which end their session and free their lock; then whatever is left
  local p f lock pid workers=""
  for p in $(marked "AGENT_DELIVERY_DISPATCH=$DISPATCH"); do grep -qzs '^AGENT_DELIVERY_SESSION=' "/proc/$p/environ" || workers="$workers $p"; done
  # shellcheck disable=SC2086
  [ -z "$workers" ] || kill -TERM $workers 2> /dev/null
  gone "AGENT_DELIVERY_DISPATCH=$DISPATCH" $((GRACE + 15)) || end_marked "AGENT_DELIVERY_DISPATCH=$DISPATCH"
  close_dead "stopped by the stop command, or with the dispatcher: its workspace may hold work"
  for lock in "${DISPATCH%/*}"/locks/*/*.json; do   # one written by a worker that was killed before its record
    pid="$(jq -r .pid "$lock" 2> /dev/null)" || continue
    [[ " $workers " != *" $pid "* ]] || kill -0 "$pid" 2> /dev/null || rm -f "$lock"
  done
}

dispatcher_alive() { # PID, of the dispatcher of this user
  local started boot
  { read -r PID && read -r started && read -r boot; } < <(jq -r '.pid, .started, .boot' "$DISPATCH/dispatcher.json" 2> /dev/null) && alive "$PID" "$started" "$boot"
}

stop_command() {
  local n asked="" end=$(($(now) + 2 * GRACE + 30))
  [ -d "$DISPATCH" ] || { echo "nothing runs"; return 0; }
  n="$(every_record -exec cat {} + | jq -s 'map(select(.state == "started")) | length')"
  # .stop first, which a dispatcher reads as it starts; then the lock of the one that runs. Both are kept until all is done
  exec 7> "$DISPATCH/.stop" 8> "$DISPATCH/.one"
  flock -w $((2 * GRACE + 60)) 7 || die 1 "another stop is under way"
  until flock -n 8; do
    if dispatcher_alive; then
      if [ "$asked" != "$PID" ]; then kill -TERM "$PID"; asked="$PID"; elif [ "$(now)" -ge "$end" ]; then kill -KILL "$PID"; fi
    elif [ "$(now)" -ge $((end + 30)) ]; then die 1 "another process holds $DISPATCH/.one"; fi
    sleep 0.2
  done
  if [ -z "$asked" ] && [ "$n" -eq 0 ] && [ -z "$(marked "AGENT_DELIVERY_DISPATCH=$DISPATCH")" ]; then echo "nothing runs"; return 0; fi
  stop_all; rm -f "$DISPATCH/dispatcher.json"
  [ -z "$(marked "AGENT_DELIVERY_DISPATCH=$DISPATCH")" ] || die 1 "processes are left: $(marked "AGENT_DELIVERY_DISPATCH=$DISPATCH" | paste -sd ' ' -)"
  echo "stopped: the dispatcher, and $n session(s). No lock of theirs is left; their workspaces may hold work, which \`daily\` names"
}

# ---- one session: the worker -------------------------------------------------------------------------------------------
# What next.sh asks when nobody is there to answer. alone <issue>: fails, with ERR, for one that a person alone may start
alone() {
  dispatched "$REPO" "$1"
  [ -z "$DISPATCHED" ] || { ERR="$DISPATCHED"; return 1; }
  [ -z "${DEAD[$1]:-}" ] || { ASKS=1; ERR="its lock was left by a session that died, ${DEAD[$1]}: look there for work that was not pushed, then start it with \`claude-agent next\`"; return 1; }
}
held() { echo "$DISPATCH/${REPO/\//--}/$N.held.json"; }
asks() { # an item that cannot start: kept for `daily` when it needs the maintainer
  [ "$DRY" -eq 0 ] || return 0
  if [ "$ASKS" -eq 0 ]; then rm -f "$(held)"; return; fi
  mkdir -p "$DISPATCH/${REPO/\//--}" && jq -n --arg r "$REPO" --argjson n "$N" --arg w "$ERR" --arg at "$(date -u +%FT%TZ)" '{repository: $r, issue: $n, state: "held", at: $at, why: $w}' > "$(held).new" && mv -f "$(held).new" "$(held)"
}

# What matters in the stream, a short line each. A `rejected` without a time is a limit whose end is not known (https://code.claude.com/docs/en/agent-sdk/typescript#message-types)
EVENTS='fromjson? | objects
  | def results: [.message.content | arrays | .[] | select(.type? == "tool_result" and .is_error? != true) | .tool_use_id];
    if .type == "system" and .subtype == "init" then {e: "init", mode: .permissionMode, plugins: [.plugins[]?.name]}
    elif .type == "system" and .subtype == "api_retry" and .usage_limit != null then {e: "limit", until: .usage_limit.resets_at}
    elif .type == "rate_limit_event" and .rate_limit_info.status == "rejected" then {e: "limit", until: .rate_limit_info.resetsAt}
    elif .type == "assistant" then {e: "turn"}
    elif .type == "user" and results != [] then {e: "tool", ids: results}
    elif .type == "result" then {e: "result", error: .is_error, subtype, status: .api_error_status, cost: .total_cost_usd, denied: (.permission_denials // [] | length)}
    else empty end'

look() { # fails, with ERR, when the plugin's hooks did not run. LIMIT is the time that a quota gave, `unknown` for one that gave none
  local said
  # run-guards.sh, in the plugin, notes each call that it checks, before the tool runs: no other hook can stand for it. The stream is
  # copied first, so that the note of every result in the copy is there when the notes are read
  cp "$SEEN" "$TMP/look" || return 0
  said="$(jq -rs --rawfile guards <(cat "$DIR/.claude/logs/runs/$SESSION.guards" 2> /dev/null) --arg start "$([ -s "$DIR/.claude/logs/runs/$SESSION.start" ] && echo yes)" '
    (map(select(.e == "init")) | first) as $i | any(.[]; .e | IN("turn", "tool", "result")) as $at_work
    | ([.[] | select(.e == "tool") | .ids[]] - ($guards | split("\n"))) as $unseen | map(select(.e == "limit") | .until) as $limits
    | (if $limits != [] and ($limits | last) == null then "unknown" else ($limits | map(numbers) | max // 0 | floor) end),
      (if $i.mode == "bypassPermissions" then "it started in the mode bypassPermissions, which checks nothing"
       elif $i != null and ($i.plugins | index("agent-delivery")) == null then "the plugin was not loaded"
       elif $i != null and $at_work and $start == "" then "the plugin'"'"'s hook at the start of the session left no trace"
       elif $unseen != [] then "a tool ran without the plugin'"'"'s guard before it"
       else "" end)' "$TMP/look" 2> /dev/null)" || return 0   # a line that is being written: the next look reads it
  LIMIT="${said%%$'\n'*}" ERR="$(sed -n 2p <<< "$said")"
  if [ "$LIMIT" = unknown ]; then [ "$NOTED" = unknown ] || edit "$RECORD" '.halt = "soft"'; NOTED=unknown   # the dispatcher sees it at once
  elif [ "$LIMIT" != 0 ] && [ "$LIMIT" != "$NOTED" ]; then edit "$RECORD" --argjson t "$LIMIT" '.limit_until = $t'; NOTED="$LIMIT"; fi
  [ -z "$ERR" ]
}

finish() { # <why> [<halt>]: soft, nothing more is to start; hard, everything is to stop
  local cost; cost="$(jq -s 'map(select(.e == "result").cost | numbers) | last' "$SEEN" 2> /dev/null)"
  edit "$RECORD" --arg at "$(date -u +%FT%TZ)" --arg why "$(plain <<< "$1")" --arg halt "${2:-}" --argjson cost "${cost:-null}" '.state = "ended" | .ended_at = $at | .why = $why | .halt = $halt | .cost = $cost'
}
interrupted() { trap '' TERM INT HUP; end_marked "AGENT_DELIVERY_SESSION=$SESSION"; finish "stopped by the stop command, or with the dispatcher: its workspace may hold work"; exit 143; }

reviewer_back() { # <those words>: the time at which that quota comes back; nothing when they give none
  local t at
  t="$(grep -oE 'try again at ([A-Z][a-z]{2} [0-9]{1,2}(st|nd|rd|th), [0-9]{4} )?[0-9]{1,2}:[0-9]{2} [AP]M' <<< "$1" | tail -n 1 | sed -E 's/^try again at //; s/([0-9])(st|nd|rd|th),/\1,/')"
  [ -n "$t" ] && at="$(LC_ALL=C date -d "$t" +%s 2> /dev/null)" || return 0
  # An hour alone is the next one
  if [[ "$t" != *,* ]] && [ "$at" -lt "$(jq -r '.at | fromdateiso8601' "$RECORD")" ]; then at=$((at + 86400)); fi
  echo "$at"
}

conclude() { # <exit code>: how the session ended, in its record
  local rc=0 error subtype status denied why stop back limited
  { read -r error; read -r subtype; read -r status; read -r denied; } < <(jq -rs 'map(select(.e == "result")) | last // {error: "none"} | .error, .subtype, .status // "unknown", .denied' "$SEEN" 2> /dev/null)
  # The API, the login or the plan refused, and would refuse the next one as well
  if [ "$error" = none ] || { [ "$error" = true ] && { [ "$subtype" = success ] || [ "$status" != unknown ]; }; }; then
    if [ "$LIMIT" != unknown ] && [ "$LIMIT" -gt 0 ]; then finish "its session was ended by a quota, back at $(date -u -d "@$LIMIT" +%FT%TZ)"
    elif [ "$LIMIT" = unknown ] || [ "$status" = 429 ]; then finish "its session was ended by a quota that gave no time" soft
    else finish "its session could not work (exit $1, API status $status): look at $STREAM and at ${STREAM%.stream}.err" soft; fi
    return
  fi
  as bash "$BOARD" item --json "$N" > "$TMP/after" 2> /dev/null || rc=$?
  if [ "$rc" -eq 4 ]; then finish "a pull request closes it"; return; fi
  why="its session ended without a pull request"
  [ "$subtype" != error_max_budget_usd ] || why="its session reached usd_per_session and was cut"
  [ "$rc" -ne 0 ] || why="$why; the board says: $(jq -r '.rows[0] | "\(.why); next: \(.next)"' "$TMP/after")"
  [ "${denied:-0}" = 0 ] || [ "$denied" = null ] || why="$why. $denied call(s) were denied, since nobody could answer"
  stop="$(pages "repos/$REPO/issues/$N/comments?since=$(jq -r .at "$RECORD")&per_page=100" 2> /dev/null | jq -r --slurpfile p "$PROFILE" --arg at "$(jq -r .at "$RECORD")" \
    '[.[] | select(.created_at >= $at and (.user.login | IN($p[0].logins.agent, $p[0].logins.maintainer))) | .body // "" | split("\n")[0] | sub("\r$"; "") | select(startswith("Run stopped: ")) | ltrimstr("Run stopped: ")] | last // empty')"
  # What review.sh kept of the second reviewer's last call, when that call failed
  limited="$(grep -s 'usage limit' "$DIR/.claude/logs/runs/$SESSION.reviewer")"
  if [ "$stop" = reviewer-unavailable ] || [ -n "$limited" ]; then
    back="$(reviewer_back "$limited")"
    if [ -n "$back" ]; then edit "$RECORD" --argjson t "$back" '.limit_until = $t'; finish "$why. The second reviewer's quota was exhausted until $(date -u -d "@$back" +%FT%TZ)"; return; fi
    finish "$why. The second reviewer was unavailable, and gave no time" soft; return
  fi
  finish "$why"
}

worker() { # <name>
  local rc mask
  dispatcher_alive && [ "$PID" = "$PPID" ] || die 1 "only a running dispatcher starts a session"
  trap 'exit 143' TERM INT HUP
  machine_holds || die 1 "$ERR"
  line_of "$1" || usage
  ALONE=1; product "$1"; choose "$1"; show; rm -f "$(held)"; take
  # The choice took its time, and root may have changed the bounds meanwhile: those read here are those of this session. One worker chooses at a time
  DAY="" FLOOR=0; machine_holds && fits || die 1 "$ERR"
  mask="$(umask)"; umask 077
  SESSION="$(cat /proc/sys/kernel/random/uuid)" NOTED="" LIMIT=0
  RECORD="$DISPATCH/${REPO/\//--}/$N-$SESSION.json" STREAM="${DISPATCH:?}/${REPO/\//--}/$N-$SESSION.stream" SEEN="$TMP/seen"; : > "$SEEN"
  mkdir -p "${RECORD%/*}" && jq -n --slurpfile l "$MINE" --arg name "$1" --arg c "$COMMAND_OF" --arg s "$SESSION" --arg lock "$MINE" --argjson usd "$USD_SESSION" --arg w "its session is at work, or died" \
    '$l[0] + {name: $name, command: $c, session: $s, lock: $lock, state: "started", budget: $usd, cost: null, why: $w}' > "$RECORD.new" && mv -f "$RECORD.new" "$RECORD" || die 1 "the record of #$N cannot be written"
  echo "$RECORD" > "$DISPATCH/.began.$$.new" && mv -f "$DISPATCH/.began.$$.new" "$DISPATCH/.began.$$"
  trap interrupted TERM INT HUP
  dispatcher_alive || interrupted

  (umask "$mask"; cd "$DIR" && exec env AGENT_DELIVERY_SESSION="$SESSION" setsid "${AS[@]}" \
    env -u CLAUDE_CODE_EVEN_MORE_DANGEROUSLY_SKIP_PERMISSIONS CLAUDE_CODE_RETRY_WATCHDOG=1 CLAUDE_CODE_PRINT_BG_WAIT_CEILING_MS=1800000 \
    claude -p --session-id "$SESSION" --output-format stream-json --verbose --include-hook-events --permission-prompts none --max-budget-usd "$USD_SESSION" "$COMMAND_OF") \
    < /dev/null 2> "${STREAM%.stream}.err" > >(tee "$STREAM" | jq --unbuffered -Rc "$EVENTS" > "$SEEN"; : > "$SEEN.end") &
  CLAUDE=$!
  while kill -0 "$CLAUDE" 2> /dev/null; do
    look || { trap '' TERM INT HUP; rc="$ERR"; end_marked "AGENT_DELIVERY_SESSION=$SESSION"; finish "the plugin's hooks are not proven: $rc" hard; exit 1; }
    nap "$TICK"
  done
  rc=0; wait "$CLAUDE" || rc=$?
  for ((i = 0; i < 50; i++)); do [ ! -e "$SEEN.end" ] || break; sleep 0.1; done
  look || { finish "the plugin's hooks are not proven: $ERR" hard; exit 1; }
  end_marked "AGENT_DELIVERY_SESSION=$SESSION"   # what it left running
  conclude "$rc"
}

# ---- the dispatcher ----------------------------------------------------------------------------------------------------
halt() { # <soft or hard> <why>: a hard one takes the place of a soft one
  [ "$HALT" != hard ] && [ "$HALT" != "$1" ] || return 0
  HALT="$1"; say "$2. $([ "$1" = hard ] && echo "Everything stops" || echo "Nothing more is started; what is under way ends first")"
}
running() { local all; all="$(jobs -rp)"; [[ $'\n'"$all"$'\n' == *$'\n'"$1"$'\n'* ]]; }   # <pid>: a worker of this dispatcher
once() { [ "${TOLD[$1]:-}" = "$2" ] || { TOLD[$1]="$2"; say "$2"; }; }   # <subject> <words>: said when it changes

totals() { # LIVE sessions under way, and the day so far: COUNT sessions, SPENT dollars at most, and UNTIL, when a quota is back; fails, with ERR
  local day floor; day="$(date -u +%F)"
  read -r COUNT SPENT UNTIL < <(every_record -exec cat {} + | jq -rs --arg d "$day" '"\([.[] | select(.at[:10] == $d)] | length) \([.[] | select(.state == "started" or .at[:10] == $d or (.ended_at // "")[:10] == $d) | .cost // .budget] | add // 0) \([.[].limit_until | numbers] | max // 0 | floor)"' 2> /dev/null) \
    && [ -n "$UNTIL" ] || { ERR="the records of the sessions cannot be read in $DISPATCH"; return 1; }
  # What this very process has seen cannot become less within a day
  LIVE="$(every_record -exec cat {} + | jq -s 'map(select(.state == "started")) | length')"
  floor="$(jq -n --arg a "$DAY" --arg b "$day" --argjson c "$COUNT" --argjson f "$FLOOR" '$a == $b and $c < $f')"
  [ "$floor" = false ] || { ERR="the records of the sessions in $DISPATCH were changed: $COUNT today, and $FLOOR were seen"; return 1; }
  DAY="$day" FLOOR="$COUNT"
}

fits() { # whether the bounds that were read leave room for one more session; fails, with ERR and what is in the way, BLOCKED
  local since
  BLOCKED=records; totals || return 1
  # A session of this dispatcher after which nothing is to start, even while another one is being prepared
  since="$(jq -r .at "$DISPATCH/dispatcher.json" 2> /dev/null)"
  BLOCKED=halted; ERR="$(every_record -exec cat {} + | jq -rs --arg t "$since" 'map(select((.halt // "") != "" and (.state == "started" or .ended_at > $t))) | last // empty | "nothing more is to start after #\(.issue): \(if .state == "started" then "a quota is exhausted, and gave no time" else .why end)"')"
  [ -z "$ERR" ] || return 1
  BLOCKED=quota; [ "$UNTIL" -le "$(now)" ] || { ERR="a quota is exhausted: nothing starts before $(date -u -d "@$UNTIL" +%FT%TZ)"; return 1; }
  BLOCKED=day; [ "$COUNT" -lt "$PER_DAY" ] || { ERR="the bound sessions_per_day is reached: $COUNT of $PER_DAY on $DAY (UTC)"; return 1; }
  BLOCKED=busy; [ "$LIVE" -lt "$AT_ONCE" ] || { ERR="the bound sessions_at_once is reached: $LIVE of $AT_ONCE"; return 1; }
  BLOCKED=spent; [ "$(jq -n --argjson s "$SPENT" --argjson u "$USD_SESSION" --argjson d "$USD_DAY" '$s + $u <= $d')" = true ] \
    || { ERR="the bound usd_per_day is reached: est. \$$SPENT of \$$USD_DAY on $DAY (UTC), and a session may spend \$$USD_SESSION (usd_per_session)"; return 1; }
}

room() { # whether one more session may start now
  if fits; then machine_holds && return 0; halt hard "$ERR"; return 1; fi
  case "$BLOCKED" in
    records) halt hard "$ERR" ;;
    quota) once quota "$ERR" ;;
    day|halted) halt soft "$ERR" ;;
    spent) [ "$LIVE" -gt 0 ] || halt soft "$ERR" ;;   # a session under way may still end below its bound
  esac
  return 1
}

reap() { # the workers that have ended, and what they say
  local pid f
  for pid in "${!WORK[@]}"; do
    if running "$pid"; then
      [ "$(jq -r '.halt // ""' "${WORK[$pid]}")" != soft ] || halt soft "#$(jq -r .issue "${WORK[$pid]}"): a quota is exhausted, and gave no time"
      continue
    fi
    f="${WORK[$pid]}"; unset "WORK[$pid]"; NEXT=0
    if [ "$(jq -r .state "$f" 2> /dev/null)" = started ]; then end_marked "AGENT_DELIVERY_SESSION=$(jq -r .session "$f")"; close_dead; fi
    say "#$(jq -r .issue "$f"): $(jq -r .why "$f")"
    case "$(jq -r '.halt // ""' "$f")" in hard) halt hard "#$(jq -r .issue "$f"): the hooks of the plugin are the guards of a session" ;; soft) halt soft "the next session would end the same way" ;; esac
  done
}

begin() { # <name>: one worker; succeeds once its session is on its way
  local pid out="$DISPATCH/.said"
  setsid env AGENT_DELIVERY_DISPATCH="$DISPATCH" bash "$SELF" dispatch --session "$1" < /dev/null > "$out" 2>&1 8>&- &
  pid=$!
  while [ "$HALT" != hard ] && [ ! -e "$DISPATCH/.began.$pid" ] && running "$pid"; do nap "$TICK"; reap; done
  if [ -e "$DISPATCH/.began.$pid" ]; then
    WORK[$pid]="$(cat "$DISPATCH/.began.$pid")"; rm -f "$DISPATCH/.began.$pid"
    FLOOR=$((FLOOR + 1))   # seen, before the records are read again
    TOLD[$1]=""; say "$(jq -r '"#\(.issue) of \(.name) starts in \(.workspace | sub("^.*/"; "")): \(.command)"' "${WORK[$pid]}")"
    return 0
  fi
  once "$1" "$1: nothing starts. $(tail -n 4 "$out")"
  return 1
}

simulate() { # <name>...
  local reasons n
  reasons="$(not_isolated)"
  if [ -n "$reasons" ]; then echo "A real run is refused here:"; sed 's/^/  - /' <<< "$reasons"; else echo "This environment is declared isolated."; fi
  if bounds; then echo "Bounds: $AT_ONCE session(s) at once, $PER_DAY a day, est. \$$USD_DAY a day, \$$USD_SESSION a session"; else echo "Bounds: $ERR; a real run would stop there"; fi
  for n in "$@"; do
    echo; echo "== $n"
    (ALONE=1 DRY=1; line_of "$n"; product "$n"; choose "$n"; show; echo "Simulated : nothing was started, locked or written; the clone is read as it is, not brought up to date") 2>&1
  done
  return 0
}

dispatch() {
  local mode=run n why names=()
  case "${1:-}" in
    --session) [ $# -eq 2 ] || usage; worker "$2"; return ;;
    --dry-run) mode=dry; shift ;;
    --clear) [ $# -eq 3 ] && [[ "$3" =~ ^[1-9][0-9]*$ ]] && line_of "$2" || usage; clear_command "$2" "$3"; return ;;
  esac
  [ $# -gt 0 ] || usage
  for n in "$@"; do line_of "$n" || usage; names+=("$n"); done
  if [ "$mode" = dry ]; then simulate "${names[@]}"; return; fi

  [ -z "${AGENT_DELIVERY_SESSION:-}" ] || die 1 "a session does not start a dispatcher"
  for n in claude jq flock setsid; do command -v "$n" > /dev/null 2>&1 || die 1 "$n not found"; done
  machine_holds || die 1 "refused: $ERR. Only \`dispatch --dry-run\` runs here"
  n="$(claude --version 2> /dev/null | grep -oE '^[0-9]+\.[0-9]+\.[0-9]+')"
  [ "$(printf '%s\n' "$CLAUDE_MIN" "${n:-0}" | sort -V | head -n 1)" = "$CLAUDE_MIN" ] || die 1 "Claude Code ${n:-of an unknown version} does not give the time of a quota: $CLAUDE_MIN or later is needed"
  stable_copy
  # The mask of this user is for its sessions, not for what is kept here: a stream holds all that a session read
  (umask 077; mkdir -p "$DISPATCH") && chmod 700 "$DISPATCH" || die 1 "cannot write $DISPATCH"
  exec 8> "$DISPATCH/.one" && flock -n 8 || die 1 "a dispatcher is already running, or being stopped"
  # Read once .one is held: a stop that comes later finds this dispatcher
  { exec 7> "$DISPATCH/.stop" && flock -n 7; } || die 1 "a dispatcher is being stopped"
  exec 7>&-
  [ -z "$(marked "AGENT_DELIVERY_DISPATCH=$DISPATCH")" ] || die 1 "sessions of an earlier dispatcher are still at work: run \`claude-agent dispatch --stop\` first"
  close_dead; rm -f "$DISPATCH"/.began.*

  declare -gA WORK=() TOLD=()
  HALT="" NEXT=0 DAY="" FLOOR=0
  jq -n --argjson p "$$" --arg s "$(started_of $$)" --arg b "$(cat /proc/sys/kernel/random/boot_id)" --arg at "$(date -u +%FT%TZ)" '{pid: $p, started: $s, boot: $b, at: $at}' > "$DISPATCH/dispatcher.json" || die 1 "cannot write $DISPATCH"
  trap 'halt hard "asked to stop"' TERM INT HUP
  trap 'rm -f "$DISPATCH/dispatcher.json"' EXIT
  say "dispatcher: ${names[*]}; $AT_ONCE session(s) at once, $PER_DAY a day, est. \$$USD_DAY a day, \$$USD_SESSION a session"
  while :; do
    reap
    [ -n "$HALT" ] || { declared && bounds; } || halt hard "$ERR"   # the rest, which asks sudo and Docker, before each start
    [ -n "$HALT" ] || totals || halt hard "$ERR"
    if [ "$HALT" = hard ]; then trap '' TERM INT HUP; stop_all; break; fi
    if [ "$HALT" = soft ] && [ "${#WORK[@]}" -eq 0 ]; then break; fi
    if [ -z "$HALT" ] && [ "$(now)" -ge "$NEXT" ]; then
      why=none
      for n in "${names[@]}"; do room || { why=full; break; }; ! begin "$n" || why=started; done
      # A quota and a full house are looked at again at the next tick, on this computer alone; GitHub, after POLL
      [ "$why" != none ] || NEXT=$(($(now) + POLL))
    fi
    [ "$HALT" = hard ] || nap "$TICK"
  done
  say "the dispatcher has ended. \`claude-agent daily <name>\` names what was set aside"
  exit 1
}

clear_command() { # <name> <issue>
  local f found=0
  [ -t 0 ] && [ -z "${AGENT_DELIVERY_SESSION:-}" ] || die 1 "only a person lets an item start again: run it from a terminal"
  while IFS= read -r f; do
    jq -e --arg n "$1" --argjson i "$2" '.name == $n and .issue == $i and .state == "ended" and .cleared == null' "$f" > /dev/null 2>&1 || continue
    edit "$f" --arg at "$(date -u +%FT%TZ)" '.cleared = $at' && found=1
  done < <(every_record)
  [ "$found" -eq 1 ] || die 1 "nothing to clear: the dispatcher of this computer has not set #$2 of $1 aside after a session"
  echo "#$2 of $1 may start again, when the board says so"
}
