#!/usr/bin/env bash
# What the second reviewer reads in the second cycle of the diff review (issue #43; ADR-ORG-010 section 4, ADR-ORG-019). Sourced by
# review.sh, never run. `review.sh version` keeps the version that it read in the first cycle; `review.sh second` compares it with
# the work tree, answers one word, and builds the input from that answer. Nobody gives the word. The first line that applies wins:
#
#   whole        its first output was refused
#   whole        a P0 in the first cycle, of either reviewer; or the subagent's output is missing or could not be checked
#   whole        the first version is missing, incomplete or altered, or is not the tree that the second reviewer read
#   whole        main is another commit
#   whole        the two versions cannot be compared
#   same         nothing changed, and its first output approves with nothing left open: it is not called, and `decide` takes that output
#   whole        nothing changed, and that output leaves something open
#   whole        the correction touches a file of a critical area, a sensitive area or a protected path that the first diff did not touch
#   whole        the whole diff touches a critical area, and the first call was not a critical one: a correction would hide from this level
#                what it has never read (codex-level.sh)
#   whole        the correction changes a binary file, whose lines cannot be counted
#   whole        the correction has more changed lines than half of the first diff's
#   correction   what is left
#
# <dir>/diff-c1.version holds: `list`, the commit of main, the changed lines of `git diff main`, then one line for each of its
# files, "<mode> <sha256> <path>", without renames, new files included; `<n>`, the content of the n-th one, none when it is deleted;
# `tree`, the sha256 of every file that git does not ignore; `sum`, the sha256 of these two. Before it serves, all of it is checked,
# and `tree` is compared with what the write guard saw around the second reviewer's first call (diff-c1-codex.before).
#
# The changed lines are those that git counts, added and deleted: with its renames followed for the first diff, as the reviewers got
# it, and without for the correction, so that a renamed file weighs all its lines there.
#
# Nothing is written in the work tree nor in .git: new files are read through a copy of the index, with an object directory of its own.
#
# It reads REPO, and uses die, outside_repo, squeeze, check_output, refusal, FINDING_ID and the cmd_* functions of review.sh, and
# read_areas, first_in and first_protected of codex-level.sh.

SIDE=""; TREE=()          # a temporary directory; git, on the work tree with its new files
CHANGED=(); declare -A STATUS=()   # the files of `git diff main`, renames as delete and add, and the letter of each
DIFF_OPTIONS=(--no-color --no-ext-diff --no-textconv --src-prefix=a/ --dst-prefix=b/)

open_side() { SIDE="$(mktemp -d)" || die 2 "no temporary directory"; trap 'rm -rf -- "$SIDE"' EXIT; }

# In these functions a failure is always returned: they run where bash turns set -e off
read_tree() { # -> TREE
  local index objects
  index="$(git -C "$REPO" rev-parse --path-format=absolute --git-path index)" && objects="$(git -C "$REPO" rev-parse --path-format=absolute --git-path objects)" || return 1
  mkdir -p "$SIDE/objects" && cp -- "$index" "$SIDE/index" || return 1
  TREE=(env GIT_INDEX_FILE="$SIDE/index" GIT_OBJECT_DIRECTORY="$SIDE/objects" GIT_ALTERNATE_OBJECT_DIRECTORIES="$objects"
    git -C "$REPO" --literal-pathspecs -c core.quotePath=false)
  "${TREE[@]}" ls-files -z --others --exclude-standard > "$SIDE/new" || return 1
  [ ! -s "$SIDE/new" ] || xargs -0 "${TREE[@]}" add --intent-to-add -- < "$SIDE/new"
}
read_changed() { # -> CHANGED, STATUS. 1 on a name or a kind of file that a version cannot hold
  local meta path
  CHANGED=(); STATUS=()
  "${TREE[@]}" diff --raw -z --no-renames main -- > "$SIDE/raw" || return 1
  iconv -f UTF-8 -t UTF-8 < "$SIDE/raw" > /dev/null 2>&1 || return 1
  while IFS= read -r -d '' meta && IFS= read -r -d '' path; do
    case "$path" in *$'\n'*) return 1 ;; esac
    case "$meta" in *160000*) return 1 ;; *" "[AMDT]) ;; *) return 1 ;; esac   # a submodule, a merge that is not done
    CHANGED+=("$path"); STATUS["$path"]="${meta##* }"
  done < "$SIDE/raw"
}
main_commit() { git -C "$REPO" rev-parse -q --verify 'main^{commit}'; }

mode_of() { if [ -L "$1" ]; then echo 120000; elif [ ! -f "$1" ]; then return 1; elif [ -x "$1" ]; then echo 100755; else echo 100644; fi; }
sha_of() { if [ -L "$1" ]; then readlink -- "$1" | sha256sum; else sha256sum < "$1"; fi | cut -c1-64; }
changed_lines() { awk -F '\t' '$1 != "-" { n += $1 + $2 } END { print n + 0 }'; }   # of git diff --numstat; a binary file has none
hashes() { { grep -E '^\\?[0-9a-f]{64} ' -- "$1" || true; } | LC_ALL=C sort; }           # of a record of the write guard

keep_version() { # <directory>
  local into="$1" main lines path file n=0 mode
  main="$(main_commit)" && read_tree && read_changed || return 1
  "${TREE[@]}" diff --numstat -M "${DIFF_OPTIONS[@]}" main -- > "$SIDE/numstat" && lines="$(changed_lines < "$SIDE/numstat")" || return 1
  printf 'main %s\nlines %s\nfiles %s\n' "$main" "$lines" "${#CHANGED[@]}" > "$into/list" || return 1
  for path in ${CHANGED[@]+"${CHANGED[@]}"}; do
    n=$((n + 1)); file="$REPO/$path"
    if [ "${STATUS["$path"]}" = D ]; then printf 'deleted - %s\n' "$path" >> "$into/list"; continue; fi
    mode="$(mode_of "$file")" && cp -P -- "$file" "$into/$n" || return 1
    printf '%s %s %s\n' "$mode" "$(sha_of "$into/$n")" "$path" >> "$into/list" || return 1
  done
  cmd_guard "$SIDE/guard" > /dev/null && hashes "$SIDE/guard" > "$into/tree" && (cd "$into" && sha256sum list tree > sum)
}
cmd_version() { # <dir>/diff-c1
  local call="$1" into="$1.version" f
  outside_repo "$call"
  [[ "$(basename "$call")" =~ ^diff[0-9]?-c1$ ]] || die 2 "the first cycle of a diff review is named <dir>/diff-c1: $call"
  [ -d "$(dirname "$call")" ] || die 2 "no such directory: $(dirname "$call")"
  for f in json refused.json call.json; do
    [ ! -e "$call-codex.$f" ] || die 12 "the second reviewer has read its version already: $call-codex.$f"
  done
  open_side; rm -rf -- "$into"; mkdir -- "$into"
  keep_version "$into" || { rm -rf -- "$into"; die 2 "the version could not be kept: the second cycle will get the whole diff"; }
  echo "version: $(sed -n 's/^files //p' "$into/list") file(s), $(sed -n 's/^lines //p' "$into/list") changed lines, against main $(sed -n 's/^main //p' "$into/list" | cut -c1-12), in $into"
}

# The first version, once it is known to be whole -> FIRST (its paths), FIRST_MODE, FIRST_FILE, FIRST_MAIN, FIRST_LINES
FIRST=(); declare -A FIRST_MODE=() FIRST_FILE=(); FIRST_MAIN=""; FIRST_LINES=""
read_version() { # <dir>/diff-c1
  local from="$1.version" files line mode sha path n=0
  [ -f "$from/sum" ] && [ "$(awk '{ print $2 }' "$from/sum" | paste -sd, -)" = list,tree ] && (cd "$from" && sha256sum --status -c sum) 2> /dev/null || return 1
  [ -f "$1-codex.before" ] && hashes "$1-codex.before" | cmp -s - "$from/tree" || return 1
  { read -r _ FIRST_MAIN && read -r _ FIRST_LINES && read -r _ files
    while IFS= read -r line; do
      mode="${line%% *}"; line="${line#* }"; sha="${line%% *}"; path="${line#* }"   # a name may begin or end with a space
      n=$((n + 1)); FIRST+=("$path"); FIRST_MODE["$path"]="$mode"; FIRST_FILE["$path"]="$from/$n"
      [ "$mode" = deleted ] || { { [ -f "$from/$n" ] || [ -L "$from/$n" ]; } && [ "$(sha_of "$from/$n")" = "$sha" ]; } || return 1
    done; } < "$from/list"
  [ "$n" = "$files" ] && [[ "$FIRST_LINES" =~ ^[0-9]+$ ]]
}

put() { # <side> <path> <file> <mode>
  mkdir -p -- "$(dirname "$SIDE/$1/$2")" && cp -P -- "$3" "$SIDE/$1/$2" || return 1
  case "$4" in 100755) chmod 755 -- "$SIDE/$1/$2" ;; 100644) chmod 644 -- "$SIDE/$1/$2" ;; esac
}
from_main() { # <path>: as main has it, on the side a; nothing when it does not
  local mode
  mode="$("${TREE[@]}" ls-tree main -- "$1")" || return 1
  [ -n "$mode" ] || return 0
  mode="${mode%% *}"
  "${TREE[@]}" cat-file --filters "main:$1" > "$SIDE/blob" || return 1
  if [ "$mode" = 120000 ]; then mkdir -p -- "$(dirname "$SIDE/a/$1")" && ln -s -- "$(cat "$SIDE/blob")" "$SIDE/a/$1"; else put a "$1" "$SIDE/blob" "$mode"; fi
}
# The two versions side by side, a and b -> MOVED (the paths that differ), $SIDE/patch, LINES, BINARY (the first binary file among them)
MOVED=(); LINES_CHANGED=0; BINARY=""
compare_versions() {
  local path a b rc=0
  read_tree && read_changed && mkdir -- "$SIDE/a" "$SIDE/b" || return 1
  while IFS= read -r path; do
    [ -n "$path" ] || continue
    if [ -n "${FIRST_MODE["$path"]+x}" ]; then
      [ "${FIRST_MODE["$path"]}" = deleted ] || put a "$path" "${FIRST_FILE["$path"]}" "${FIRST_MODE["$path"]}" || return 1
    else from_main "$path" || return 1; fi
    # A path that `git diff main` does not name is as main has it, or is nowhere: git may ignore it now
    if [ -n "${STATUS["$path"]+x}" ]; then
      [ "${STATUS["$path"]}" = D ] || put b "$path" "$REPO/$path" "$(mode_of "$REPO/$path")" || return 1
    elif [ -n "$("${TREE[@]}" ls-tree main -- "$path")" ]; then put b "$path" "$REPO/$path" "$(mode_of "$REPO/$path")" || return 1; fi
    a="$(mode_of "$SIDE/a/$path" && sha_of "$SIDE/a/$path")" || a=""
    b="$(mode_of "$SIDE/b/$path" && sha_of "$SIDE/b/$path")" || b=""
    [ "$a" = "$b" ] || MOVED+=("$path")
  done < <(printf '%s\n' ${FIRST[@]+"${FIRST[@]}"} ${CHANGED[@]+"${CHANGED[@]}"} | LC_ALL=C sort -u)
  # With --no-index, git takes a and b for the prefixes of the names, and exits 1 when they differ
  local -a options=(--no-index --no-renames --no-color --no-ext-diff --no-textconv --no-prefix)
  (cd "$SIDE" && git -c core.quotePath=false diff "${options[@]}" a b) > "$SIDE/raw-patch" || rc=$?
  case "$rc:${#MOVED[@]}" in 0:0) return 0 ;; 1:0|0:*) return 1 ;; 1:*) ;; *) return 1 ;; esac
  sed -E 's#^diff --git [ab]/(.*) [ab]/\1$#diff --git a/\1 b/\1#' "$SIDE/raw-patch" > "$SIDE/patch" || return 1
  rc=0; (cd "$SIDE" && git diff "${options[@]}" --numstat a b) > "$SIDE/numstat" || rc=$?
  [ "$rc" = 1 ] && LINES_CHANGED="$(changed_lines < "$SIDE/numstat")" || return 1
  if grep -q '^-' "$SIDE/numstat"; then
    for path in "${MOVED[@]}"; do for a in a b; do
      [ -n "$BINARY" ] || [ ! -s "$SIDE/$a/$path" ] || [ -L "$SIDE/$a/$path" ] || grep -qI '' "$SIDE/$a/$path" || BINARY="$path"
    done; done
    BINARY="${BINARY:-a file that git calls binary}"
  fi
}

WORD=""; RULE=""; BY=""
answer() { WORD="$1"; RULE="$2"; BY="${3:-none}"; }
find_word() { # <dir>/diff-c1 <whether the second reviewer's first output is valid: 0|5>
  local who out rc=0 by path; local -a entered=()
  [ "$2" = 0 ] || { answer whole "its first output was refused"; return; }
  out="$1-claude.json"
  if [ -s "$out" ] && [ -f "$1-claude.ids" ] && [ -f "$1-claude.in.markers" ]; then
    (check_output "$out" "$1-claude.ids" "$1-claude.in.markers") > /dev/null 2>&1 || rc=$?
  else rc=2; fi
  case "$rc" in
    0) ;;
    5) ! grep -q '"P0"' "$out" || { answer whole "a P0 in the first cycle" "a refused output of the subagent"; return; } ;;   # refused twice: it holds no finding, unless it speaks of a P0
    *) answer whole "the first output of the subagent is missing or could not be checked"; return ;;
  esac
  for who in codex claude; do
    [ "$who" = codex ] || [ "$rc" = 0 ] || continue
    by="$(jq -r '[.blocking_findings[] | select(.priority == "P0")] | if . == [] then empty else .[0].location // "no place given" end' "$1-$who.json")"
    [ -z "$by" ] || { answer whole "a P0 in the first cycle" "$by"; return; }
  done
  read_version "$1" || { answer whole "the version of the first cycle is missing, incomplete or altered"; return; }
  by="$(main_commit)" || by="no main"
  [ "$by" = "$FIRST_MAIN" ] || { answer whole "main is no longer the commit of the first cycle" "$by"; return; }
  compare_versions || { answer whole "the two versions cannot be compared"; return; }
  if [ "${#MOVED[@]}" -eq 0 ]; then
    by="$( { cut -f1 "$SIDE/ids"; jq -r '.verification_obligations[].title, (select(.verdict != "approve") | "its verdict")' "$1-codex.json"; })"; by="${by%%$'\n'*}"
    if [ -z "$by" ]; then answer same "nothing changed, and its first output approves"
    else answer whole "nothing changed, and its first output leaves a point open" "$(squeeze <<< "$by")"; fi
    return
  fi
  for path in "${MOVED[@]}"; do [ -n "${FIRST_MODE["$path"]+x}" ] || entered+=("$path"); done
  # A profile that the correction touches is read as it is now: one that is no longer valid gives the whole
  read_areas || { answer whole "the profile cannot be read"; return; }
  if [ "${#entered[@]}" -gt 0 ]; then
    if by="$(first_in critical "${entered[@]}")"; then answer whole "the correction enters a critical area" "$by"; return; fi
    if by="$(first_in sensitive "${entered[@]}")"; then answer whole "the correction enters a sensitive area" "$by"; return; fi
    by="$(first_protected "${entered[@]}")" || { answer whole "the protected paths of the profile cannot be read"; return; }
    [ -z "$by" ] || { answer whole "the correction touches a protected path that the first diff did not" "$by"; return; }
  fi
  if by="$(first_in critical ${CHANGED[@]+"${CHANGED[@]}"})" && ! jq -e '.exit == 0 and .level == "critical"' "$1-codex.call.json" > /dev/null 2>&1; then
    answer whole "no critical call has read a critical area that the diff touches" "$by"; return
  fi
  [ -z "$BINARY" ] || { answer whole "the correction changes a binary file" "$BINARY"; return; }
  by="$LINES_CHANGED of $FIRST_LINES changed lines"
  if [ $((2 * LINES_CHANGED)) -gt "$FIRST_LINES" ]; then answer whole "the correction is more than half of the first diff" "$by"
  else answer correction "the correction is at most half of the first diff" "$by"; fi
}

# ---- the input ---------------------------------------------------------------------------------------------------------
asked() { # the unresolved obligations, then its own findings, each with what the author changed
  local id
  while IFS=$'\t' read -r id _; do
    if [[ "$id" == O* ]]; then
      jq -r --arg id "$id" '.[] | select(.id == $id) | "\n## \(.id) (\(.priority)), an obligation of the plan review: \(.title)\n\n\(.detail // "")\n\nIts criterion:\n\(.criterion)"' "$OBLIGATIONS" || return 1
    else
      jq -r --arg id "$id" --argjson n "${id#X}" '.blocking_findings[$n - 1] | "\n## \($id) (\(.priority)), your finding in the first cycle: \(.title)\n\nAt \(.location):\n\(.detail)\n\nWhat you recommended:\n\(.recommendation)"' "$1" || return 1
    fi
    jq -r --arg id "$id" '"\nWhat the author changed since:\n\(.[$id])"' "$CHANGES" || return 1
  done < "$SIDE/ids"
}
input_of() { # <issue number> <first output> <check's error, or empty>. 1 when a part of it could not be written
  if [ "$WORD" = correction ]; then
    printf 'Review the correction below against issue #%s: the second cycle of the diff review, which verifies.\n' "$1"
    printf '\n%s\n' "This is the correction, not the whole change: the difference between the version that you read in the first cycle and the work tree. The whole change is in the work tree that is your working directory: read there whatever you need. The list of all its files follows the difference. Check that each point listed below is met, and that the correction breaks nothing: a defect that it introduced is a regression. A material defect that you find anywhere, in the correction or outside it, is still reported with its priority."
  else printf 'Review the diff below against issue #%s, focused on its Done when: every item addressed, each change in behaviour covered by a test, nothing changed outside its scope.\n' "$1"; fi
  printf '\n# The issue\n\n'; cat -- "$ISSUE" || return 1
  if [ -n "$DIRECTION" ]; then printf '\n# A change of scope directed by the maintainer\n\n'; cat -- "$DIRECTION" || return 1; fi
  if [ "$WORD" = correction ]; then
    printf '\n# The correction\n\n'; cat -- "$SIDE/patch" || return 1
    printf '\n# The files of the whole change, against main (A added, M changed, D deleted, T another type)\n\n'
    "${TREE[@]}" diff --name-status --no-renames main -- || return 1
  else printf '\n# The diff\n\n'; "${TREE[@]}" diff "${DIFF_OPTIONS[@]}" main -- || return 1; fi
  printf '\n# The latest output of the verification\n\n'; cat -- "$OUTPUT" || return 1
  # The text of the technologies ends that file; it is taken from the run's state alone, so that one of an earlier cycle never stays beside it
  if [ -s "$FOCUS" ]; then echo; awk '$0 == "# The technologies of this change" { exit } { print }' "$FOCUS" || return 1; fi
  if [ -n "$GUIDANCE" ]; then echo; cat -- "$GUIDANCE" || return 1; fi
  if [ -s "$SIDE/ids" ]; then
    printf '\n# What you left open in the first cycle\n\nIn `resolutions`, answer each identifier below exactly once, and no other: resolved or unresolved, with the evidence.\n'
    asked "$2" || return 1
  fi
  if [ -n "$3" ]; then printf '\n# Your earlier output\n\nIt was refused by the script that checks it, for this reason. Do not repeat it.\n%s\n' "$3"; fi
}

usage_second="usage: second <dir>/diff-c2 <issue number> --issue <file> --output <file of step 6> [--changes <changes.json>] [--direction <file>]"
cmd_second() { # <dir>/diff-c2 <issue number> [option...]
  local call="$1" issue="$2" first dir next f rc=0 previous bad log="" wrong=""
  shift 2
  ISSUE=""; OUTPUT=""; CHANGES=""; DIRECTION=""
  while [ $# -gt 0 ]; do
    [ $# -ge 2 ] || die 2 "$usage_second"
    f="$(abs "$2")"
    case "$1" in --issue) ISSUE="$f" ;; --output) OUTPUT="$f" ;; --changes) CHANGES="$f" ;; --direction) DIRECTION="$f" ;; *) die 2 "$usage_second" ;; esac
    [ -f "$f" ] || die 2 "no such file: $f"; shift 2
  done
  [ -n "$ISSUE" ] && [ -n "$OUTPUT" ] && [[ "$issue" =~ ^[0-9]+$ ]] || die 2 "$usage_second"
  outside_repo "$call"
  [[ "$(basename "$call")" =~ ^diff[0-9]?-c2$ ]] || die 2 "the second cycle of a diff review is named <dir>/diff-c2: $call"
  first="${call%2}1"; dir="$(dirname "$call")"; next="$call-codex"
  for f in json refused.json call.json; do [ ! -e "$next.$f" ] || die 12 "this call was made already, with the input built for it: $next.$f"; done
  for f in json ids in.markers; do [ -f "$first-codex.$f" ] || die 2 "no such file: $first-codex.$f"; done
  OBLIGATIONS="$dir/obligations.json"; FOCUS="$dir/diff-focus.md"
  [ -f "$OBLIGATIONS" ] || ! grep -q '^O[0-9]' "$first-codex.ids" || die 2 "the first cycle asked obligations, and there is no $OBLIGATIONS"
  open_side

  # its first output, checked again: what it left open, and the identifiers asked, come from it and never from the author
  (check_output "$first-codex.json" "$first-codex.ids" "$first-codex.in.markers") > "$SIDE/check" 2>&1 || rc=$?
  case "$rc" in
    0) previous="$first-codex.json" ;;
    5) previous=invalid; wrong="$(refusal "$first-codex" < "$SIDE/check")" ;;
    *) cat -- "$SIDE/check"; return "$rc" ;;
  esac
  local -a from=(--previous "$previous"); [ ! -f "$OBLIGATIONS" ] || from+=(--obligations "$OBLIGATIONS")
  cmd_idsfile "$SIDE/ids" X "${from[@]}" > /dev/null
  if [ -z "$CHANGES" ]; then CHANGES="$SIDE/changes"; echo '{}' > "$CHANGES"; fi
  bad="$(jq -r --argjson ids "$(cut -f1 "$SIDE/ids" | jq -R . | jq -s .)" '
    ($ids - keys | map("\(.) has no change")), (keys - $ids | map("\(.) is not asked")),
    [to_entries[] | select(.value | type != "string" or (test("[^[:space:]]") | not)) | "\(.key): what changed is not a text"] | .[]' "$CHANGES" 2> /dev/null)" \
    || die 2 "not an object, {\"X1\": \"what the author changed\"}: $CHANGES"
  [ -z "$bad" ] || die 2 "$CHANGES: $(paste -sd';' <<< "$bad")"
  bad="$(jq -r '.[]' "$CHANGES" | { grep -owE -e "$FINDING_ID" || true; } | { grep -vxF -f <(cut -f1 "$SIDE/ids") || true; } | sort -u | paste -sd, -)"
  [ -z "$bad" ] || { echo "second: what changed names $bad, which this input does not ask: say it without the identifier"; return 10; }

  find_word "$first" "$rc"
  rm -f -- "$next.in" "$next.in.markers" "$next.ids" "$next.input.json"
  if [ "$WORD" = same ]; then f="$first-codex.json"
  else
    [ "${#TREE[@]}" -gt 0 ] || read_tree || die 2 "cannot read the work tree"
    read_guidance "$dir"
    f="$next.in"; input_of "$issue" "$first-codex.json" "$wrong" > "$SIDE/input" || die 2 "cannot build the input"
    log="$(tr -d '\0' < "$SIDE/input")"; printf '%s\n' "${log//"$REPO"/.}" > "$f"
    cmd_scan "$f" || { rc=$?; rm -f -- "$f"; return "$rc"; }
    cmd_mark "$f"
  fi
  cp -- "$SIDE/ids" "$next.ids"
  jq -n --arg w "$WORD" --arg r "$RULE" --arg b "$BY" --arg s "$(sha_of "$f")" '{input: $w, rule: $r, by: $b, sha256: $s}' > "$next.input.json"
  echo "second: $WORD; rule: $RULE; decided by: $BY"
  if [ "$WORD" = same ]; then echo "second: the second reviewer is not called; give decide $f, with $next.ids"
  else echo "second: $(wc -l < "$f") lines, $(wc -c < "$f") bytes, $(grep -c . "$next.ids" || true) identifier(s), in $f"; fi
}

# ---- what the other commands ask ----------------------------------------------------------------------------------------
is_built() { # <the call> <file> <word>...: the script built this file, with one of these words, and it has not changed since
  local record="$1.input.json" file="$2"; shift 2
  [ -f "$file" ] && jq -e --arg s "$(sha_of "$file")" '.sha256 == $s and (.input | IN($ARGS.positional[]))' "$record" --args "$@" > /dev/null 2>&1
}
# The second cycle of the diff review sends an input that this file built, and no other
check_given() { # <input> <the call>
  [[ "$(basename "$2")" =~ ^diff[0-9]?-c2-codex$ ]] || return 0
  is_built "$2" "$1" correction whole || die 2 "not the input that a script built for this call, or changed since. Nothing was sent: review.sh second ${2%-codex} builds it"
  jq -r '"codex: input \(.input); rule: \(.rule); decided by: \(.by)"' "$2.input.json"
}
# `decide` takes a first output as the second cycle's only when nothing changed
check_same() { # <output given for the second reviewer>
  [[ "$(basename "$1")" =~ ^diff[0-9]?-c1-codex\.json$ ]] || return 0
  is_built "${1%1-codex.json}2-codex" "$1" same || die 2 "a first output does not stand for the second cycle, unless review.sh second answered same for it: $1"
}
given_input() { jq -c '{input, input_rule: .rule}' "$1.input.json" 2> /dev/null || echo '{"input": null, "input_rule": null}'; }   # <the call>, for its record
