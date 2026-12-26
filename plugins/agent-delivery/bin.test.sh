#!/usr/bin/env bash
# Tests the commands of plugins/agent-delivery/bin, which Claude Code puts on the Bash tool's PATH
# while the plugin is enabled (https://code.claude.com/docs/en/plugins/components#executables).
# Each one is called by name, through a symlink, from a work tree outside the plugin. Beside the
# symlinks, a decoy skills/ is what a command would reach if it resolved its root from the symlink.
# This suite stays out of bin/, where it would be a command of every product.
#
#   bash plugins/agent-delivery/bin.test.sh   # from the repository root
set -u
BIN="$(cd "$(dirname "$(realpath "$0")")/bin" && pwd)"
W="$(mktemp -d)"; trap 'rm -rf "$W"' EXIT
pass=0; fail=0
expect() { if [ "$2" = "$3" ]; then echo "PASS $1"; pass=$((pass+1)); else printf 'FAIL %s\n  expected: %q\n  got:      %q\n' "$1" "$2" "$3"; fail=$((fail+1)); fi; }
# Runs a command of <dir>/bin by its name, from the product's work tree; its exit code ends the output.
run() { # <dir> <command> [<argument>...]
  local dir="$1"; shift
  ( cd "$W/product" && env -u CLAUDE_PROJECT_DIR -u AGENT_PROFILE PATH="$dir/bin:$PATH" "$@" 2>&1; echo "exit $?" )
}
# A script that shows its process and its arguments, one per line, then exits with 42.
stub() { # <file> <label>
  mkdir -p "$(dirname "$1")"
  printf '#!/usr/bin/env bash\necho "%s $$"\nprintf "<%%s>\\n" "$@"\nexit 42\n' "$2" > "$1"
  chmod +x "$1"
}

git init -q "$W/product"
mkdir -p "$W/links/bin" "$W/copy-links/bin" "$W/copy/bin"

check() { # <command> <script> <its error> [<its skill> [<exit code>]]
  local cmd="$1" script="$2" usage="$3" skill="${4:-fix-issue}" code="${5:-2}" got pid
  # 1. The plugin's own script, reached through a symlink
  ln -s "$BIN/$cmd" "$W/links/bin/$cmd"
  stub "$W/links/skills/$skill/$script" decoy
  expect "$cmd: no argument, $script's error and exit code" "$usage"$'\n'"exit $code" "$(run "$W/links" "$cmd")"

  # 2. A copy of the command in a plugin whose script shows what it receives
  cp "$BIN/$cmd" "$W/copy/bin/$cmd" 2> /dev/null
  stub "$W/copy/skills/$skill/$script" "$script"
  ln -s "$W/copy/bin/$cmd" "$W/copy-links/bin/$cmd"
  stub "$W/copy-links/skills/$skill/$script" decoy
  got="$(run "$W/copy-links" "$cmd" 'two words' '' '*' '--flag=$HOME' $'two\nlines' 'a\b"c')"
  expect "$cmd: arguments and exit code unchanged" \
    $'<two words>\n<>\n<*>\n<--flag=$HOME>\n<two\nlines>\n<a\\b"c>\nexit 42' "$(tail -n +2 <<<"$got")"
  expect "$cmd: the script beside the real command, not beside the symlink" "$script" "$(head -n 1 <<<"$got" | cut -d' ' -f1)"

  # 3. exec: the script takes the place of the command's process
  got="$(run "$W/copy-links" bash -c 'echo "$$"; exec "$0"' "$cmd")"
  pid="$(head -n 1 <<<"$got")"
  expect "$cmd: replaced by its script (exec)" "$script $pid" "$(sed -n 2p <<<"$got")"
}

check agent-delivery-review review.sh \
  'review.sh: usage: review.sh scan|guard|compare|mark|check|repeat|ids|obligations|pending|idsfile|noids|decide|targeted|settle|version|second|codex|ask|validate ...'
check agent-delivery-profile profile.sh \
  'profile: usage: profile.sh check | files | get <key> | patterns | verify [<ref>] | regex <glob>...'
check agent-delivery-withheld withheld.sh \
  'withheld: usage: withheld.sh add <file.json> [<list> <n>] | list [--all] | check [--public] <file> | commits <base> <tip> | any | visibility'
check agent-delivery-areas issue-areas.sh \
  'issue-areas: usage: issue-areas.sh check <breakdown | issues.json>... | conflicts [--json] <breakdown | issues.json>...'
check agent-delivery-report run-report.sh \
  'run-report: usage: run-report.sh fetch --since <YYYY-MM-DD> [--until <YYYY-MM-DD>] --out <file> | report [--json] <file>'
check agent-delivery-tokens run-tokens.sh \
  'run-tokens: usage: run-tokens.sh [--json] [--from <epoch>] [--to <epoch>] [--top <n>] <session id | transcript.jsonl>'
# The board needs no argument: here it finds a work tree without a profile.
check agent-delivery-board board.sh "profile: no profile at $(cd "$W/product" && git rev-parse --show-toplevel)/.claude/agent-profile.json" board 3
check agent-delivery-after-merge after-merge.sh \
  'after-merge: usage: after-merge.sh [--post] [--time "<minutes | ~minutes | HH:MM-HH:MM> <kind>[: <what>]"]... [--issue <n>] <pull request> [<checkout>]' board
check agent-delivery-daily daily.sh "profile: no profile at $(cd "$W/product" && git rev-parse --show-toplevel)/.claude/agent-profile.json" board 3

echo "== $pass passed, $fail failed"
[ "$fail" -eq 0 ]
