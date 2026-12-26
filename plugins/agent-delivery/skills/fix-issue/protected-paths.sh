#!/usr/bin/env bash
# Lists the protected paths among changed paths, without AI (issues #382, #460). A path is
# protected when the repository profile's table (protected_paths) holds a pattern that matches
# it; in saas-btp that table is ADR-ORG-009's protected classes (5, 6, 7, 9) and every
# path under infra/ (§4). The profile is AGENT_PROFILE, or else .claude/agent-profile.json at the
# root of the work tree; its globs follow profile.sh.
#
#   protected-paths.sh <base>   the paths <base>...HEAD changes, renames as delete and add
#   protected-paths.sh -        the paths read from standard input, one per line
#   protected-paths.sh listed <list>   every path of a file, protected or not, once it is known to be the list that `approved --file`
#                               takes: plain paths of files, one a line, at least one; 2 otherwise (codex-level.sh)
#   protected-paths.sh classes  the paths read from standard input, each as "<class> <path>": the highest class whose pattern names it
#                               in protected_paths or in risk_classes; 3, code, when none does; "?" then when the profile has no
#                               risk_classes, since nothing says that it is not data (issue #47)
#
# Prints each protected path once, in input order. Exit 0 with or without protected paths,
# 2 on usage, a failed git command, or a profile that cannot be read or holds no pattern. The
# Dependabot exception of ADR-ORG-009 §3 is not applied: /fix-issue opens no Dependabot pull
# request.
#
# Which of them has the maintainer opened on the issue (ADR-ORG-009 §4; issue #35)?
#
#   protected-paths.sh approved <issue> --file <list>   the paths of a file, one per line: the plan's
#   protected-paths.sh approved <issue> --work-tree     those that the work tree changes since the branch left main: what is
#                                                       committed, staged, changed or deleted, and the new files git does not ignore
#   protected-paths.sh approved <issue> --base <base>   the paths <base>...HEAD changes
#
# Exit 0, nothing printed: none is protected. Exit 0: all are open, "open: <path> <URL of what opens it>" for each, then
# "how: <words for the pull request>". Exit 13: "not open: <path>" for each that no approval opens, then the comment that the
# maintainer can post, ready to copy. Exit 2: the check was not made, and says nothing of any path: usage, a list that is empty or
# holds something else than plain paths of files, a profile without the logins, git or GitHub that cannot be read.
#
# What opens a path: a comment of the profile's logins.maintainer whose first line begins with "Approved", "Approval" or
# "Maintainer approval"; or the text under "## Scope" of an issue whose author is that login, without its two forecast lines. Each opens
# the paths that it names in backticks, from the root: a file; a directory, "x/" or "x/**"; either with a <placeholder>, which
# stands for characters of one name, never for a "/". Nothing else is a pattern. A name without its directory is a file of the root.
# A quoted line, a code block and a hidden comment open nothing.
#
# Who edited it: a token that can write may edit a text of the maintainer. GitHub's GraphQL gives the last editor (Issue.editor and
# IssueComment.editor, https://docs.github.com/en/graphql/reference/issues), and an issue or a comment last edited by another login than
# the maintainer's, or by an unknown one, opens nothing.
#
# What this does not see: an edit that the maintainer's own later edit covers; who acted under the maintainer's login; what the
# words around a path say ("Approved, except `x`" opens x), nor the sections of a file that they limit; a profile whose table
# the run itself has changed.

set -euo pipefail

die() { echo "protected-paths: $1" >&2; exit 2; }

HERE="$(cd "$(dirname "$(realpath "$0")")" && pwd)"
if [ -n "${AGENT_PROFILE:-}" ]; then PROFILE="$AGENT_PROFILE"
else PROFILE="$(git rev-parse --show-toplevel 2>/dev/null)/.claude/agent-profile.json" || die "not inside a git work tree"; fi
[ -f "$PROFILE" ] || die "no repository profile at $PROFILE"
mapfile -t PATTERNS < <(jq -r '.protected_paths[]?.patterns[]?' "$PROFILE" 2>/dev/null) \
  || die "cannot read protected_paths from the repository profile $PROFILE"
[ "${#PATTERNS[@]}" -gt 0 ] || die "no protected pattern in the repository profile $PROFILE"

mapfile -t REGEXES < <(bash "$HERE/profile.sh" regex "${PATTERNS[@]}")
[ "${#REGEXES[@]}" -eq "${#PATTERNS[@]}" ] || die "cannot read the patterns of the repository profile $PROFILE"

USAGE="usage: protected-paths.sh <base> | protected-paths.sh - | protected-paths.sh listed <list> | protected-paths.sh classes | protected-paths.sh approved <issue> --file <list> | --work-tree | --base <base>"

protected() { # <path>...: those that are protected, once each, in order
  local path re; local -A seen=()
  for path in "$@"; do
    [ -n "$path" ] && [ -z "${seen[$path]+x}" ] || continue
    for re in "${REGEXES[@]}"; do
      if [[ "$path" =~ $re ]]; then seen[$path]=1; printf '%s\n' "$path"; break; fi
    done
  done
}

known() { git rev-parse --verify --quiet "$1^{commit}" >/dev/null || die "unknown base: $1"; }

listed() { # <file> -> PATHS. A path written in another way would pass for one that is not protected
  local p top; [ -f "$1" ] && [ -r "$1" ] || die "no such file: $1"
  top="$(git rev-parse --show-toplevel 2>/dev/null)" || top=""
  while IFS= read -r p || [ -n "$p" ]; do
    p="${p%$'\r'}"; [ -n "$p" ] || continue
    case "/$p/" in
      /[[:space:]]*|*[[:space:]]/|*//*|*/./*|*/../*|*[*?{}\\\`]*|/[-+]" "*|*" ("*")/") die "not the plain path of a file from the root: $p" ;;
    esac
    [ -z "$top" ] || [ -L "$top/$p" ] || [ ! -d "$top/$p" ] || die "a directory, not a file: $p"
    PATHS+=("$p")
  done < "$1"
  [ "${#PATHS[@]}" -gt 0 ] || die "$1 names no file"
}

changed() { # <git arguments>... -> PATHS, whatever the names; -z, so that git quotes none
  local p; git "$@" -z > "$TMP/list" || die "git $1 failed"
  while IFS= read -r -d '' p; do
    case "$p" in *$'\n'*) die "a file's name holds a line break: $(printf '%q' "$p")" ;; esac
    PATHS+=("$p")
  done < "$TMP/list"
}

QUERY='query($owner: String!, $repo: String!, $issue: Int!, $endCursor: String) { repository(owner: $owner, name: $repo) { issue(number: $issue) {
  url body author { __typename login } editor { __typename login } lastEditedAt
  comments(first: 100, after: $endCursor) { pageInfo { hasNextPage endCursor }
    nodes { url body author { __typename login } editor { __typename login } lastEditedAt } } } } }'

approved() { # <issue> <source> [<value>]
  local issue="$1" maintainer base answer
  case "$issue" in ''|*[!0-9]*) die "issue must be a number: $issue" ;; esac
  maintainer="$(jq -er '.logins.maintainer | select(type == "string" and length > 0)' "$PROFILE" 2>/dev/null)" \
    || die "cannot read logins.maintainer from the repository profile $PROFILE"
  jq -e '.logins | .agent != .maintainer' "$PROFILE" >/dev/null 2>&1 || die "the agent and the maintainer have the same login in $PROFILE"
  TMP="$(mktemp -d)" || die "no temporary directory"; trap 'rm -rf "$TMP"' EXIT
  PATHS=()
  case "$2:$#" in
    --file:3) listed "$3" ;;
    --base:3) known "$3"; changed diff --name-only --no-renames "$3...HEAD" ;;
    --work-tree:2)
      cd "$(git rev-parse --show-toplevel)" || die "not inside a git work tree"
      base="$(git merge-base HEAD refs/remotes/origin/main 2>/dev/null || git merge-base HEAD main 2>/dev/null)" || die "no main to compare with"
      changed diff --name-only --no-renames "$base"
      changed diff --cached --name-only --no-renames "$base"
      changed ls-files --others --exclude-standard ;;
    *) die "$USAGE" ;;
  esac
  protected ${PATHS[@]+"${PATHS[@]}"} > "$TMP/protected"
  [ -s "$TMP/protected" ] || return 0
  # --slurp gives the pages as one list; the last one says that there is no other (protected-paths.jq)
  gh api graphql --paginate --slurp -F owner='{owner}' -F repo='{repo}' -F issue="$issue" -f query="$QUERY" > "$TMP/pages" \
    || die "cannot read issue #$issue and its comments"
  answer="$(jq -c -L "$HERE" --arg maintainer "$maintainer" --argjson paths "$(jq -Rn '[inputs]' "$TMP/protected")" -f "$HERE/protected-paths.jq" "$TMP/pages" 2>/dev/null)" \
    && [ -n "$answer" ] || die "GitHub's answer on issue #$issue cannot be read whole"
  jq -r '.text' <<<"$answer"
  jq -e '.open' <<<"$answer" >/dev/null || exit 13
}

if [ "${1:-}" = approved ] && [ $# -gt 1 ]; then
  [ $# -ge 3 ] || die "$USAGE"
  shift; approved "$@"; exit 0
fi
if [ "${1:-}" = listed ] && [ $# -eq 2 ]; then PATHS=(); listed "$2"; printf '%s\n' "${PATHS[@]}"; exit 0; fi
[ $# -eq 1 ] || die "$USAGE"
if [ "$1" = classes ]; then
  TABLE="$(jq -r '((.protected_paths + (.risk_classes // []))[] | .class as $c | .patterns[] | "\($c)\t\(.)")' "$PROFILE" 2>/dev/null | sort -srn -k1,1)" && [ -n "$TABLE" ] \
    || die "cannot read the classes of the repository profile $PROFILE"
  mapfile -t CLASSES < <(cut -f1 <<<"$TABLE"); mapfile -t GLOBS < <(cut -f2- <<<"$TABLE")
  mapfile -t REGEXES < <(bash "$HERE/profile.sh" regex "${GLOBS[@]}")
  [ "${#REGEXES[@]}" -eq "${#CLASSES[@]}" ] || die "cannot read the patterns of the repository profile $PROFILE"
  other="$(jq -r 'if has("risk_classes") then "3" else "?" end' "$PROFILE")"
  while IFS= read -r path || [ -n "$path" ]; do
    [ -n "$path" ] || continue
    class="$other"
    for i in "${!REGEXES[@]}"; do if [[ "$path" =~ ${REGEXES[$i]} ]]; then class="${CLASSES[$i]}"; break; fi; done
    printf '%s %s\n' "$class" "$path"
  done
  exit 0
fi
if [ "$1" = "-" ]; then
  paths="$(cat)"
else
  known "$1"
  paths="$(git diff --name-only --no-renames "$1...HEAD")" || die "git diff failed against $1"
fi
mapfile -t PATHS <<<"$paths"
protected "${PATHS[@]}"
