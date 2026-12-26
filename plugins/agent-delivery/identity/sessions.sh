# Sourced by claude-agent-update.sh, next.sh, skills/board/after-merge.sh and daily.sh: is a Claude Code session open in a clone?

# open_sessions <clone>: the process numbers of the Claude Code sessions open in it. Two sources, since
# neither is complete: the process table, for a process of Claude Code whose working directory is the
# clone or under it, whatever its configuration directory; and `claude agents --json`, which prints the
# active sessions, interactive and background, of the current configuration directory. Neither sees what
# CANNOT_TELL says. The files that a run leaves in .claude/logs/runs are not read: they stay after its
# session. Fails, with ERR, when one of them cannot be read.
CANNOT_TELL="cannot tell a session of another user, container or computer, nor one started in another directory that works in the clone"
open_sessions() {
  local here p cwd exe args found="" out
  here="$(cd "$1" && pwd -P)" || { ERR="cannot enter $1"; return 1; }
  [ -r /proc/self/comm ] || { ERR="no process table in /proc"; return 1; }
  while read -r p cwd; do
    [ "$cwd" = "$here" ] || [ "${cwd#"$here"/}" != "$cwd" ] || continue
    exe="$(readlink "$p/exe" 2> /dev/null)"
    mapfile -d '' -t args 2> /dev/null < "$p/cmdline" || args=()
    if [ "$(cat "$p/comm" 2> /dev/null)" = claude ] || [ "${exe##*/}" = claude ] || [[ "$exe" == */claude/versions/* ]] \
      || [[ "${args[0]:-}" =~ (^|/)claude$ ]] || [[ "${args[0]:-}" =~ (^|/)(node|bun)$ && "${args[1]:-}" =~ (/claude$|/claude-code/) ]]; then
      found="$found ${p#/proc/}"
    fi
  done < <(find /proc -mindepth 2 -maxdepth 2 -path '/proc/[0-9]*/cwd' -printf '%h %l\n' 2> /dev/null)
  out="$(claude agents --json < /dev/null 2> /dev/null)" \
    && out="$(jq -r --arg a "$1" --arg b "$here" '.[] | select(.cwd as $c | [$a, $b] | any(. as $d | $c == $d or ($c // "" | startswith($d + "/")))) | .pid // "unknown"' <<<"$out" 2> /dev/null)" \
    || { ERR="\`claude agents --json\` failed"; return 1; }
  # shellcheck disable=SC2086
  SESSIONS="$(printf '%s\n' $found $out | sort -un | paste -sd ' ' -)"
}

# alive <pid> <start time> <boot>: whether that very process still runs, since a number is used again
started_of() { sed 's/.*) //' "/proc/$1/stat" 2> /dev/null | cut -d ' ' -f 20; }   # field 22 of proc(5), after a name that may hold spaces
alive() { [ -n "$2" ] && [ "$3" = "$(cat /proc/sys/kernel/random/boot_id)" ] && [ "$(started_of "$1")" = "$2" ]; }

# What the dispatcher (dispatch.sh) started or set aside on this computer: a file for each session, <DISPATCH>/<owner>--<name>/<issue>-<session>.json,
# and one, <issue>.held.json, for an item that it could not start without the maintainer
DISPATCH="${XDG_STATE_HOME:-$HOME/.local/state}/agent-delivery/dispatch"
records_of() { [ ! -d "$DISPATCH/${1/\//--}" ] || find "$DISPATCH/${1/\//--}" -maxdepth 1 -name '*.json' -exec cat {} + | jq -sc 'sort_by(.at)[]'; }   # <repository>

# at_work <repository>: the sessions of the dispatcher whose worker still runs, as a JSON array
at_work() {
  local s pid started boot
  records_of "$1" | jq -r 'select(.state == "started") | "\(.session) \(.pid) \(.started) \(.boot)"' | while read -r s pid started boot; do ! alive "$pid" "$started" "$boot" || echo "$s"; done | jq -Rsc 'split("\n")'
}

# taken_up <repository> <issue>: a person starts that item: what the dispatcher left of it does not come back by itself (atseandco/agent-delivery#59)
taken_up() {
  local f
  for f in "$DISPATCH/${1/\//--}/$2"-*.json; do
    [ ! -e "$f" ] || ! jq -e '.back != null' "$f" > /dev/null 2>&1 || { jq '.back = null | .why += ". A person took it up"' "$f" > "$f.new" && mv -f "$f.new" "$f"; }
  done
}

# dispatched <repository> <issue>: DISPATCHED says that the dispatcher started that item, which only a person may start again; empty when it did not
dispatched() {
  DISPATCHED="$(records_of "$1" | jq -rs --argjson n "$2" 'map(select(.issue == $n and .session != null and .cleared == null)) | last // empty | "the dispatcher has started it already, on \(.at) in \(.workspace | sub("^.*/"; "")): \(.why)"' | tr -d '\000-\037\177')"
}
