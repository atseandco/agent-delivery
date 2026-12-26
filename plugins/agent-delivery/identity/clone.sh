# Sourced by claude-agent.sh (next.sh) and by skills/board/after-merge.sh: brings a clone back to an up-to-date default branch, and loses nothing.

# ignored_and_held <clone> <default branch> <temporary directory>: the files that the clone ignores and that the branch to be checked out
# holds, or whose place it takes: git would overwrite them in silence
ignored_and_held() {
  local ref tmp="$3"
  for ref in "refs/heads/$2" "refs/remotes/origin/$2"; do ! git -C "$1" rev-parse -q --verify "$ref" > /dev/null || git -C "$1" ls-tree -r -z --name-only --full-tree "$ref" || return 1; done | tr '\n\0' '\1\n' > "$tmp/held" || return 1
  git -C "$1" ls-files -z --others --ignored --exclude-standard | tr '\n\0' '\1\n' > "$tmp/ignored" || return 1
  awk 'NR == FNR { held[$0]; d = $0; while (sub("/[^/]*$", "", d)) dirs[d]; next }
    { hit = ($0 in held) || ($0 in dirs); d = $0; while (!hit && sub("/[^/]*$", "", d)) hit = d in held; if (hit) print }' "$tmp/held" "$tmp/ignored"
}

# to_default <clone> <default branch> <temporary directory> [<command>...]: fetches, through the command when one is given (the identity of the
# clone), then switches to the default branch and brings it forward. Fails, with ERR, and with nothing changed when ERR begins with "refused".
# The caller has checked that the work tree is clean and that no commit would be left behind.
to_default() {
  local clone="$1" default="$2" tmp="$3" hidden; shift 3
  said() { head -n 1 "$tmp/err" | tr -d '[:cntrl:]' | cut -c 1-200; }
  # From the clone: Doppler finds the token of a workspace by the directory that it is called from
  (cd "$clone" && "$@" git fetch -q --prune origin) 2> "$tmp/err" || { ERR="refused, nothing could be fetched: $(said)"; return 1; }
  hidden="$(ignored_and_held "$clone" "$default" "$tmp")" || { ERR="refused, whether $default holds a file that this clone ignores cannot be told"; return 1; }
  [ -z "$hidden" ] || { ERR="refused, $default holds files that this clone ignores and has: $(head -n 8 <<< "$hidden" | paste -sd ' ' -)"; return 1; }
  git -C "$clone" switch -q --no-overwrite-ignore "$default" 2> "$tmp/err" && git -C "$clone" merge -q --ff-only --no-overwrite-ignore "refs/remotes/origin/$default" 2> "$tmp/err" \
    || { ERR="stopped on $(git -C "$clone" symbolic-ref -q --short HEAD || echo HEAD): $(said)"; return 1; }
}
