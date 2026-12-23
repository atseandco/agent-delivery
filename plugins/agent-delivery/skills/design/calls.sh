#!/usr/bin/env bash
# The calls to the two designers, for the scripts that make them: design.sh, and design-bp's bp.sh
# (issue #12). Sourced, never run. It keeps the state of the calls, tells whether one may be asked
# again, takes an output in and records what each call cost.
#
# The caller sets CALL_PREFIX (names the calls' files and begins each message), REVIEW (review.sh),
# REPO, EFFORT, D (its directory, which holds state.json and guard.start), and defines die and
# keep <name> <output> (0 kept in $D/$FILE, 5 refused).
#
# Optional: STATE, the name of the state's file, state.json by default, for a caller that keeps two
# series of calls in one directory; CALLS_MUST_END=1, for a caller whose series always reaches an end: a
# call that could not be sent is then a failed one, instead of one that was never made (issue #21).
#
# <D>/state.json holds .calls, one entry per call: {n, name, by, attempt, status: started | accepted |
# refused | failed, file, sha256, model, effort, tokens, seconds, exit}.

STATE="${STATE:-state.json}"; CALLS_MUST_END="${CALLS_MUST_END:-}"

sha() { sha256sum -- "$1" | cut -d' ' -f1; }
part() { printf '\n===== %s =====\n' "$1"; cat -- "$2"; printf '\n===== END OF %s =====\n' "$1"; }

update() { # jq arguments: rewrites the state, one writer at a time
  ( flock 9; jq "$@" "$D/$STATE" > "$D/$STATE.tmp" && mv "$D/$STATE.tmp" "$D/$STATE" ) 9> "$D/state.lock"
}
count() { jq '[.calls[] | select(.status != "refused")] | length' "$D/$STATE"; } # what the limit counts
made() { jq --arg by "$1" '[.calls[] | select(.by == $by and .status != "refused")] | length' "$D/$STATE"; } # <claude|codex>
last() { # <name> <field>: of the last call of that name, empty when none
  jq -r --arg n "$1" --arg f "$2" '[.calls[] | select(.name == $n)] | last // {} | .[$f] // empty' "$D/$STATE"
}
accepted() { [ "$(last "$1" status)" = accepted ]; }
refusals() { jq --arg n "$1" '[.calls[] | select(.name == $n and .status == "refused")] | length' "$D/$STATE"; }
ended() { [ "$(last "$1" status)" = failed ] || [ "$(refusals "$1")" -ge 2 ]; } # never to be accepted

# The skill changes nothing in the repository meanwhile, and both designers read one state of it.
unchanged() {
  local now="$D/guard.$$" rc=0
  bash "$REVIEW" guard "$now" > /dev/null || die 2 "cannot fingerprint the work tree"
  bash "$REVIEW" compare "$D/guard.start" "$now" || rc=$?
  [ "$rc" -eq 0 ] || exit "$rc"
  rm -f -- "$now"
}

begin() { # <name> <claude|codex> -> CALL, its file prefix
  local attempt step
  attempt=$(( $(jq --arg n "$1" '[.calls[] | select(.name == $n)] | length' "$D/$STATE") + 1 ))
  step="${1%-claude}"; step="${step%-codex}"
  CALL="$CALL_PREFIX-$step-c$attempt-$2"
  update --arg n "$1" --arg by "$2" --argjson a "$attempt" --argjson at "$(date +%s)" \
    '.calls += [{n: ((.calls | length) + 1), name: $n, by: $by, attempt: $a, status: "started", started: $at}]'
}
end() { # <name> <status> [<json to add>]
  update --arg n "$1" --arg s "$2" --argjson more "${3:-"{}"}" \
    '(.calls | map(.name) | rindex($n)) as $i | .calls[$i] += ({status: $s} + $more)'
}
unsent() { update --arg n "$1" '(.calls | map(.name) | rindex($n)) as $i | del(.calls[$i])'; }

mark_input() { # <file>: marks a call's input, its markers in <D>/<CALL>.markers
  bash "$REVIEW" mark "$1" > /dev/null || die 2 "cannot mark the input $1"
  mv -- "$1.markers" "$D/$CALL.markers"
}
refusal() { # <name>: why an earlier output of this call was refused, for its next input
  [ -s "$D/$1.refused" ] || return 0
  printf '\nAn earlier answer to this input was refused by the script that checks it, for this reason. Do not repeat it.\n'
  cat "$D/$1.refused"
}

# An output against its schema and its input's read markers, then in <D>/<CALL>.kept.json with the
# read markers taken out, since they belong to the call, and absolute paths of the repository or of
# Codex's copy made relative, since no input may hold one. 0, 5 refused, 7 the validator failed.
validated() { # <name> <output> <schema>
  local name="$1" out="$2" rc=0 log copy
  log="$(bash "$REVIEW" validate "$out" "$3" --markers "$D/$CALL.markers" 2>&1)" || rc=$?
  if [ "$rc" -ne 0 ]; then
    printf '%s\n' "$log" > "$D/$name.refused"
    printf '%s\n' "$log" | sed "s/^check:/$CALL_PREFIX: $name,/; s/, counts as one blocking finding//"
    [ "$rc" -eq 5 ] || return "$rc"
    echo "$CALL_PREFIX: $name REFUSED"; return 5
  fi
  copy="$(realpath -m -- "${TMPDIR:-/tmp}")/fix-issue-review."
  jq --arg root "$REPO" --arg copy "$copy" '
    def esc: gsub("(?<c>[^A-Za-z0-9/_-])"; "\\\(.c)");
    del(.read_markers) | walk(if type == "string"
      then gsub("(" + ($root | esc) + "|" + ($copy | esc) + "[A-Za-z0-9]{8})(?<n>/|(?![A-Za-z0-9._-]))"; if .n == "/" then "" else "." end)
      else . end)' "$out" > "$D/$CALL.kept.json"
}
# Refuses an output for its problems, one per line, or for what review.sh scan finds in it: what
# goes on to the next call passes its scan.
sendable() { # <name> <kept output> <problems>
  local name="$1" out="$2" problems="$3" rc=0 log
  if [ -z "$problems" ]; then
    log="$(bash "$REVIEW" scan "$out" 2>&1)" || rc=$?
    [ "$rc" -eq 0 ] || problems="$(printf '%s\n' "$log" | grep -vE 'not sent' | sed "s#$D/##")"
  fi
  [ -n "$problems" ] || return 0
  printf '%s\n' "$problems" > "$D/$name.refused"
  printf '%s\n' "$problems" | sed "s/^/$CALL_PREFIX: /"
  echo "$CALL_PREFIX: $name REFUSED"; return 5
}

reported() { # what Claude Code reported for a subagent: [--model <id>] [--tokens <n>] [--seconds <n>]
  MODEL=""; TOKENS=null; SECS=""
  while [ $# -gt 0 ]; do
    [ $# -ge 2 ] || die 2 "$1 needs a value"
    case "$1" in
      --model) MODEL="$2" ;;
      --tokens|--seconds)
        case "$2" in ''|*[!0-9]*) die 2 "$1 must be a whole number: $2" ;; esac
        if [ "$1" = --tokens ]; then TOKENS="$2"; else SECS="$2"; fi ;;
      *) die 2 "unknown option: $1" ;;
    esac
    shift 2
  done
}
measured() { # <name> <output>: the same as JSON. Without a reported duration: from the call's start to its output's last change
  local s="$SECS"
  if [ -z "$s" ]; then
    s=null; [ ! -f "$2" ] || s=$(( $(stat -c %Y -- "$2") - $(last "$1" started) ))
  fi
  jq -n --arg m "$MODEL" --argjson t "$TOKENS" --argjson s "$s" --arg e "$EFFORT" \
    '{model: (if $m == "" then null else $m end), effort: $e, tokens: $t, seconds: $s}'
}

settle() { # <name> <output> <json to add> <waits|failed>: takes an output in; the last says what a failed validator leaves
  local name="$1" more="$3" rc=0
  FILE=""; keep "$name" "$2" || rc=$?
  case "$rc" in
    0) end "$name" accepted "$(jq --arg f "$FILE" --arg h "$(sha "$D/$FILE")" '. + {file: $f, sha256: $h}' <<< "$more")" ;;
    5) end "$name" refused "$more"; exit 5 ;;
    *) [ "$4" = waits ] || end "$name" failed "$more"; exit "$rc" ;;
  esac
}
ask_codex() { # <name> <schema>: sends <D>/<CALL>.in through review.sh ask, then takes the output in
  local name="$1" rc=0 more='{}'
  bash "$REVIEW" ask "$D/$CALL.in" "$D/$CALL.json" "$D/$CALL" "$2" "$EFFORT" || rc=$?
  [ ! -f "$D/$CALL.call.json" ] || more="$(jq '{model, effort, tokens, seconds, exit}' "$D/$CALL.call.json")"
  case "$rc" in
    0) ;;
    2|3|9) # nothing reached Codex: not a call
      if [ -n "$CALLS_MUST_END" ]; then end "$name" failed "$more"; else unsent "$name"; fi; exit "$rc" ;;
    *) end "$name" failed "$more"; exit "$rc" ;;
  esac
  settle "$name" "$D/$CALL.json" "$more" failed
}
