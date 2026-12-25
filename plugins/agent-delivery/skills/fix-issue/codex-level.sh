#!/usr/bin/env bash
# The level of a call to Codex (issue #41): which model answers it, and with which reasoning effort. Sourced by review.sh, never
# run. The three levels, each a model and an effort, are in codex-levels.json and nowhere else; what decides between them is
# here, and nobody gives one on a command line. The first line that applies wins:
#
#   ask, for a design or a Business Process    critical
#   plan, first cycle        careful   when <dir>/plan-files.txt names a path of a critical or a sensitive area, or a protected one
#   breakdown, first cycle   careful
#   diff, first cycle        critical  when the diff touches a critical area
#                            careful   when it touches a sensitive area or a protected path
#   any second cycle         critical  when a blocking finding of the first cycle, of either reviewer, is a P0
#                            critical  when it reviews a diff that touches a critical area, which no critical call has read
#                            careful   when a P1 of the first cycle, of either reviewer, is located in a critical area
#                            careful   when Codex's output of the first cycle is invalid
#   the targeted check of the plan, and what is left of the plan, the diff and the second cycles: routine
#
# A repeat has the level of the call it repeats. A list, a diff, an output or a profile that cannot be read, and a call whose
# name has no line above: critical. The areas are the profile's critical_areas and sensitive_areas (profile.sh); without
# critical_areas, the sensitive ones are critical. The diff is the one that security-pass.sh reads: main against the work tree,
# without renames, new files included, so that a file moved out of an area still counts.
#
# It reads HERE, REPO and BOUNDS, and uses die, check_output, quote_line and from_root, all of review.sh.

LEVELS="$HERE/codex-levels.json"
LEVEL=""; LEVEL_MODEL=""; LEVEL_EFFORT=""; LEVEL_RULE=""; LEVEL_BY=""

# The form of codex-levels.schema.json, read without the validator, so that a registry that does not answer stops no call here.
# codex-level.test.sh holds both to the same answers.
read_levels() {
  jq -e 'type == "object" and keys == ["levels", "schema"] and .schema == "codex-levels/1"
    and (.levels | type == "object" and keys == ["careful", "critical", "routine"])
    and all(.levels[]; type == "object" and keys == ["effort", "model"]
      and (.model | type == "string" and test("\\A[a-z0-9][a-z0-9.-]*\\z"))
      and (.effort | IN("low", "medium", "high", "xhigh", "max", "ultra")))' "$LEVELS" > /dev/null 2>&1 \
    || die 2 "the levels of the calls to Codex are missing, unreadable or invalid: $LEVELS (codex-levels.schema.json). Nothing was sent"
}

set_level() { # <level> <rule> [<what decided it>]
  LEVEL="$1"; LEVEL_RULE="$2"; LEVEL_BY="${3:-none}"
  LEVEL_MODEL="$(jq -er --arg l "$1" '.levels[$l].model' "$LEVELS")" && LEVEL_EFFORT="$(jq -er --arg l "$1" '.levels[$l].effort' "$LEVELS")" \
    || die 2 "cannot read the level $1 from $LEVELS"
}

# The globs of the critical and of the sensitive areas, as regular expressions. 1 when the profile cannot be read
read_areas() {
  local key globs; local -a list
  CRITICAL=(); SENSITIVE=()
  (cd "$REPO" && AGENT_PROFILE="$BOUNDS" bash "$HERE/profile.sh" check) > /dev/null 2>&1 || return 1
  for key in critical sensitive; do
    globs="$(jq -r --arg k "$key" '(if $k == "critical" and has("critical_areas") then .critical_areas else .sensitive_areas end) // [] | .[].paths[]' "$BOUNDS")" || return 1
    [ -n "$globs" ] || continue
    mapfile -t list <<< "$globs"
    globs="$(bash "$HERE/profile.sh" regex "${list[@]}")" || return 1
    if [ "$key" = critical ]; then mapfile -t CRITICAL <<< "$globs"; else mapfile -t SENSITIVE <<< "$globs"; fi
  done
}
first_in() { # <critical|sensitive> <path>...: the first of these paths that such an area covers, or 1
  local path re; local -a res=()
  if [ "$1" = critical ]; then res=(${CRITICAL[@]+"${CRITICAL[@]}"}); else res=(${SENSITIVE[@]+"${SENSITIVE[@]}"}); fi
  shift
  for path in "$@"; do for re in ${res[@]+"${res[@]}"}; do
    if [[ "$path" =~ $re ]]; then printf '%s\n' "$path"; return 0; fi
  done; done
  return 1
}
first_protected() { # <path>...: the first that is protected, or nothing. 1 when the profile cannot tell
  local all
  all="$(printf '%s\n' "$@" | (cd "$REPO" && AGENT_PROFILE="$BOUNDS" bash "$HERE/protected-paths.sh" -) 2> /dev/null)" || return 1
  printf '%s' "${all%%$'\n'*}"
}

# FILES, from the plan's list or from the diff. 1 when it cannot be read, or names no file: a review of nothing is not one
plan_paths() { # <list>
  local all
  all="$(cd "$REPO" && AGENT_PROFILE="$BOUNDS" bash "$HERE/protected-paths.sh" listed "$1" 2> /dev/null)" && [ -n "$all" ] || return 1
  mapfile -t FILES <<< "$all"
}
diff_paths() {
  local tmp rc=0 path
  FILES=(); tmp="$(mktemp)" || return 1
  { git -C "$REPO" diff -z --name-only --no-renames main -- && git -C "$REPO" ls-files -z --others --exclude-standard; } > "$tmp" 2> /dev/null || rc=1
  while IFS= read -r -d '' path; do
    case "$path" in *$'\n'*) rc=1 ;; esac
    FILES+=("$path")
  done < "$tmp"
  rm -f -- "$tmp"
  [ "$rc" -eq 0 ] && [ "${#FILES[@]}" -gt 0 ]
}

# Where the P1s of an output are, one path a line. A place in the input is a line of the diff that the input holds: the files of
# that part of it. The line where the quote is found goes first, since a reviewer cannot always count its input's lines.
p1_paths() { # <output.json> <input>
  local row where line at
  while IFS= read -r row; do
    where="$(jq -r .location <<< "$row")"
    if [[ "$where" =~ ^input:([0-9]+) ]]; then
      line="${BASH_REMATCH[1]}"; [ -f "$2" ] || continue
      at="$(quote_line "$(jq -r '.evidence.quote // ""' <<< "$row" | squeeze)" "$2")" && line="$at"
      awk -v n="$line" 'NR > n { exit } /^diff --git a\// { l = $0 } END { if (l != "") print l }' "$2" | sed -E 's#^diff --git a/(.*) b/(.*)$#\1\n\2#'
    else from_root "$(sed -E 's/:[0-9]+(-[0-9]+)?$//' <<< "$where")"; fi
  done < <(jq -c '.blocking_findings[] | select(.priority == "P1" and .location != null)' "$1")
}

second_cycle() { # <the prefix of the first cycle's files, without the reviewer> <step>
  local who out rc p0 by codex_invalid=""; local -a valid=() paths=()
  for who in codex claude; do
    out="$1-$who.json"; rc=0
    [ -s "$out" ] || { set_level critical "second cycle, an output of the first cannot be read"; return; }
    (CALL_INPUT=""; [ -f "$1-$who.ids" ] && ids="$1-$who.ids" || ids=""; [ -f "$1-$who.in.markers" ] && marks="$1-$who.in.markers" || marks=""
      check_output "$out" "$ids" "$marks") > /dev/null 2>&1 || rc=$?
    case "$rc" in
      0) valid+=("$who") ;;
      5) [ "$who" = claude ] || codex_invalid=1 ;;
      *) set_level critical "second cycle, an output of the first cannot be read"; return ;;
    esac
  done
  for who in ${valid[@]+"${valid[@]}"}; do
    p0="$(jq -r '[.blocking_findings[] | select(.priority == "P0")] | if . == [] then empty else .[0].location // "no place given" end' "$1-$who.json")"
    [ -z "$p0" ] || { set_level critical "second cycle, a P0 in the first" "$p0"; return; }
  done
  if [[ "$2" == diff* ]]; then
    diff_paths || { set_level critical "second cycle, the diff cannot be read"; return; }
    if by="$(first_in critical "${FILES[@]}")" && ! jq -e '.exit == 0 and .level == "critical"' "$1-codex.call.json" > /dev/null 2>&1; then
      set_level critical "second cycle, the diff touches a critical area that no critical call has read" "$by"; return
    fi
  fi
  for who in ${valid[@]+"${valid[@]}"}; do
    mapfile -t paths < <(p1_paths "$1-$who.json" "$1-$who.in")
    if by="$(first_in critical ${paths[@]+"${paths[@]}"})"; then set_level careful "second cycle, a P1 of the first in a critical area" "$by"; return; fi
  done
  if [ -n "$codex_invalid" ]; then set_level careful "second cycle, the first output of Codex was invalid"; return; fi
  set_level routine "second cycle, nothing that raises it"
}

find_level() { # <codex|ask> <prefix of the call's files> -> LEVEL, LEVEL_MODEL, LEVEL_EFFORT, LEVEL_RULE, LEVEL_BY
  local name step="" cycle="" what by
  name="$(basename "$2")"
  if [ "$1" = ask ]; then set_level critical "a design"; return; fi
  by="$(jq -r '.level // empty' "$2.refused.call.json" 2> /dev/null)" || by=""
  case "$by" in critical|careful|routine) set_level "$by" "a repeat, as the call it repeats"; return ;; esac
  if [ "$name" = plan-targeted-codex ]; then set_level routine "the targeted check of the plan"; return; fi
  if [[ "$name" =~ ^(.+)-c([12])-codex$ ]]; then step="${BASH_REMATCH[1]}"; cycle="${BASH_REMATCH[2]}"; fi
  if [ "$cycle" != 2 ]; then
    case "$step" in
      breakdown) set_level careful "issue breakdown, first cycle"; return ;;
      plan|plan[0-9]) what=plan ;;
      diff|diff[0-9]) what=diff ;;
      *) set_level critical "a kind of call without a rule"; return ;;
    esac
  fi
  read_areas || { set_level critical "the profile cannot be read"; return; }
  if [ "$cycle" = 2 ]; then second_cycle "$(dirname "$2")/$step-c1" "$step"; return; fi
  if [ "$what" = plan ]; then plan_paths "$(dirname "$2")/plan-files.txt" || { set_level critical "plan, first cycle, its list of files cannot be read"; return; }
  else diff_paths || { set_level critical "diff, first cycle, the diff cannot be read"; return; }; fi
  if by="$(first_in critical "${FILES[@]}")"; then
    if [ "$what" = plan ]; then set_level careful "plan, first cycle, a critical area" "$by"; else set_level critical "diff, first cycle, a critical area" "$by"; fi
    return
  fi
  if by="$(first_in sensitive "${FILES[@]}")"; then set_level careful "$what, first cycle, a sensitive area" "$by"; return; fi
  by="$(first_protected "${FILES[@]}")" || { set_level critical "$what, first cycle, the protected paths cannot be read"; return; }
  if [ -n "$by" ]; then set_level careful "$what, first cycle, a protected path" "$by"; return; fi
  set_level routine "$what, first cycle, nothing that raises it"
}

# What Codex printed about itself: its header, before the line "user", since what the reviewer reads follows on the same stream.
printed() { # <stderr> <key>
  [ ! -f "$1" ] || awk -v k="$2:" '$0 == "user" { exit } index($0, k) == 1 { sub(/^[^:]*:[[:space:]]*/, ""); print; exit }' "$1"
}
# The header gives the model of the session, which is the one asked. When the provider answers with another one, Codex says it on
# a line of its own, "model rerouted: <from> -> <to>" (codex-rs/exec/src/event_processor_with_human_output.rs, rust-v0.180.0).
printed_model() { # <stderr>
  local to
  to="$(sed -nE 's/^model rerouted: [A-Za-z0-9._-]+ -> ([A-Za-z0-9._-]+)$/\1/p' "$1" 2> /dev/null | tail -1)"
  if [ -n "$to" ]; then printf '%s\n' "$to"; else printed "$1" model; fi
}
