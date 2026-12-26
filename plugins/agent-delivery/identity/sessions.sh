# Sourced by claude-agent-update.sh and by skills/board/after-merge.sh: is a Claude Code session open in a clone?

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
