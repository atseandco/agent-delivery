#!/usr/bin/env bash
#
# Launches a Claude Code session in an agent workspace with that workspace's GitHub identity
# (atseandco/agent-delivery#3; ADR-ORG-015; ADR-ORG-016 §7). Run from the stable copy of this
# repository: a clone detached on a commit of main, never an agent workspace (where agents change
# code no one has reviewed yet) nor the plugin cache (whose path changes with each version).
#
#   claude-agent.sh <name> [options]        a workspace of the table
#   claude-agent.sh <name> <n> [options]    a numbered workspace of the table
#   claude-agent.sh [options]               the workspace the current directory is in
#
# The options go to `claude`. The workspaces table is local to the workstation, outside every
# repository: AGENT_DELIVERY_WORKSPACES, or else ${XDG_CONFIG_HOME:-~/.config}/agent-delivery/workspaces.
# It holds names only, never a secret value; its format is in workspaces.example, next to this file.
#
# Before `claude` runs, the launcher checks that the stable copy has no local change and is not a
# workspace of the table, then obtains the workspace's identity; it never falls back:
#   app          the workspace's git credential helper must be this copy's github-app-token.sh,
#                which must mint a token; `gh` comes first on PATH from this copy's identity/bin.
#   doppler-run  `doppler run --no-fallback --project <project> --config <config> -- claude`:
#                Doppler neither reads nor writes its fallback snapshot, which would serve the last
#                secrets read once the API stops answering or the service token is revoked.
# Either way GH_TOKEN and GITHUB_TOKEN are unset, GIT_TERMINAL_PROMPT=0, and
# CLAUDE_CODE_SESSIONEND_HOOKS_TIMEOUT_MS gives the session's SessionEnd hooks the timeout of the
# plugin's own, so that run-record.sh session-end publishes the run record before it is cut
# (atseandco/agent-delivery#7). The session starts in the workspace; the calling shell's directory
# does not change.
#
# Exit: 2 usage; 1 a missing workspace, table, command or identity, or a check that failed;
# otherwise claude's.

set -uo pipefail

die() { local code="$1"; shift; echo "claude-agent: $*" >&2; exit "$code"; }

SELF="$(realpath "$0")"
ID_DIR="${SELF%/*}"
TABLE="${AGENT_DELIVERY_WORKSPACES:-${XDG_CONFIG_HOME:-$HOME/.config}/agent-delivery/workspaces}"

# The table: one workspace per line, "<name> <directory> app" or
# "<name> <directory> doppler-run <project> <config>"; blank lines and "#" comments are ignored.
NAMES=(); DIRS=(); IDS=(); PROJECTS=(); CONFIGS=()
[ -f "$TABLE" ] && [ -r "$TABLE" ] \
  || die 1 "cannot read the workspaces table $TABLE (start from $ID_DIR/workspaces.example)"
lineno=0
while IFS= read -r line || [ -n "$line" ]; do
  lineno=$((lineno + 1))
  read -r -a f <<<"${line%%#*}"
  [ "${#f[@]}" -eq 0 ] && continue
  at="the workspaces table $TABLE, line $lineno"
  for v in "${f[@]}"; do
    case "$v" in dp.*) die 1 "$at: a value shaped like a Doppler token; the table holds names only" ;; esac
  done
  [ "${#f[@]}" -ge 3 ] || die 1 "$at: expected <name> <directory> <identity>"
  name="${f[0]}" dir="${f[1]}" id="${f[2]}"
  [[ "$name" =~ ^[a-z0-9][a-z0-9-]*$ ]] || die 1 "$at: the name is not lowercase letters, digits and dashes"
  for known in "${NAMES[@]}"; do [ "$known" != "$name" ] || die 1 "$at: the name $name is already used"; done
  case "$dir" in "~/"*) dir="$HOME/${dir#"~/"}" ;; /*) ;; *) die 1 "$at: the directory must start with / or ~/" ;; esac
  [[ "$dir" =~ ^[A-Za-z0-9._/\<\>-]+$ ]] || die 1 "$at: the directory holds other characters than letters, digits, . _ - /"
  rest="${dir#*<n>}"
  case "$rest" in *"<n>"*) die 1 "$at: <n> appears more than once" ;; esac
  [ "$rest" = "$dir" ] || case "$rest" in */*) die 1 "$at: <n> must be in the directory's last component" ;; esac
  case "$id" in
    app) [ "${#f[@]}" -eq 3 ] || die 1 "$at: an app workspace has three fields"; project="" config="" ;;
    doppler-run)
      [ "${#f[@]}" -eq 5 ] || die 1 "$at: a doppler-run workspace has five fields, its Doppler project and config last"
      project="${f[3]}" config="${f[4]}"
      [[ "$project" =~ ^[A-Za-z0-9_-]+$ && "$config" =~ ^[A-Za-z0-9_-]+$ ]] \
        || die 1 "$at: the Doppler project and config are names of letters, digits, _ and -" ;;
    *) die 1 "$at: the identity is neither app nor doppler-run" ;;
  esac
  NAMES+=("$name"); DIRS+=("${dir%/}"); IDS+=("$id"); PROJECTS+=("$project"); CONFIGS+=("$config")
done < "$TABLE"
[ "${#NAMES[@]}" -gt 0 ] || die 1 "the workspaces table $TABLE lists no workspace"

usage() {
  {
    echo "Usage:"
    echo "  claude-agent <name> [options]       a workspace of the table"
    echo "  claude-agent <name> <n> [options]   a numbered workspace of the table"
    echo "  claude-agent [options]              the workspace the current directory is in"
    echo "Workspaces in $TABLE:"
    for i in "${!NAMES[@]}"; do echo "  ${NAMES[$i]}  ${DIRS[$i]}"; done
  } >&2
  exit 2
}

# matches <index> <path>: whether <path> is that workspace's directory or under it; sets MATCHED
# to the workspace's directory (its number filled in).
matches() {
  local d="${DIRS[$1]}" p="$2"
  if [[ "$d" != *"<n>"* ]]; then
    [ "$p" = "$d" ] || [ "${p#"$d"/}" != "$p" ] || return 1
    MATCHED="$d"; return 0
  fi
  local pre="${d%%<n>*}" suf="${d#*<n>}" comp num
  [ "${p#"$pre"}" != "$p" ] || return 1
  comp="${p#"$pre"}"; comp="${comp%%/*}"
  if [ -n "$suf" ]; then [ "${comp%"$suf"}" != "$comp" ] || return 1; fi
  num="${comp%"$suf"}"
  [[ "$num" =~ ^[1-9][0-9]*$ ]] || return 1
  MATCHED="$pre$num$suf"; return 0
}

# The workspace: named, or detected from the current directory
I="" DIR=""
first="${1:-}"
if [ -z "$first" ] || [ "${first#-}" != "$first" ]; then
  for here in "$PWD" "$(pwd -P)"; do
    for i in "${!NAMES[@]}"; do
      if matches "$i" "$here"; then I="$i"; DIR="$MATCHED"; break 2; fi
    done
  done
  [ -n "$I" ] || usage
else
  for i in "${!NAMES[@]}"; do [ "${NAMES[$i]}" = "$first" ] && I="$i"; done
  [ -n "$I" ] || usage
  shift
  if [[ "${DIRS[$I]}" == *"<n>"* ]]; then
    [[ "${1:-}" =~ ^[1-9][0-9]*$ ]] || die 2 "${NAMES[$I]} requires a workspace number."
    DIR="${DIRS[$I]/<n>/$1}"; shift
  else
    DIR="${DIRS[$I]}"
  fi
fi

[ -d "$DIR" ] || die 1 "workspace not found: $DIR"
command -v claude > /dev/null 2>&1 || die 1 "Claude Code not found."

# The stable copy: a clean work tree, and none of the workspaces
ROOT="$(git -C "$ID_DIR" rev-parse --show-toplevel 2> /dev/null)" \
  || die 1 "$SELF is not in a git work tree: run it from the stable copy of its repository"
changes="$(git -C "$ROOT" status --porcelain 2> /dev/null)" || die 1 "cannot read the status of $ROOT"
[ -z "$changes" ] || die 1 "the stable copy $ROOT has local changes: the launcher runs only from a clean copy"
for i in "${!NAMES[@]}"; do
  if matches "$i" "$ROOT" || matches "$i" "$(realpath "$ROOT")"; then
    die 1 "the stable copy $ROOT is a workspace (${NAMES[$i]}): run the launcher from a copy no agent works in"
  fi
done

# The identity, obtained before claude runs
case "${IDS[$I]}" in
  app)
    HELPER="$(realpath "$ID_DIR/github-app-token.sh")"
    [ -x "$ID_DIR/bin/gh" ] || die 1 "missing: $ID_DIR/bin/gh"
    helper="$(git -C "$DIR" config --local --get credential.https://github.com.helper 2> /dev/null)"
    [ "$helper" = "!bash $HELPER git-credential" ] \
      || die 1 "$DIR: git's credential helper is not this copy's; in $DIR, run: bash $HELPER setup"
    ( cd "$DIR" && bash "$HELPER" token ) > /dev/null \
      || die 1 "cannot obtain the GitHub App's token for $DIR; claude not launched"
    ;;
  doppler-run)
    command -v doppler > /dev/null 2>&1 || die 1 "Doppler not found."
    ;;
esac

# The SessionEnd budget, in milliseconds. SessionEnd hooks share a 1.5-second budget, and
# "Timeouts set on plugin-provided hooks don't raise the budget": the "timeout": 30 of the SessionEnd
# hook in ../hooks/hooks.json gives that hook 30 seconds, never the budget. Only this variable raises
# it ("set this environment variable in milliseconds to override the budget explicitly";
# https://code.claude.com/docs/en/hooks-reference#sessionend). It equals that timeout x 1000:
# claude-agent.test.sh reads hooks.json and fails when the two differ.
SESSIONEND_MS=30000

echo "Agent     : ${NAMES[$I]}" >&2
echo "Workspace : ${DIR##*/}" >&2
cd "$DIR" || die 1 "cannot enter $DIR"

case "${IDS[$I]}" in
  app)
    exec env -u GH_TOKEN -u GITHUB_TOKEN GIT_TERMINAL_PROMPT=0 CLAUDE_CODE_SESSIONEND_HOOKS_TIMEOUT_MS="$SESSIONEND_MS" \
      PATH="$ID_DIR/bin:$PATH" claude "$@" ;;
  doppler-run)
    exec env -u GH_TOKEN -u GITHUB_TOKEN GIT_TERMINAL_PROMPT=0 CLAUDE_CODE_SESSIONEND_HOOKS_TIMEOUT_MS="$SESSIONEND_MS" \
      doppler run --no-fallback --project "${PROJECTS[$I]}" --config "${CONFIGS[$I]}" -- claude "$@" ;;
esac
