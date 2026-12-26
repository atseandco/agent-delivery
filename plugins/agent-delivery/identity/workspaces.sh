#!/usr/bin/env bash
#
# The workspaces table of the workstation, read the same way by claude-agent.sh and
# claude-agent-update.sh, and by no-identity.sh, which source this file; it does nothing when run by itself. The caller
# defines ID_DIR, this directory, and `die <exit code> <message>`; the variables of the
# reading below (name, dir, id, line…) are the caller's too. The table is
# AGENT_DELIVERY_WORKSPACES, or else ${XDG_CONFIG_HOME:-~/.config}/agent-delivery/workspaces; its format
# is in workspaces.example.
[ "${BASH_SOURCE[0]}" != "$0" ] || { echo "workspaces.sh is sourced by claude-agent.sh, never run" >&2; exit 2; }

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
  case "$name" in next|dispatch|board|daily|after-merge) die 1 "$at: $name is a command of claude-agent, not a name for a workspace" ;; esac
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

# clones_of <index>: the directories of a workspace of the table that exist, in the order of their numbers
clones_of() {
  local d="${DIRS[$1]}" pre suf p n
  if [[ "$d" != *"<n>"* ]]; then [ ! -d "$d" ] || echo "$d"; return 0; fi
  pre="${d%%<n>*}" suf="${d#*<n>}"
  for p in "$pre"*"$suf"; do
    n="${p#"$pre"}"; n="${n%"$suf"}"
    if [ -d "$p" ] && [[ "$n" =~ ^[1-9][0-9]*$ ]]; then echo "$n $p"; fi
  done | sort -n | cut -d ' ' -f 2-
}

# refuse_workspace_copy <root>: dies when the copy the caller runs from is one of the workspaces
refuse_workspace_copy() {
  local i
  for i in "${!NAMES[@]}"; do
    if matches "$i" "$1" || matches "$i" "$(realpath "$1")"; then
      die 1 "the stable copy $1 is a workspace (${NAMES[$i]}): run the launcher from a copy no agent works in"
    fi
  done
}
