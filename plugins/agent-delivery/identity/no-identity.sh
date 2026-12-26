# Sourced by skills/board/board.sh and skills/board/after-merge.sh: what to type when `gh` has no login. A computer where agents work keeps
# none of the maintainer's (ADR-ORG-008), so that these commands run through claude-agent.sh, with the identity of a workspace.

# identity_command <command of claude-agent> <directory> [<argument>...]: the command to type for the workspace that the directory is in;
# "<workspace>" stands for its name when the table of this computer cannot be read or does not hold it
identity_command() {
  local command="$1" asked="$2" where found; shift 2
  where="$(realpath "${BASH_SOURCE[0]}")"
  found="$(   # the table's reading has variables of its own, `name` and `dir` among them
    ID_DIR="${where%/*}"; die() { exit 1; }
    . "$ID_DIR/workspaces.sh" 2> /dev/null || exit 1
    for i in "${!NAMES[@]}"; do
      for at in "$asked" "$(cd "$asked" && pwd -P)"; do
        matches "$i" "$at" || continue
        n=""; if [[ "${DIRS[$i]}" == *"<n>"* ]]; then n="${MATCHED#"${DIRS[$i]%%<n>*}"}"; n="${n%"${DIRS[$i]#*<n>}"}"; fi
        echo "${NAMES[$i]}${n:+ $n}"; exit 0
      done
    done
    exit 1
  )" || found="<workspace>"
  printf 'claude-agent %s %s' "$command" "$found"
  if [ $# -gt 0 ]; then printf ' %q' "$@"; fi
  echo
}
