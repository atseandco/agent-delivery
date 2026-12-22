#!/usr/bin/env bash
# The checks of a design record that an issue implements, for fix-issue's obligations (issue #11).
#
#   design-checks.sh <issue> [--out <file>]
#       reads the issue's body. Each design it implements is one line of it, exactly:
#
#         Implements design: <record>, checks <V1, V2 ...>
#
#       <record> is the URL of the first comment that skills/design posted (not of its details), on an issue of the profile's
#       repository (https://github.com/<owner>/<name>/issues/<n>#issuecomment-<id>), or the path of
#       a tracked file of the work tree that holds the record; the checks are separated by ", ".
#       A comment is trusted only from the maintainer's or the agent's login (repository profile;
#       AGENT_PROFILE overrides it, for tests).
#       Prints a JSON array, one obligation per check named, in numeric order, with the check's
#       criterion and "origin": "design <record> V<n>"; `review.sh obligations --design` numbers
#       them after the others. With --out, writes the array to <file>, outside the work tree,
#       instead of stdout (issue #17); no file when it prints none.
#       0 printed or written; 1 no such line, nothing on stdout; 2 usage or a failed read; 3 a malformed line,
#       an untrusted author, a record or a check that is not there: the run stops.
#
# In a record, a check is "- V<n> (D<n>): <title>", then "  Criterion: <criterion>", as
# skills/design/design.sh writes it; indented lines after the criterion continue it.

set -euo pipefail

die() { echo "design-checks: $2" >&2; exit "$1"; }

command -v jq > /dev/null 2>&1 || die 2 "jq is required"
[ $# -eq 1 ] || { [ $# -eq 3 ] && [ "$2" = --out ] && [ -n "$3" ]; } || die 2 "usage: design-checks.sh <issue> [--out <file>]"
issue="$1"
case "$issue" in ''|*[!0-9]*) die 2 "issue must be a number: $issue" ;; esac
top="$(git rev-parse --show-toplevel 2> /dev/null)" || die 2 "not inside a git work tree"
top="$(realpath "$top")"
out=""
if [ $# -eq 3 ]; then
  out="$(realpath -m -- "$3")"
  case "$out/" in "$top"/*) die 2 "refused, inside the work tree: $out" ;; esac
fi
profile="${AGENT_PROFILE:-$top/.claude/agent-profile.json}"

body="$(gh api "repos/{owner}/{repo}/issues/$issue" | jq -er '.body // "" | gsub("\r"; "")')" \
  || die 2 "cannot read the body of #$issue"
# Anything that looks like the line must be the line: one that is misspelled would otherwise drop
# its checks without a word.
lines="$(grep -iE '^[[:space:]>*_`-]*implements design' <<< "$body" || true)"
[ -n "$lines" ] || { echo "design-checks: #$issue names no design" >&2; exit 1; }

value() {
  jq -er --arg k "$1" 'getpath($k | split(".")) | select(type == "string" and length > 0)' "$profile" 2> /dev/null \
    || die 2 "cannot read $1 from the repository profile $profile"
}
repository="$(value repository)"; agent="$(value logins.agent)"; maintainer="$(value logins.maintainer)"

read_comment() { # <url> <issue> <comment id>: the record's text
  local json login
  json="$(gh api "repos/$repository/issues/comments/$3")" || die 3 "no such design record: $1"
  jq -e --arg n "$2" '(.issue_url // "") | endswith("/issues/" + $n)' <<< "$json" > /dev/null \
    || die 3 "comment $3 is not on issue #$2: $1"
  login="$(jq -r '.user.login // "nobody"' <<< "$json")"
  [ "$login" = "$maintainer" ] || [ "$login" = "$agent" ] \
    || die 3 "design record by $login, trusted only from $maintainer or $agent: $1"
  jq -r '.body // "" | gsub("\r"; "")' <<< "$json"
}

read_file() { # <path>: the record's text
  local real
  case "/$1/" in //*|*/../*) die 3 "not a path of the work tree: $1" ;; esac
  git -C "$top" ls-files --error-unmatch -- ":(literal)$1" > /dev/null 2>&1 || die 3 "no such tracked file: $1"
  real="$(realpath -m -- "$top/$1")"
  case "$real" in "$top"/*) ;; *) die 3 "leads out of the work tree: $1" ;; esac
  [ -f "$real" ] || die 3 "no such file: $1"
  tr -d '\r' < "$real"
}

all='[]'
FORM='^Implements design: ([^[:space:],]+), checks (V[1-9][0-9]*(, V[1-9][0-9]*)*)[[:space:]]*$'
while IFS= read -r line; do
  [[ "$line" =~ $FORM ]] || die 3 "malformed line in #$issue, expected 'Implements design: <record>, checks <V1, V2 ...>': $line"
  ref="${BASH_REMATCH[1]}"; wanted="${BASH_REMATCH[2]}"
  details="these are the details of a design record, name the record itself, the comment before them: $ref"
  case "$ref" in
    *://*)
      rest="${ref#"https://github.com/$repository/issues/"}"
      [ "$rest" != "$ref" ] && [[ "$rest" =~ ^([0-9]+)#issuecomment-([0-9]+)$ ]] \
        || die 3 "not a comment on an issue of $repository: $ref"
      text="$(read_comment "$ref" "${BASH_REMATCH[1]}" "${BASH_REMATCH[2]}")" || exit $?
      [ "${text%%$'\n'*}" != "Design record details" ] || die 3 "$details"
      grep -qxE 'Design record: (signed|partial|open)' <<< "${text%%$'\n'*}" \
        || die 3 "not a design record, whose first line is 'Design record: <signed|partial|open>': $ref" ;;
    *) text="$(read_file "$ref")" || exit $?
      [ "${text%%$'\n'*}" != "Design record details" ] || die 3 "$details" ;;
  esac
  found="$(jq -Rn --arg ref "$ref" --arg wanted "$wanted" '
    reduce inputs as $l ({checks: [], open: false};
      if ($l | test("^- V[0-9]+ \\(D[0-9]+\\): ")) then
        .open = false | .checks += [$l | capture("^- (?<id>V[0-9]+) \\((?<choice>D[0-9]+)\\): (?<title>.*)$") + {criterion: null}]
      elif ($l | test("^  Criterion: ")) and (.checks | length) > 0 and .checks[-1].criterion == null then
        .open = true | .checks[-1].criterion = ($l | sub("^  Criterion: +"; ""))
      elif .open and ($l | test("^  +[^ ]")) then .checks[-1].criterion += " " + ($l | sub("^ +"; ""))
      else .open = false end)
    | .checks as $c | [($wanted | split(", ") | unique_by(ltrimstr("V") | tonumber))[] as $id | [$c[] | select(.id == $id)] as $m
      | if ($m | length) == 0 then {problem: "no check \($id)"}
        elif ($m | length) > 1 then {problem: "check \($id) defined \($m | length) times"}
        elif (($m[0].criterion // "") | test("[^ ]") | not) then {problem: "check \($id) has no criterion"}
        else $m[0] | {title, detail: "Check \($id) of choice \(.choice) of the design \($ref), which this issue implements.",
          location: null, basis: {kind: "decision", reference: "\($ref) \($id)"}, priority: "P1", criterion,
          origin: "design \($ref) \($id)"} end]' <<< "$text")" || die 2 "cannot read the checks of $ref"
  problems="$(jq -r '[.[] | .problem // empty] | join("; ")' <<< "$found")"
  [ -z "$problems" ] || die 3 "$problems in the design record $ref"
  all="$(jq -n --argjson a "$all" --argjson b "$found" '$a + $b')"
done <<< "$lines"
if [ -n "$out" ]; then printf '%s\n' "$all" > "$out" || die 2 "cannot write $out"; else printf '%s\n' "$all"; fi
echo "design-checks: $(jq length <<< "$all") check(s) for #$issue" >&2
