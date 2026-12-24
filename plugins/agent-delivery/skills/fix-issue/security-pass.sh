#!/usr/bin/env bash
#
# The security pass of step 7 (issue #13): when the diff touches an area that the repository profile
# calls sensitive (sensitive_areas), one subagent reads it before the agreement review. This script
# decides whether there is a pass, builds its input, and takes its answer in. It calls no model.
#
#   security-pass.sh prepare <dir>    writes <dir>/security-p<n>.in, read markers in it, when a pass is due
#   security-pass.sh accept <dir> [--model <id>] [--tokens <n>] [--seconds <n>]
#                                     checks <dir>/security-p<n>.json (security-output.schema.json), says
#                                     what comes next on its "next:" line, and withholds each weakness
#                                     that main holds already (withheld.sh)
#
# One pass, and one more once a weakness that the change introduces is fixed; never a third. An answer
# that is refused is asked for once more, in the same pass. The diff is `git diff --no-renames main`, new
# files included: a file moved out of a sensitive area is still one that the area loses.
#
# Exit: 0 done; 1 no pass is due, nothing is spent; 2 usage, or a file or git that cannot be read; 3 an
# invalid profile, or a secret-shaped value in the diff; 5 the answer is refused, with the reason; 7 the
# validator could not run; 9 a path of this machine in the diff; 12 not allowed now, with the reason.

set -euo pipefail
export LC_ALL=C.UTF-8

die() { echo "security-pass: $2" >&2; exit "$1"; }
HERE="$(dirname "$(realpath "$0")")"
REVIEW="$HERE/review.sh"
SCHEMA="$HERE/security-output.schema.json"
usage="usage: security-pass.sh prepare <dir> | accept <dir> [--model <id>] [--tokens <n>] [--seconds <n>]"

setup() { # <dir>
  TOP="$(git rev-parse --show-toplevel 2> /dev/null)" || die 2 "not inside a git work tree"
  cd "$TOP"
  D="$(realpath -m -- "$1")"
  case "$D/" in "$(realpath -m -- "$TOP")"/*) die 2 "$D is inside the work tree" ;; esac
  [ -d "$D" ] || die 2 "no such directory: $D"
  git rev-parse -q --verify 'main^{commit}' > /dev/null || die 2 "no main to compare with"
  git ls-files -z --others --exclude-standard | xargs -0 -r git add --intent-to-add --
  CHANGED="$(git -c core.quotePath=false diff --name-only --no-renames main --)" || die 2 "cannot list the changed paths"
  N=1; [ ! -e "$D/security-p1.accepted" ] || N=2
  CALL="$D/security-p$N"
}
diff_() { git diff --no-renames --no-color --no-ext-diff main --; }
introduced() { jq '[.findings[] | select(.origin == "introduced")] | length' "$1"; }

touched() { # "<path>: <stake>" for each changed path of a sensitive area
  local row re path stake
  while IFS= read -r row; do
    stake="$(jq -r .stake <<< "$row")"
    while IFS= read -r re; do
      re="$(bash "$HERE/profile.sh" regex "$re")"
      while IFS= read -r path; do [ -z "$path" ] || ! [[ "$path" =~ $re ]] || printf '%s: %s\n' "$path" "$stake"; done <<< "$CHANGED"
    done < <(jq -r '.paths[]' <<< "$row")
  done < <(jq -c '.[]' <<< "$AREAS") | sort -u
}

# A function, not a text inside $( ): bash loses a here-string that follows a here-document there
input_text() { # <the places touched>
  cat <<'TXT'
Read the diff below for weaknesses that an attacker can use. It is a change to the repository that is your
working directory, whose files already hold it.

TXT
  printf 'The change touches these places, where the repository says that something is at stake:\n\n'; sed 's/^/- /' <<< "$1"
  if [ "$N" = 2 ]; then
    printf '\nThe author changed the diff for these findings of an earlier reading. Say again one that still stands:\n\n'
    jq -r '.findings[] | select(.origin == "introduced") | "- \(.title) (\(.location)). Entry: \(.entry). Path to the harm: \(.path_to_harm)"' "$D/security-p1.json"
  fi
  if [ -s "$CALL.error" ]; then
    printf '\nAn earlier answer to this input was refused by the script that checks it, for this reason. Do not repeat it.\n'; cat -- "$CALL.error"
  fi
  printf '\n===== DIFF\n'; diff_
}

cmd_prepare() {
  local hit rc=0 text
  setup "$1"
  bash "$HERE/profile.sh" check > /dev/null || exit $?
  AREAS="$(bash "$HERE/profile.sh" get sensitive_areas 2> /dev/null)" \
    || { echo "security-pass: the profile has no sensitive_areas: no pass, nothing is spent"; exit 1; }
  if [ "$N" = 2 ]; then
    [ ! -e "$CALL.accepted" ] || die 12 "both passes are done: there is no third"
    [ "$(introduced "$D/security-p1.json")" -gt 0 ] || die 12 "the pass is done, and found nothing to fix: there is no second"
    [ "$(diff_ | sha256sum)" != "$(cat "$D/security-p1.accepted")" ] || die 12 "nothing changed since the first pass: fix what it found first"
  fi
  hit="$(touched)"
  [ -n "$hit" ] || { echo "security-pass: the diff touches no sensitive area: no pass, nothing is spent"; exit 1; }
  [ ! -e "$CALL.refused.json" ] || [ ! -e "$CALL.json" ] || die 12 "refused twice: it is not asked for a third time"
  if [ -e "$CALL.error" ] && [ -e "$CALL.json" ]; then mv -- "$CALL.json" "$CALL.refused.json"; fi
  text="$(input_text "$hit")"
  rm -f -- "$CALL.in" "$CALL.in.markers"
  printf '%s\n===== END OF DIFF\n' "${text//"$TOP"/.}" > "$CALL.in"
  bash "$REVIEW" scan "$CALL.in" || { rc=$?; rm -f -- "$CALL.in"; exit "$rc"; }
  bash "$REVIEW" mark "$CALL.in" > /dev/null
  echo "security-pass: pass $N of at most 2, for:"; sed 's/^/  /' <<< "$hit"
  echo "input: $CALL.in"; echo "output: $CALL.json"
}

refuse() { # <reason>: the answer is asked for once more, or not at all
  printf '%s\n' "$1" | sed "s#$D/##g; s#$HERE/##g" > "$CALL.error"
  cat -- "$CALL.error" >&2
  if [ -e "$CALL.refused.json" ]; then echo "security-pass: refused twice: the pass did not come back" >&2
  else echo "security-pass: refused, asked for once more: prepare, then the same call" >&2; fi
  exit 5
}

cmd_accept() {
  local model="not given" tokens="not given" seconds="not given" log rc=0 said n loc file quote more="" list=""
  setup "$1"; shift
  while [ $# -gt 0 ]; do
    [ $# -ge 2 ] || die 2 "$usage"
    case "$1" in --model) model="$2" ;; --tokens) tokens="$2" ;; --seconds) seconds="$2" ;; *) die 2 "$usage" ;; esac; shift 2
  done
  [ ! -e "$CALL.accepted" ] || die 12 "both passes are done"
  [ "$N" = 1 ] || [ -e "$CALL.in" ] || die 12 "the first pass is accepted already"
  [ -s "$CALL.json" ] || die 2 "no answer at $CALL.json"
  [ -s "$CALL.in.markers" ] || die 2 "no input at $CALL.in: prepare comes first"
  log="$(bash "$REVIEW" validate "$CALL.json" "$SCHEMA" --markers "$CALL.in.markers" 2>&1)" || rc=$?
  case "$rc" in 0) ;; 5) refuse "$(grep -v '^Done in ' <<< "$log")" ;; *) printf '%s\n' "$log" >&2; exit "$rc" ;; esac
  said="$(jq -r --argjson changed "$(jq -Rn '[inputs]' <<< "$CHANGED")" '.findings | to_entries[] | "finding \(.key + 1)" as $at | .value
    | (("title", "entry", "path_to_harm", "quote", "fix") as $k | select(.[$k] | test("[^[:space:]]") | not) | "\($at): \($k) is empty"),
      (select(.origin == "introduced") | (.location | sub(":[0-9]+(-[0-9]+)?$"; "")) as $p | select($changed | index($p) == null) | "\($at): it is said to be introduced, and the change does not touch \($p)")' "$CALL.json")"
  while IFS=$'\t' read -r n loc; do
    [ -n "$n" ] || continue
    file="${loc%:*}"; loc="${loc##*:}"
    if [ ! -f "$file" ] || [ -L "$file" ] || [ "$(awk 'END { print NR }' "$file")" -lt "${loc##*-}" ]; then said="$said${said:+$'\n'}finding $n: no line $loc in $file"; fi
  done < <(jq -r '.findings | to_entries[] | "\(.key + 1)\t\(.value.location)"' "$CALL.json")
  [ -z "$said" ] || refuse "$said"

  echo "security-pass: pass $N accepted, $(jq '.findings | length' "$CALL.json") finding(s); $model, $tokens tokens, $seconds seconds"
  n=0
  while IFS= read -r quote; do
    n=$((n + 1)); file="$(jq -r --argjson n "$n" '.findings[$n - 1].location | sub(":[0-9]+(-[0-9]+)?$"; "")' "$CALL.json")"; more=""
    jq -en --rawfile f "$file" --argjson q "$quote" 'def one: gsub("\\s+"; " ") | sub("^ "; "") | sub(" $"; ""); $f | one | contains($q | one)' > /dev/null || more=" (its quote is not found there)"
    if jq -e --argjson n "$n" '.findings[$n - 1].origin == "introduced"' "$CALL.json" > /dev/null; then
      list="$list${list:+, }S$n"; echo "S$n introduced$more: $(jq -r --argjson n "$n" '.findings[$n - 1] | "\(.location), \(.title)"' "$CALL.json")"
    else
      log="$(bash "$HERE/withheld.sh" add "$CALL.json" findings "$n")" || die 2 "S$n could not be withheld: publish nothing, and say so to the maintainer"
      echo "S$n held by main already$more: ${log#withheld: }"
    fi
  done < <(jq -c '.findings[].quote' "$CALL.json")
  diff_ | sha256sum > "$CALL.accepted"
  if [ -z "$list" ]; then echo "next: go on to the agreement review"
  elif [ "$N" = 1 ]; then echo "next: fix $list, run step 6 again, then prepare once more"
  else echo "next: fix $list and run step 6 again; there is no third pass"; fi
}

case "${1:-}" in
  prepare) [ $# -eq 2 ] || die 2 "$usage"; cmd_prepare "$2" ;;
  accept) [ $# -ge 2 ] || die 2 "$usage"; shift; cmd_accept "$@" ;;
  *) die 2 "$usage" ;;
esac
