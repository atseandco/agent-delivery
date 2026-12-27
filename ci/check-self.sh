#!/usr/bin/env bash
#
# Checks that this repository uses its own tooling as a product does (issue #64, ADR-ORG-016):
#   - .claude/settings.json enables the plugin from this repository, at a full commit SHA that git can read;
#   - its status line is that of the version which this commit holds;
#   - .claude/agent-profile.json passes the `profile.sh check` and `profile.sh files` of that commit: the sessions
#     here run the pinned version, not the one under change, and a key that it does not know stops every run.
# Whether the pinned commit is a merged release is not checked: the settings are a protected path, that the maintainer reads.
#
#   bash ci/check-self.sh   # from the repository root
#
# The pinned commit is fetched from origin when the clone does not hold it. Every departure is said.
# Exit: 0 all hold; 1 one does not; 2 an unreadable input.

set -uo pipefail

die() { echo "check-self: $1" >&2; exit 2; }
command -v jq > /dev/null || die "jq is required"
ROOT="$(git rev-parse --show-toplevel 2> /dev/null)" || die "not inside a git work tree"
cd "$ROOT" || die "cannot enter $ROOT"
SETTINGS=.claude/settings.json PLUGIN=plugins/agent-delivery MARKET=atseandco-agents REPO=atseandco/agent-delivery
jq -e . "$SETTINGS" > /dev/null 2>&1 || die "not readable as JSON: $SETTINGS"

failed=0
fail() { echo "FAIL $1"; failed=1; }

[ "$(jq -r --arg m "$MARKET" '.extraKnownMarketplaces[$m].source | "\(.source) \(.repo)"' "$SETTINGS")" = "github $REPO" ] || fail "$SETTINGS: not the marketplace $MARKET of $REPO"
[ "$(jq -r --arg m "$MARKET" '.enabledPlugins["agent-delivery@" + $m] // false' "$SETTINGS")" = true ] || fail "$SETTINGS: enabledPlugins does not enable agent-delivery@$MARKET"

ref="$(jq -r --arg m "$MARKET" '.extraKnownMarketplaces[$m].source.ref // ""' "$SETTINGS")"
if ! [[ "$ref" =~ ^[0-9a-f]{40}$ ]]; then fail "$SETTINGS: ref is not a full commit SHA: ${ref:-absent}"; exit 1; fi
git cat-file -e "$ref^{commit}" 2> /dev/null || git fetch -q --depth=1 origin "$ref" 2> /dev/null
version="$(git show "$ref:$PLUGIN/.claude-plugin/plugin.json" 2> /dev/null | jq -r '.version // empty' 2> /dev/null)"
[ -n "$version" ] || { fail "$SETTINGS: the pinned commit $ref cannot be read, or holds no plugin"; exit 1; }

expected="\"\${CLAUDE_CODE_PLUGIN_CACHE_DIR:-\$HOME/.claude/plugins}\"/cache/$MARKET/agent-delivery/$version/hooks/run-record.sh statusline"
[ "$(jq -r '.statusLine.command // ""' "$SETTINGS")" = "$expected" ] || fail "$SETTINGS: statusLine is not that of the pinned version, $version"

tmp="$(mktemp -d)" || die "no temporary directory"; trap 'rm -rf "${tmp:?}"' EXIT
git show "$ref:$PLUGIN/skills/fix-issue/profile.sh" > "$tmp/profile.sh" 2> /dev/null || die "the pinned commit holds no profile.sh"
for what in check files; do
  said="$(AGENT_PROFILE="$ROOT/.claude/agent-profile.json" bash "$tmp/profile.sh" "$what" 2>&1)" || { echo "$said"; fail "profile.sh $what of version $version refuses this repository"; [ "$what" = files ] || break; }
done

[ "$failed" -eq 0 ] || exit 1
echo "check-self: pinned $ref, version $version, profile valid, files present"
