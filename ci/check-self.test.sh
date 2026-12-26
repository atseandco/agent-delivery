#!/usr/bin/env bash
#
# Tests ci/check-self.sh (issue #64) on small repositories built under mktemp -d, whose pinned commit holds
# this repository's own profile.sh. Nothing reaches the network.
#
#   bash ci/check-self.test.sh   # from the repository root

set -uo pipefail
CHECK="$PWD/ci/check-self.sh"; SCRIPT="$PWD/plugins/agent-delivery/skills/fix-issue/profile.sh"
[ -f "$CHECK" ] && [ -f "$SCRIPT" ] || { echo "run it from the repository root" >&2; exit 2; }
W="$(mktemp -d)"; trap 'rm -rf "${W:?}"' EXIT
pass=0; fail=0
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
unset AGENT_PROFILE CLAUDE_PROJECT_DIR

world() { # a repository that conforms: its first commit is the release that it pins
  R="$W/r"; rm -rf "$R"; mkdir -p "$R/.claude" "$R/.github" "$R/docs" "$R/plugins/agent-delivery/skills/fix-issue" "$R/plugins/agent-delivery/.claude-plugin"
  git init -q -b main "$R"; cp "$SCRIPT" "$R/plugins/agent-delivery/skills/fix-issue/"
  echo '{"name": "agent-delivery", "version": "1.0.0"}' > "$R/plugins/agent-delivery/.claude-plugin/plugin.json"
  git -C "$R" add -A; git -C "$R" commit -qm release; PIN="$(git -C "$R" rev-parse HEAD)"
  echo '{"name": "agent-delivery", "version": "2.0.0"}' > "$R/plugins/agent-delivery/.claude-plugin/plugin.json"
  touch "$R/AGENTS.md" "$R/CLAUDE.md" "$R/docs/index.md" "$R/docs/issues.md"
  printf '## Verification\n## Review\n## Closing\n' > "$R/.github/pull_request_template.md"
  jq -n '{schema: "agent-profile/1", repository: "o/r", logins: {agent: "a", maintainer: "m"}, decisions_index: "docs/index.md",
    issues: {convention: "docs/issues.md", classification: "native-types", labels: []}, protected_paths: [{class: 6, patterns: [".claude/**"]}],
    verification: [{paths: ["**"], instructions: "CLAUDE.md"}],
    run_bounds: {attempts_per_issue: 1, main_moved_free_stops_per_issue: 1, minutes_per_run: 1, minutes_per_codex_review: 1}}' > "$R/.claude/agent-profile.json"
  jq -n --arg p "$PIN" '{statusLine: {type: "command", command: "\"${CLAUDE_CODE_PLUGIN_CACHE_DIR:-$HOME/.claude/plugins}\"/cache/atseandco-agents/agent-delivery/1.0.0/hooks/run-record.sh statusline"},
    extraKnownMarketplaces: {"atseandco-agents": {source: {source: "github", repo: "atseandco/agent-delivery", ref: $p}}}, enabledPlugins: {"agent-delivery@atseandco-agents": true}}' > "$R/.claude/settings.json"
}
edit() { jq "$2" "$R/.claude/$1" > "$W/x" && cp "$W/x" "$R/.claude/$1"; }
expect() { # <name> <exit> <words>
  local rc=0; (cd "$R" && bash "$CHECK") > "$W/out" 2>&1 || rc=$?
  if [ "$rc" = "$2" ] && grep -qF -- "$3" "$W/out"; then echo "PASS $1"; pass=$((pass + 1)); else echo "FAIL $1 (exit $rc, expected $2 and \"$3\")"; sed 's/^/  /' "$W/out"; fail=$((fail + 1)); fi
}

world; expect "a repository that conforms" 0 "version 1.0.0"
world; edit settings.json '.extraKnownMarketplaces[].source.ref = "main"'; expect "a branch in place of a commit" 1 "not a full commit SHA"
world; edit settings.json '.extraKnownMarketplaces[].source.ref = ("0" * 40)'; expect "a commit that cannot be read" 1 "cannot be read"
world; edit settings.json '.statusLine.command |= sub("1.0.0"; "2.0.0")'; expect "the status line of the version under change" 1 "statusLine"
world; edit settings.json '.enabledPlugins = {}'; expect "the plugin is not enabled" 1 "does not enable"
world; edit settings.json '.extraKnownMarketplaces[].source.repo = "o/other"'; expect "another repository" 1 "not the marketplace"
world; edit agent-profile.json 'del(.run_bounds)'; expect "a profile without its bounds" 1 "run_bounds: missing"
world; edit agent-profile.json '.new_key = 1'; expect "a key that the pinned version does not know" 1 "new_key: unknown key"
world; rm "$R/docs/index.md"; expect "a file that the profile names is missing" 1 "missing docs/index.md"
# The pinned script decides, whatever the one under change accepts
world; printf '#!/usr/bin/env bash\nexit 0\n' > "$R/plugins/agent-delivery/skills/fix-issue/profile.sh"; edit agent-profile.json '.new_key = 1'; expect "the script under change does not decide" 1 "new_key: unknown key"
world; rm "$R/.claude/settings.json"; expect "no settings" 2 "settings.json"

echo "== $pass passed, $fail failed"; [ "$fail" -eq 0 ]
