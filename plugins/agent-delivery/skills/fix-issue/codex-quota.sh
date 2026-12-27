#!/usr/bin/env bash
# What is left of the second reviewer's quota, read without a model (atseandco/agent-delivery#72), and what it lets start.
#
#   codex-quota.sh read                     one line of JSON: {at, five_hours, week, unknown}. A window is {left, back}: the percentage
#                                           that is left and the time, in seconds, at which it comes back; null when the CLI did not
#                                           give it. unknown says why nothing could be read, and is null otherwise
#   codex-quota.sh check [--low-quota] [--beside <work>]... [--repository <owner>/<name>] [--max-age <seconds>]
#                                           for a person, before work that calls the reviewer starts: both limits and when each comes
#                                           back, then a line WARNING or REFUSED. --beside names work that is under way; --repository adds
#                                           the launches that claude-agent holds for that product on this computer. --max-age takes a
#                                           reading of this computer that is no older, for a caller that asks often
#   codex-quota.sh begin <pid>              around a call to the reviewer, by the process that makes it (review.sh): begin keeps what
#   codex-quota.sh end <pid>                was left, end prints {before, after, beside, window_back, usable} for the call's record
#
# The reading: `codex app-server`, asked `account/rateLimits/read` on its standard input, answers `rateLimits.primary` and
# `.secondary`, each {usedPercent, windowDurationMins, resetsAt}. Seen on 2026-12-27 in the schema that Codex CLI 0.180.0 generates
# (`codex app-server generate-json-schema`). These are slots: a window is told by its length, 300 minutes or 10080, and either may
# be missing. An older CLI is not asked: nothing says that it answers. The server is started in an empty directory, never in a
# repository, and is given CODEX_QUOTA_SECONDS (12) to answer. The answer also holds the account's identifier, which is never
# written, in a file or on a terminal; nor are the words of an error, which may hold it.
#
# Not known is never a refusal and never a zero: an old CLI, no login, no answer, a missing window are said as such.
#
# The thresholds are in codex-quota.json, beside this file. A percentage does not say how many tokens it is: `end` exists so
# that the records come to say it. `usable` is false when another call to the reviewer ran on this computer meanwhile, when a
# window came back during the call, or when an end is not known: such a measure tells what the account can still carry, never
# what one call costs. What it does not see: a call made on another computer with the same account.
#
# State, under ${XDG_STATE_HOME:-~/.local/state}/agent-delivery: codex-calls/<pid>.json, one for each call under way, and <pid>.beside when another began meanwhile; codex-quota.last.json,
# the last reading, for --max-age; locks/, which claude-agent writes (identity/next.sh).
#
# Exit: 0; 16 from check, refused; 2 usage.

set -uo pipefail

HERE="$(dirname "$(realpath "$0")")"
MIN=0.180.0
SECONDS_GIVEN="${CODEX_QUOTA_SECONDS:-12}"
STATE="${XDG_STATE_HOME:-$HOME/.local/state}/agent-delivery"
CALLS="$STATE/codex-calls"
THRESHOLDS="$HERE/codex-quota.json"

die() { echo "codex-quota: $2" >&2; exit "$1"; }
command -v jq > /dev/null 2>&1 || die 2 "jq is required"
[[ "$SECONDS_GIVEN" =~ ^[1-9][0-9]*$ ]] || die 2 "CODEX_QUOTA_SECONDS must be a number of seconds: $SECONDS_GIVEN"

unknown() { jq -cn --arg w "$1" --argjson at "$(date +%s)" '{at: $at, five_hours: null, week: null, unknown: $w}'; }
started_of() { sed 's/^.*) //' "/proc/$1/stat" 2> /dev/null | cut -d ' ' -f 20; }
alive() { local s; s="$(started_of "$1")"; [ -n "$s" ] && [ "$s" = "$2" ]; }   # <pid> <its start>: a number is used again

# ---- the reading -------------------------------------------------------------------------------------------------------
ask() { # the CLI's answer to account/rateLimits/read, on stdout; fails when none came in time
  local dir line="" id rc=1 pid to from
  dir="$(mktemp -d)" || return 1
  trap '' PIPE   # a server that has gone is an answer that did not come
  coproc SERVER { cd "$dir" && exec timeout --kill-after=2s "$SECONDS_GIVEN" codex app-server 2> /dev/null; }
  pid="$SERVER_PID"; exec {to}>&"${SERVER[1]}" {from}<&"${SERVER[0]}"
  heard() { # <id>: reads until the answer that bears it, which is then in `line`
    while IFS= read -r -t "$SECONDS_GIVEN" -u "$from" line; do
      id="$(jq -r 'objects | .id // empty' <<< "$line" 2> /dev/null)" || id=""
      [ "$id" != "$1" ] || return 0
    done
    return 1
  }
  if printf '%s\n' '{"id":1,"method":"initialize","params":{"clientInfo":{"name":"agent-delivery","title":"agent-delivery","version":"0"}}}' >&"$to" 2> /dev/null \
    && heard 1 && printf '%s\n' '{"method":"initialized"}' '{"id":2,"method":"account/rateLimits/read"}' >&"$to" 2> /dev/null && heard 2; then
    printf '%s\n' "$line"; rc=0
  fi
  exec {to}>&- {from}<&-
  kill "$pid" 2> /dev/null; wait "$pid" 2> /dev/null
  rm -rf -- "$dir"
  return "$rc"
}

cmd_read() { # the reading, printed and kept for --max-age, known or not: a caller that asks often does not start the CLI each time
  local out; out="$(reading)"
  printf '%s\n' "$out"
  (umask 077; mkdir -p "$STATE" && printf '%s\n' "$out" > "$STATE/.codex-quota.new" && mv -f "$STATE/.codex-quota.new" "$STATE/codex-quota.last.json") 2> /dev/null || true
}

reading() {
  local v answer out
  command -v codex > /dev/null 2>&1 || { unknown "the Codex CLI is not found"; return 0; }
  v="$(codex --version 2> /dev/null | sed -n 's/^codex-cli[[:space:]]*//p' | head -n 1)"
  [[ "$v" =~ ^[0-9]+\.[0-9]+\.[0-9]+ ]] && [ "$(printf '%s\n' "$MIN" "${BASH_REMATCH[0]}" | sort -V | head -n 1)" = "$MIN" ] \
    || { unknown "Codex CLI ${v:-of an unknown version} is not known to give it: $MIN or later does"; return 0; }
  answer="$(ask)" || { unknown "the Codex CLI gave no answer within $SECONDS_GIVEN s"; return 0; }
  out="$(jq -c --argjson at "$(date +%s)" '
    def window($m): [.result.rateLimits | .primary, .secondary | objects | select(.windowDurationMins == $m)][0]
      | if . == null then null else {left: ([0, ([100, 100 - (.usedPercent | if type == "number" then . else error("no percentage") end)] | min)] | max | floor),
                                     back: (.resetsAt | if type == "number" then . else null end)} end;
    if .error then {at: $at, five_hours: null, week: null,
        unknown: (if (.error.message | tostring | test("authentication required")) then "Codex is not logged in" else "the Codex CLI answered an error (code \(.error.code | tostring | .[:12]))" end)}
    elif (.result.rateLimits | type) != "object" then error("no rateLimits")
    else {at: $at, five_hours: window(300), week: window(10080)}
      | .unknown = (if .five_hours == null and .week == null then "the answer of the Codex CLI holds neither window" else null end) end' <<< "$answer" 2> /dev/null)" \
    && [ -n "$out" ] || { unknown "the answer of the Codex CLI cannot be read"; return 0; }
  printf '%s\n' "$out"
}

# ---- the work under way ------------------------------------------------------------------------------------------------
# calls_but <pid> [tell]: how many calls to the reviewer are under way on this computer, that one left out; the files of dead processes go.
# With tell, each of them is told that another call began beside it: one that begins and ends within another is seen that way
calls_but() {
  local f n=0 p
  for f in "$CALLS"/*.json; do
    [ -e "$f" ] || continue
    p="${f##*/}"; p="${p%.json}"
    if ! alive "$p" "$(jq -r '.started // empty' "$f" 2> /dev/null)"; then rm -f -- "$f" "$CALLS/$p.beside"; continue; fi
    [ "$p" != "$1" ] || continue
    n=$((n + 1)); [ -z "${2:-}" ] || : > "$CALLS/$p.beside"
  done
  echo "$n"
}

launches_of() { # <owner>/<name>: the issues that a launch of claude-agent holds for it, "#12 #15"
  local f out=""
  [[ "$1" =~ ^[A-Za-z0-9._-]+/[A-Za-z0-9._-]+$ ]] || die 2 "not a repository: $1"
  for f in "$STATE/locks/${1/\//--}"/*.json; do
    [ -e "$f" ] || continue
    alive "$(jq -r '.pid // 0' "$f" 2> /dev/null)" "$(jq -r '.started // empty' "$f" 2> /dev/null)" || continue
    f="${f##*/}"; out="$out${out:+ }#${f%.json}"
  done
  echo "$out"
}

# ---- what it lets start ------------------------------------------------------------------------------------------------
cmd_check() {
  local low=0 beside="" repo="" age="" q n more verdict rc=0
  while [ $# -gt 0 ]; do case "$1" in
    --low-quota) low=1; shift ;;
    --beside) [ $# -ge 2 ] || die 2 "--beside needs the work it names"; beside="$beside${beside:+ }$2"; shift 2 ;;
    --repository) [ $# -ge 2 ] || die 2 "--repository needs <owner>/<name>"; repo="$2"; shift 2 ;;
    --max-age) [[ "${2:-}" =~ ^[0-9]+$ ]] || die 2 "--max-age needs a number of seconds"; age="$2"; shift 2 ;;
    *) die 2 "usage: codex-quota.sh check [--low-quota] [--beside <work>]... [--repository <owner>/<name>] [--max-age <seconds>]" ;;
  esac; done
  jq -e '[.refuse, .warn, .beside] | all(type == "object" and (.five_hours | type) == "number" and (.week | type) == "number")' "$THRESHOLDS" > /dev/null 2>&1 \
    || die 2 "cannot read the thresholds in $THRESHOLDS"
  if [ -n "$repo" ]; then more="$(launches_of "$repo")"; beside="$beside${beside:+${more:+ }}$more"; fi
  n="$(calls_but 0)"
  case "$n" in 0) ;; 1) beside="$beside${beside:+, and }a call to the second reviewer on this computer" ;; *) beside="$beside${beside:+, and }$n calls to the second reviewer on this computer" ;; esac
  q=""
  [ -z "$age" ] || q="$(jq -c --argjson now "$(date +%s)" --argjson a "$age" 'select((.at | type) == "number" and $now - .at <= $a and $now >= .at)' "$STATE/codex-quota.last.json" 2> /dev/null)" || q=""
  [ -n "$q" ] || q="$(cmd_read)"

  back() { date -d "@$1" '+%a %-d %b %H:%M %Z' 2> /dev/null || echo "at a time that cannot be shown"; }
  shown() { # <window> <its name>
    local left at; left="$(jq -r ".$1.left // empty" <<< "$q")"; at="$(jq -r ".$1.back // empty" <<< "$q")"
    if [ -z "$left" ]; then echo "$2: not known"; else echo "$left % left for $2${at:+, back $(back "$at")}"; fi
  }
  if [ "$(jq -r '.unknown // empty' <<< "$q")" != "" ]; then
    echo "Second reviewer (Codex): quota not known: $(jq -r .unknown <<< "$q"). Nothing is refused on it"
    return 0
  fi
  echo "Second reviewer (Codex): $(shown five_hours "five hours"); $(shown week "the week")"
  verdict="$(jq -r --slurpfile t "$THRESHOLDS" --arg beside "$beside" '
    . as $q | def below($k): [ (["five_hours", "five hours"], ["week", "the week"]) | . as [$w, $name] | select($q[$w] != null and $q[$w].left < $t[0][$k][$w])
      | "\($q[$w].left) % left for \($name), below \($t[0][$k][$w]) %" ] | join(" and ");
    if below("refuse") != "" then "refuse\t" + below("refuse")
      elif below("warn") != "" then "warn\t" + below("warn")
      elif $beside != "" and below("beside") != "" then "beside\t" + below("beside")
      else "ok\t" end' <<< "$q")" || die 2 "cannot compare the quota with $THRESHOLDS"
  more="$(cut -f 2 <<< "$verdict")"
  case "$(cut -f 1 <<< "$verdict")" in
    refuse)
      if [ "$low" -eq 1 ]; then echo "WARNING: $more. Started all the same, as --low-quota asks: a call that finds the quota exhausted stops its work"
      else echo "REFUSED: $more: work that calls the second reviewer may stop halfway.${beside:+ Under way: $beside.} To start all the same, a person asks for it with --low-quota"; rc=16; fi ;;
    warn) echo "WARNING: $more: this work may be the last that the quota carries.${beside:+ Under way: $beside}" ;;
    beside) echo "WARNING: $more, and other work that calls the second reviewer is under way: $beside. Both may stop halfway" ;;
    ok) [ -z "$beside" ] || echo "Also under way: $beside" ;;
  esac
  [ "$(jq -r .provisional "$THRESHOLDS")" != true ] || [ "$verdict" = $'ok\t' ] || echo "The thresholds are provisional: ${THRESHOLDS##*/}"
  return "$rc"
}

# ---- around a call -----------------------------------------------------------------------------------------------------
pid_arg() { [[ "${1:-}" =~ ^[1-9][0-9]*$ ]] || die 2 "usage: codex-quota.sh begin|end <pid>"; }
windows() { jq -c '{five_hours, week}'; }

cmd_begin() {
  local others q
  pid_arg "${1:-}"
  (umask 077; mkdir -p "$CALLS") || die 2 "cannot write $CALLS"
  # Marked before the reading, so that two calls that begin together see each other
  jq -n --arg s "$(started_of "$1")" '{started: $s}' > "$CALLS/$1.json" || die 2 "cannot write $CALLS"
  others="$(calls_but "$1" tell)"; q="$(cmd_read)"
  jq -n --arg s "$(started_of "$1")" --argjson q "$q" --argjson o "$others" '{started: $s, at: $q.at, before: ($q | {five_hours, week}), beside: ($o > 0)}' > "$CALLS/.$1.new" \
    && mv -f "$CALLS/.$1.new" "$CALLS/$1.json" || die 2 "cannot write $CALLS"
}

cmd_end() {
  local f q others kept='{"before": null, "beside": null}'
  pid_arg "${1:-}"; f="$CALLS/$1.json"
  [ ! -s "$f" ] || kept="$(jq -c '{before, beside}' "$f" 2> /dev/null)" || kept='{"before": null, "beside": null}'
  others="$(calls_but "$1")"; [ ! -e "$CALLS/$1.beside" ] || others=$((others + 1))
  q="$(cmd_read)"; rm -f -- "$f" "$CALLS/$1.beside"
  jq -cn --argjson k "$kept" --argjson q "$q" --argjson o "$others" '
    ($q | {five_hours, week}) as $after | $k.before as $before
    | (if $k.beside == null then null else ($k.beside or $o > 0) end) as $beside
    # A window came back when its time is past, or when more is left of it than before
    | ([ "five_hours", "week" | . as $w | select($before != null and $before[$w] != null and $after[$w] != null)
         | (($before[$w].back != null and $q.at >= $before[$w].back) or $after[$w].left > $before[$w].left) ]) as $pairs
    | {before: $before, after: $after, beside: $beside, window_back: (if ($pairs | length) == 0 then null else ($pairs | any) end)}
    | .usable = (.beside == false and .window_back == false)'
}

case "${1:-}" in
  read)  [ $# -eq 1 ] || die 2 "usage: codex-quota.sh read"; cmd_read ;;
  check) shift; cmd_check "$@" ;;
  begin) [ $# -eq 2 ] || die 2 "usage: codex-quota.sh begin <pid>"; cmd_begin "$2" ;;
  end)   [ $# -eq 2 ] || die 2 "usage: codex-quota.sh end <pid>"; cmd_end "$2" ;;
  *) die 2 "usage: codex-quota.sh read | check [--low-quota] [--beside <work>]... [--repository <owner>/<name>] [--max-age <seconds>] | begin <pid> | end <pid>" ;;
esac
