#!/usr/bin/env bash
#
# Brings every clone of a product, and the stable copy this file is in, to the commit of the tooling
# that the product pins (atseandco/agent-delivery#37). Run by the maintainer from the stable copy, once the
# pull request that moves the pin is merged:
#
#   claude-agent-update.sh <name>     a name of the workspaces table, as for claude-agent.sh
#
# The commit is never typed: it is the marketplace's `ref` in the .claude/settings.json that the
# product's main holds on GitHub. The marketplace's and the plugin's names come from this copy.
#
# Each clone of the table that exists, in the order of its number; the first check that fails stops
# that clone, not the others:
#   1. it is on main;
#   2. no Claude Code session is open in it (see open_sessions, below);
#   3. its work tree is clean. One case is repaired: .claude/settings.json is the only file changed, not
#      staged, and says the same as the committed file, compared as JSON, but for the marketplace's ref.
#      `claude plugin marketplace add` leaves it so when it is run before the pin is merged. The
#      difference is shown, then the file restored. Anything else is left alone, and named;
#   4. git pull --ff-only, after which its settings hold the pinned commit;
#   5. claude plugin marketplace add <repository>#<commit>, then claude plugin update, both at project scope.
#      Skipped when the clone and the marketplace record are already at that commit;
#   6. the commit that installed_plugins.json records for the clone is that one; the work tree is clean.
# Then the stable copy, when every clone is OK: detached on the same commit, which must be on its
# origin's main. It stays where it is while it has a local change or a commit of its own.
#
# It prints, for each clone and for the stable copy, one line: OK with the commit and the version, or
# STOP with the reason and what to do. It reads no secret and asks for none: git and claude run without
# GH_TOKEN nor GITHUB_TOKEN and never prompt; a private repository is reached through the credential
# helper of its own clone.
#
# Exit: 0 all are up to date; 1 one of them is not, or the command could not start; 2 usage.

set -uo pipefail

die() { local code="$1"; shift; echo "claude-agent-update: $*" >&2; exit "$code"; }

SETTINGS=.claude/settings.json
CHANGED=0       # whether this run changed anything
STOPPED=""      # the clones that stopped
ERR=""          # why the last check failed
REPO="" REF=""  # the pin

short() { echo "${1:0:7}"; }

# one_line <text>: its last lines as one, without the user and password of a URL
one_line() { printf '%s\n' "$1" | sed -E 's#://[^/@[:space:]]*@#://#g' | grep -v '^[[:space:]]*$' | tail -n 4 | tr -s '[:space:]' ' ' | cut -c 1-400 | sed 's/ $//'; }

say_ok() { printf 'OK    %s: %s %s, %s\n' "$1" "$(short "$2")" "$3" "$4"; }

# say_stop <name> <reason> <what to do>
say_stop() { printf 'STOP  %s: %s. To do: %s\n' "$1" "$2" "$3"; }

changed_files() { git -C "$1" status --porcelain --untracked-files=normal; }
names_of() { printf '%s\n' "$1" | cut -c 4- | head -n 8 | paste -sd ' ' -; }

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

# read_pin <clone>: sets REPO and REF to what main holds on GitHub, read through that clone, whose
# branches, remote ones included, do not move. REF is empty when main pins nothing. Fails, with ERR, when
# main cannot be read.
read_pin() {
  local out sha
  REPO="" REF=""
  out="$(git -C "$1" ls-remote origin refs/heads/main 2>&1)" || { ERR="$(one_line "$out")"; return 1; }
  sha="$(awk '$2 == "refs/heads/main" { print $1 }' <<<"$out")"
  [ -n "$sha" ] || { ERR="origin has no branch main"; return 1; }
  if ! git -C "$1" cat-file -e "$sha^{commit}" 2> /dev/null; then
    out="$(git -C "$1" fetch -q --no-tags --no-write-fetch-head --refmap= origin refs/heads/main 2>&1)" \
      && git -C "$1" cat-file -e "$sha^{commit}" 2> /dev/null || { ERR="$(one_line "$out")"; return 1; }
  fi
  out="$(git -C "$1" show "$sha:$SETTINGS" 2> /dev/null \
    | jq -r --arg m "$MARKET" '.extraKnownMarketplaces[$m].source | select(.source == "github") | "\(.repo // "") \(.ref // "")"' 2> /dev/null)"
  REPO="${out%% *}" REF="${out#* }"
  return 0
}

# open_sessions <clone>: the process numbers of the Claude Code sessions open in it. Two sources, since
# neither is complete: the process table, for a process of Claude Code whose working directory is the
# clone or under it, whatever its configuration directory; and `claude agents --json`, which prints the
# active sessions, interactive and background, of the current configuration directory. Neither sees what
# CANNOT_TELL says. The files that a run leaves in .claude/logs/runs are not read: they stay after its
# session. Fails, with ERR, when one of them cannot be read.
CANNOT_TELL="cannot tell a session of another user, container or computer, nor one started in another directory that works in the clone"
open_sessions() {
  local here p cwd exe args found="" out
  here="$(cd "$1" && pwd -P)" || { ERR="cannot enter $1"; return 1; }
  [ -r /proc/self/comm ] || { ERR="no process table in /proc"; return 1; }
  while read -r p cwd; do
    [ "$cwd" = "$here" ] || [ "${cwd#"$here"/}" != "$cwd" ] || continue
    exe="$(readlink "$p/exe" 2> /dev/null)"
    mapfile -d '' -t args 2> /dev/null < "$p/cmdline" || args=()
    if [ "$(cat "$p/comm" 2> /dev/null)" = claude ] || [ "${exe##*/}" = claude ] || [[ "$exe" == */claude/versions/* ]] \
      || [[ "${args[0]:-}" =~ (^|/)claude$ ]] || [[ "${args[0]:-}" =~ (^|/)(node|bun)$ && "${args[1]:-}" =~ (/claude$|/claude-code/) ]]; then
      found="$found ${p#/proc/}"
    fi
  done < <(find /proc -mindepth 2 -maxdepth 2 -path '/proc/[0-9]*/cwd' -printf '%h %l\n' 2> /dev/null)
  out="$(claude agents --json < /dev/null 2> /dev/null)" \
    && out="$(jq -r --arg a "$1" --arg b "$here" '.[] | select(.cwd as $c | [$a, $b] | any(. as $d | $c == $d or ($c // "" | startswith($d + "/")))) | .pid // "unknown"' <<<"$out" 2> /dev/null)" \
    || { ERR="\`claude agents --json\` failed"; return 1; }
  # shellcheck disable=SC2086
  SESSIONS="$(printf '%s\n' $found $out | sort -un | paste -sd ' ' -)"
}

# other_changes <clone>: nothing when the settings say the same as the committed ones, but for the
# marketplace's ref; otherwise what differs, by the names of its keys, never their values
other_changes() {
  local why
  [ -z "$(git -C "$1" diff --summary -- "$SETTINGS")" ] || { echo "the file's mode or type"; return; }
  why="$(jq -rn --arg m "$MARKET" --slurpfile a <(git -C "$1" show "HEAD:$SETTINGS") --slurpfile b "$1/$SETTINGS" '
    ["extraKnownMarketplaces", $m, "source", "ref"] as $ref
    | def ref: try getpath($ref) catch null;
      def leaves: [paths((type | IN("object", "array") | not) or length == 0)];
      def at($p): try [getpath($p)] catch [];
      if ($a | length) != 1 or ($b | length) != 1 then "not one JSON document"
      elif ($a[0] | ref | type) != "string" or ($b[0] | ref | type) != "string" then "the ref added or removed"
      elif ($a[0] | delpaths([$ref])) == ($b[0] | delpaths([$ref])) then empty
      else (($a[0] | leaves) + ($b[0] | leaves) | unique - [$ref]
        | map(select(. as $p | ($a[0] | at($p)) != ($b[0] | at($p))) | map(tostring) | join("."))
        | if length == 0 then "a key added or removed" else "the keys " + (.[:8] | join(", ")) end)
      end' 2> /dev/null)" || why="not valid JSON"
  [ -z "$why" ] || printf '%s\n' "$why" | tr -s '[:space:]' ' '
}

installed() {   # installed <clone> <field>: what Claude Code records of the plugin for that clone
  jq -r --arg id "$PLUGIN@$MARKET" --arg a "$1" --arg b "$(cd "$1" && pwd -P)" --arg f "$2" \
    '[.plugins[$id][]? | select(.scope == "project" and (.projectPath == $a or .projectPath == $b))][0][$f] // empty' \
    "$PLUGINS/installed_plugins.json" 2> /dev/null
}
recorded() { jq -r --arg m "$MARKET" '.[$m].source | "\(.repo)#\(.ref)"' "$PLUGINS/known_marketplaces.json" 2> /dev/null; }

in_clone() { ( cd "$1" && shift && "$@" ) < /dev/null 2>&1; }

# update_clone <directory>: the steps of the header; prints the clone's line, and fails when it stops
update_clone() {
  local d="$1" n="${1##*/}" branch changes why out before got did="already there"
  local again="then run this command again"
  stop() { say_stop "$n" "$1" "$2"; return 1; }

  [ "$(git -C "$d" rev-parse --show-toplevel 2> /dev/null)" = "$(cd "$d" && pwd -P)" ] \
    || { stop "it is not a git clone" "look at $d"; return 1; }
  branch="$(git -C "$d" symbolic-ref -q --short HEAD)" \
    || { stop "its HEAD is detached, not on main" "git -C $d switch main, $again"; return 1; }
  [ "$branch" = main ] || { stop "it is on the branch $branch, not main" "finish that work, git -C $d switch main, $again"; return 1; }

  SESSIONS=""
  open_sessions "$d" || { stop "whether a session is open cannot be told: $ERR" "repair that, $again"; return 1; }
  [ -z "$SESSIONS" ] || { stop "a Claude Code session is open in it (process $SESSIONS)" "let it end or close it, $again"; return 1; }

  changes="$(changed_files "$d")" || { stop "git status failed" "look at $d"; return 1; }
  if [ "$changes" = " M $SETTINGS" ]; then
    why="$(other_changes "$d")"
    [ -z "$why" ] || { stop "$SETTINGS has a change that is not only the marketplace's ref: $why" "commit it elsewhere or undo it, $again"; return 1; }
    echo "$n: $SETTINGS differs from the committed file only by the marketplace's ref and its layout. Restored; the difference was:"
    git -C "$d" diff --no-color --no-ext-diff --no-textconv -U0 -- "$SETTINGS" | sed 's/^/  /'
    git -C "$d" checkout -q -- "$SETTINGS" 2> /dev/null; CHANGED=1
    changes="$(changed_files "$d")"
  fi
  [ -z "$changes" ] || { stop "its work tree is not clean: $(names_of "$changes")" "commit these changes on a branch or undo them, $again"; return 1; }

  before="$(git -C "$d" rev-parse HEAD)"
  out="$(git -C "$d" pull -q --ff-only origin main 2>&1)" \
    || { stop "git pull --ff-only failed: $(one_line "$out")" "bring its main back in line with origin/main, $again"; return 1; }
  [ "$(git -C "$d" rev-parse HEAD)" = "$before" ] || { CHANGED=1; did="pulled"; }
  got="$(jq -r --arg m "$MARKET" '.extraKnownMarketplaces[$m].source.ref // "nothing"' "$d/$SETTINGS" 2> /dev/null)"
  [ "$got" = "$REF" ] || { stop "after the pull, its settings pin $(short "$got") and not $(short "$REF")" "see whether main moved meanwhile or holds local commits, $again"; return 1; }

  if [ "$(installed "$d" gitCommitSha)" != "$REF" ] || [ "$(recorded)" != "$REPO#$REF" ] || [ ! -d "$(installed "$d" installPath)" ]; then
    CHANGED=1; did="updated"
    out="$(in_clone "$d" claude plugin marketplace add "$REPO#$REF" --scope project)" \
      || { stop "claude plugin marketplace add failed: $(one_line "$out")" "repair that, $again"; return 1; }
    [ -n "$(installed "$d" gitCommitSha)" ] \
      || { stop "the plugin was never installed in it" "cd $d && claude plugin install $PLUGIN@$MARKET --scope project, $again"; return 1; }
    out="$(in_clone "$d" claude plugin update "$PLUGIN@$MARKET" --scope project)" \
      || { stop "claude plugin update failed: $(one_line "$out")" "repair that, $again"; return 1; }
    got="$(installed "$d" gitCommitSha)"
    [ "$got" = "$REF" ] || { stop "the commit installed is $(short "${got:-none}") and not $(short "$REF")" "read \`claude plugin list\` in $d, $again"; return 1; }
  fi
  changes="$(changed_files "$d")"
  [ -z "$changes" ] || { stop "its work tree is no longer clean after the update: $(names_of "$changes")" "look at git -C $d diff, undo it, $again"; return 1; }
  say_ok "$n" "$REF" "$(installed "$d" version)" "$did"
}

# update_stable: moves the copy this file is in; prints its line, and fails when it stays
update_stable() {
  local n="stable copy $ROOT" head changes out version stays again="then run this command again"
  head="$(git -C "$ROOT" rev-parse HEAD)"; stays="it stays on $(short "$head")"
  [ -z "$STOPPED" ] || { say_stop "$n" "$stays, since not every clone is OK:$STOPPED" "what is said above, $again"; return 1; }
  changes="$(changed_files "$ROOT")"
  [ -z "$changes" ] || { say_stop "$n" "$stays, since it has local changes: $(names_of "$changes")" "undo them, since nothing is changed there by hand, $again"; return 1; }
  if [ "$head" != "$REF" ] || git -C "$ROOT" symbolic-ref -q HEAD > /dev/null; then
    out="$(git -C "$ROOT" fetch -q origin 2>&1)" || { say_stop "$n" "$stays, since git fetch failed: $(one_line "$out")" "repair that, $again"; return 1; }
    git -C "$ROOT" merge-base --is-ancestor "$REF" refs/remotes/origin/main 2> /dev/null \
      || { say_stop "$n" "$stays, since $(short "$REF") is not a commit of its origin's main" "pin a commit of main in the product"; return 1; }
    git -C "$ROOT" merge-base --is-ancestor "$head" refs/remotes/origin/main 2> /dev/null \
      || { say_stop "$n" "$stays, which is a commit of its own, not one of its origin's main" "keep that commit elsewhere, git -C $ROOT checkout --detach origin/main, $again"; return 1; }
    out="$(git -C "$ROOT" checkout -q --detach "$REF" 2>&1)" || { say_stop "$n" "$stays, since git checkout failed: $(one_line "$out")" "repair that, $again"; return 1; }
    CHANGED=1; stays=""
  fi
  version="$(jq -r .version "$ROOT/$MANIFEST" 2> /dev/null)"
  say_ok "$n" "$REF" "$version" "$([ -z "$stays" ] && echo "moved from $(short "$head")" || echo "already there")"
  [ -f "$SELF" ] || echo "note  $(short "$REF") does not hold this command: move the stable copy by hand to have it again"
}

# other_products <index>: names the products of the table that pin another commit
other_products() {
  local i d repo="$REPO" ref="$REF"
  for i in "${!NAMES[@]}"; do
    [ "$i" != "$1" ] || continue
    d="$(clones_of "$i" | head -n 1)"
    [ -n "$d" ] || continue
    if ! read_pin "$d"; then echo "note  what ${NAMES[$i]} pins could not be read: $ERR"
    elif [ -n "$REF" ] && [ "$REPO#$REF" != "$repo#$ref" ]; then
      echo "note  ${NAMES[$i]} pins another commit, $(short "$REF"): Claude Code keeps one marketplace record for all the products of this computer, now on $(short "$ref"). Pin both to the same commit."
    fi
  done
  REPO="$repo" REF="$ref"
}

# The whole run is in this function, which exits: bash has read it to its end before the stable copy,
# and so this file, moves.
main() {
  SELF="$(realpath "$0")"; ID_DIR="${SELF%/*}"
  local i d product="${1:-}" index="" why="" todo="" clones=()
  . "$ID_DIR/workspaces.sh" || die 1 "missing: $ID_DIR/workspaces.sh"
  for i in "${!NAMES[@]}"; do [ "${NAMES[$i]}" != "$product" ] || index="$i"; done
  if [ "$#" -ne 1 ] || [ -z "$index" ]; then
    { echo "Usage: claude-agent-update <name>   brings every clone of <name>, and the stable copy, to the version it pins"
      echo "Names in $TABLE: ${NAMES[*]}"; } >&2
    exit 2
  fi
  for i in git jq claude; do command -v "$i" > /dev/null 2>&1 || die 1 "$i not found"; done
  ROOT="$(git -C "$ID_DIR" rev-parse --show-toplevel 2> /dev/null)" \
    || die 1 "$SELF is not in a git work tree: run it from the stable copy of its repository"
  refuse_workspace_copy "$ROOT"
  MANIFEST="$(realpath --relative-to="$ROOT" "$ID_DIR/..")/.claude-plugin/plugin.json"
  MARKET="$(jq -er .name "$ROOT/.claude-plugin/marketplace.json" 2> /dev/null)" && PLUGIN="$(jq -er .name "$ROOT/$MANIFEST" 2> /dev/null)" \
    || die 1 "cannot read the names of the marketplace and of the plugin in $ROOT"
  PLUGINS="${CLAUDE_CODE_PLUGIN_CACHE_DIR:-${CLAUDE_CONFIG_DIR:-$HOME/.claude}/plugins}"
  mapfile -t clones < <(clones_of "$index")
  [ "${#clones[@]}" -gt 0 ] || die 1 "no clone of $product on this computer: ${DIRS[$index]}"
  unset GH_TOKEN GITHUB_TOKEN; export GIT_TERMINAL_PROMPT=0

  # The pin, from the first clone that can read it
  for d in "${clones[@]}"; do why=""; read_pin "$d" && break; why="$ERR"; done
  if [ -n "$why" ]; then
    why="the main of $product cannot be read on GitHub: $why" todo="check the network, then run this command again"
  elif [ -z "$REF" ]; then
    why="the main of $product pins no commit of $MARKET" todo="pin one in its $SETTINGS, by a pull request"
  elif ! [[ "$REF" =~ ^[0-9a-f]{40}$ && "$REPO" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]]; then
    why="the main of $product pins \"$REF\", which is not a full commit SHA" todo="pin one in its $SETTINGS, by a pull request"
  fi
  if [ -n "$why" ]; then
    for d in "${clones[@]}"; do say_stop "${d##*/}" "$why" "$todo"; done
    say_stop "stable copy $ROOT" "it stays on $(short "$(git -C "$ROOT" rev-parse HEAD)"), since the pin is unknown" "$todo"
    exit 1
  fi

  echo "$product pins $REPO at $REF on GitHub's main."
  echo "Open sessions are read in the process table and from \`claude agents\`, which $CANNOT_TELL."
  for d in "${clones[@]}"; do update_clone "$d" || STOPPED="$STOPPED ${d##*/}"; done
  local rc=0
  update_stable || rc=1
  other_products "$index"
  [ "$rc" -ne 0 ] || [ "$CHANGED" -ne 0 ] || echo "Nothing to do: every clone and the stable copy were already on the commit that $product pins."
  exit "$rc"
}
main "$@"; exit
