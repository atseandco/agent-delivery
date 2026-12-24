#!/usr/bin/env bash
#
# What a run knows and does not publish (issue #13): a weakness that main holds, or that the change
# leaves open. Each point is one file outside git; every text is checked against them before it is
# posted. The author classifies, whoever found the point, and withholds when in doubt.
#
#   withheld.sh add <file.json>             records a point: { titles: [..], quotes: [..], places:
#                                           ["<path>[:<line>[-<line>]]"], detail, from }
#   withheld.sh add <output.json> <list> <n>   records the n-th finding (from 1) of a list of a
#                                           reviewer's output: blocking_findings, findings ...
#   withheld.sh list [--all]                the points of this session, or all, whole, then what the
#                                           product's SECURITY.md says: for the conversation alone
#   withheld.sh check [--public] <file>     may this text be posted? --public: it goes to a repository
#                                           other than this one
#   withheld.sh commits <base> <tip>        the same for the commit messages of <base>..<tip> and the
#                                           titles and places in the lines they add
#   withheld.sh any                         0 when a point is withheld for this repository, 1 when none
#   withheld.sh visibility                  prints private, or public: GitHub's answer, and public when
#                                           it gives none or another
#
# The points are in ${AGENT_WITHHELD_DIR:-${XDG_STATE_HOME:-~/.local/state}/agent-delivery/withheld}, in
# one directory per repository of the profile, shared by its clones and kept from one run to the next.
# No command removes one: the maintainer deletes its file once the weakness is fixed or refuted.
#
# A text is refused when it holds a title, a quote or one of its lines, a sentence of the detail, or a
# place: the line, or the file alone unless the branch changes it (the diff names it) or an earlier
# session recorded the point (withheld.jq). Other words for the same thing are not recognised.
#
# The time of a check grows with the size of the text: about 3 seconds for 1 MB. One that is not done within
# AGENT_WITHHELD_SECONDS, 25 by default, is given up: exit 2, with what to do. The hook that calls it has 120
# seconds, of which fetching main may take 60 and asking GitHub for the visibility 30.
#
# Exit: 0 done, or nothing withheld is in the text, or the repository is private; 1 (any) none; 2 usage,
# something that cannot be read, or a check out of time: nothing is posted then; 15 refused.

set -uo pipefail
umask 077
die() { echo "withheld: $2" >&2; exit "$1"; }
command -v jq > /dev/null || die 2 "jq is required"

HERE="$(dirname "$(realpath "$0")")"
ROOT="$(git rev-parse --show-toplevel 2> /dev/null)" || ROOT="${CLAUDE_PROJECT_DIR:-$(pwd)}"
BASE="$(realpath -m -- "${AGENT_WITHHELD_DIR:-${XDG_STATE_HOME:-$HOME/.local/state}/agent-delivery/withheld}")"
SESSION="${CLAUDE_CODE_SESSION_ID:-}"
LIMIT="${AGENT_WITHHELD_SECONDS:-25}"; [[ "$LIMIT" =~ ^[1-9][0-9]*$ ]] || die 2 "AGENT_WITHHELD_SECONDS is not a number of seconds: $LIMIT"
KEY="$(jq -r '.repository | select(type == "string" and test("^[A-Za-z0-9._-]+/[A-Za-z0-9._-]+$")) | sub("/"; "__")' "${AGENT_PROFILE:-$ROOT/.claude/agent-profile.json}" 2> /dev/null)" || KEY=""

shopt -s nullglob
points() { # FILES: this repository's points, or every one when the profile names no repository
  if [ -n "$KEY" ]; then FILES=("$BASE/$KEY"/W*.json); else FILES=("$BASE"/*/W*.json); fi
}
read_points() { # -> POINTS
  POINTS="$(jq -s 'if all(.[]; type == "object" and (.titles | type) == "array") then . else error("not a point") end' "${FILES[@]}" 2> /dev/null)" \
    || die 2 "a point in $BASE cannot be read, so no text can be checked: say so to the maintainer"
}
visibility() {
  local v; v="$(cd "$ROOT" && timeout 30 gh api 'repos/{owner}/{repo}' --jq .visibility 2> /dev/null)" || v=""
  if [ "$v" = private ]; then echo private; else echo public; fi
}

cmd_add() {
  local point n
  [ -f "$1" ] || die 2 "no such file: $1"
  case "$BASE/" in "$(realpath -m -- "$ROOT")"/*) die 2 "$BASE is inside the work tree: a point is kept outside it" ;; esac
  point="$(jq --arg list "${2:-}" --argjson n "${3:-0}" --arg s "$SESSION" --arg at "$(date -u +%Y-%m-%dT%H:%M:%SZ)" '
    def text: select(type == "string" and test("[^[:space:]]"));
    (if $list == "" then . else .[$list][$n - 1] // error("no finding") end) as $f
    | [$f | .detail, .criterion, .consequence, .trigger, .recommendation, .entry, .path_to_harm, .fix, .why | text] as $prose
    | { titles: [$f | (.titles[]?, .title) | text], quotes: [$f | (.quotes[]?, .evidence.quote?, .quote) | text],
        places: ([$f | (.places[]?, .location, (.evidence.source? | select(. != "input"))) | text
                  | select(startswith("input:") | not) | split(" ")[0] | select(test("[/.]"))] | unique),
        words: [$prose[] | gsub("\\s+"; " ") | splits("(?<=[.;:]) ")], from: ($f.from // $list), session: $s, at: $at, finding: $f }' "$1" 2> /dev/null)" \
    || die 2 "no such finding in $1"
  jq -e '(.titles | length) > 0 and all(.titles[]; [scan("[A-Za-z0-9]")] | length >= 10) and ((.places + .quotes) | length) > 0' <<< "$point" > /dev/null \
    || die 2 "not recorded: a point needs a title of 10 letters or digits at least, so that it can be looked for, and a place or a quote"
  [ -n "$KEY" ] || die 2 "the profile names no repository, so the point has no directory"
  mkdir -p "$BASE/$KEY" || die 2 "cannot create $BASE/$KEY"
  n=1; while ! (set -C; : > "$BASE/$KEY/W$n.json") 2> /dev/null; do n=$((n + 1)); [ "$n" -lt 10000 ] || die 2 "cannot write in $BASE/$KEY"; done
  jq --arg id "W$n" '{id: $id} + .' <<< "$point" > "$BASE/$KEY/W$n.json" || die 2 "cannot write $BASE/$KEY/W$n.json"
  echo "withheld: W$n recorded in $BASE/$KEY/W$n.json"
}

cmd_list() {
  local f found=""
  points; [ "${#FILES[@]}" -gt 0 ] || { echo "withheld: nothing"; return; }
  read_points
  jq -r --arg s "$SESSION" --arg all "${1:-}" '.[] | select($all != "" or $s == "" or .session == $s)
    | "\(.id), \(.at), from \(.from)", (.titles[] | "  title: \(.)"), (.places[] | "  place: \(.)"), (.quotes[] | "  quote: \(.)"), (.finding | tojson | "  whole: \(.)"), ""' <<< "$POINTS"
  # The three places where GitHub reads a security policy
  for f in .github/SECURITY.md SECURITY.md docs/SECURITY.md; do [ -f "$ROOT/$f" ] && { found="$f"; break; }; done
  if [ -n "$found" ]; then echo "How to report it, from $found:"; echo; cat -- "$ROOT/$found"
  else echo "This repository has no SECURITY.md: the maintainer chooses how to report it, never in public."; fi
}

in_time() { # <command>...: runs it in what is left of the limit; 124 when that is not enough
  local left=$((LIMIT - SECONDS))
  [ "$left" -ge 1 ] || return 124
  timeout "$left" "$@"
}
unchecked() { # <exit code> <what>
  [ "$1" -ne 124 ] || die 2 "$2 could not be checked within $LIMIT s, so it is not posted. Trying again would not help. For a text to post: make it shorter. For a push: leave the commits as they are, stop, and tell the maintainer, who reads them and pushes, or gives AGENT_WITHHELD_SECONDS a higher value."
  die 2 "$2 could not be checked, so it is not posted"
}

refused() { # <what> <text file> <true for code>: 0 when the text says nothing withheld, 15 otherwise
  local base changed hits
  base="$(git -C "$ROOT" merge-base HEAD refs/remotes/origin/main 2> /dev/null || git -C "$ROOT" merge-base HEAD main 2> /dev/null)" || base=""
  changed="$([ -z "$base" ] || git -C "$ROOT" -c core.quotePath=false diff --name-only --no-renames "$base" 2> /dev/null)"
  hits="$(in_time jq -r --rawfile text "$2" --arg session "$SESSION" --argjson code "$3" --argjson changed "$(jq -Rn '[inputs]' <<< "$changed")" -f "$HERE/withheld.jq" <<< "$POINTS")" \
    || unchecked $? "$1"
  [ -n "$hits" ] || return 0
  if [ "$PUBLIC" = no ] && [ "$(visibility)" = private ]; then echo "withheld: $1 names a point; the repository is private, so it passes"; return 0; fi
  echo "withheld: $1 is refused, it holds $(paste -sd, - <<< "$hits" | sed 's/,/, /g'). Say only: A point of this run waits for the maintainer." >&2
  return 15
}

PUBLIC=no
case "${1:-}:$#" in
  add:2|add:4) shift
    [ $# -eq 1 ] || [[ "$3" =~ ^[1-9][0-9]*$ ]] || die 2 "the finding's number, from 1: $3"
    cmd_add "$@" ;;
  list:1) cmd_list ;;
  list:2) [ "$2" = --all ] || die 2 "unknown option: $2"; cmd_list all ;;
  any:1) points; [ "${#FILES[@]}" -gt 0 ] ;;
  visibility:1) visibility ;;
  check:2|check:3) shift
    if [ $# -eq 2 ]; then [ "$1" = --public ] || die 2 "unknown option: $1"; PUBLIC=yes; shift; fi
    [ -f "$1" ] && [ -r "$1" ] || die 2 "no such text: $1"
    points; [ "${#FILES[@]}" -gt 0 ] || exit 0
    read_points; refused "the text" "$1" false ;;
  commits:3)
    points; [ "${#FILES[@]}" -gt 0 ] || exit 0
    read_points; T="$(mktemp -d)" || die 2 "no temporary directory"; trap 'rm -rf "$T"' EXIT
    in_time git log --format=%B "$2..$3" -- > "$T/messages" 2> /dev/null || unchecked $? "the list of commits $2..$3"
    in_time git log -p --no-color --no-ext-diff --no-textconv --format= "$2..$3" -- > "$T/diff" 2> /dev/null || unchecked $? "the diff of the commits $2..$3"
    { grep -aE '^\+' "$T/diff" || true; } | sed -E '/^\+\+\+ /d; s/^\+//' > "$T/added"
    refused "a commit message" "$T/messages" false && refused "a line that a commit adds" "$T/added" true ;;
  *) die 2 "usage: withheld.sh add <file.json> [<list> <n>] | list [--all] | check [--public] <file> | commits <base> <tip> | any | visibility" ;;
esac
