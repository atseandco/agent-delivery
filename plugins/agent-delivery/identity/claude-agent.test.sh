#!/usr/bin/env bash
# Tests the agent-delivery plugin's identity/claude-agent.sh (atseandco/agent-delivery#3): the launcher
# of agent sessions, run from a stable copy of this repository, reading a workspaces table local to
# the workstation. A temporary stable copy (the launcher, a fake identity helper and a fake gh), a
# fake claude, a fake doppler and temporary workspaces live under mktemp -d; nothing reaches GitHub,
# Doppler or Claude.
#
#   bash plugins/agent-delivery/identity/claude-agent.test.sh   # from the repository root
set -u
ID_DIR="$(cd "$(dirname "$(realpath "$0")")" && pwd)"
LAUNCHER_SRC="$ID_DIR/claude-agent.sh"
W="$(mktemp -d)"; W="$(realpath "$W")"; trap 'rm -rf "$W"' EXIT
pass=0; fail=0
expect() { if [ "$2" = "$3" ]; then echo "PASS $1 (exit $3)"; pass=$((pass+1)); else echo "FAIL $1 (expected $2, got $3)"; fail=$((fail+1)); fi; }
ok() { if eval "$2"; then echo "PASS $1"; pass=$((pass+1)); else echo "FAIL $1"; fail=$((fail+1)); fi; }

export HOME="$W/home" GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
unset CLAUDE_CODE_SESSIONEND_HOOKS_TIMEOUT_MS   # claude must get it from the launcher alone

# The stable copy: the launcher under test, a fake identity helper (`token` logs its work tree and
# fails when asked to) and a fake gh, committed, so that its status is clean.
S="$W/home/workspace/tools/agent-delivery"; SID="$S/plugins/agent-delivery/identity"
mkdir -p "$SID/bin"; git init -q -b main "$S"
cp "$LAUNCHER_SRC" "$ID_DIR/workspaces.sh" "$SID/" 2> /dev/null
cat > "$SID/github-app-token.sh" <<EOF
#!/usr/bin/env bash
echo "\$1 \$(git rev-parse --show-toplevel)" >> "$W/helper.calls"
[ ! -e "$W/token-fails" ] || { echo "github-app-token: GitHub refused the installation token: HTTP 500" >&2; exit 1; }
[ "\$1" = token ] && echo "ghs_fake_token"
EOF
printf '#!/usr/bin/env bash\necho fake-gh\n' > "$SID/bin/gh"
chmod +x "$SID"/*.sh "$SID/bin/gh" 2> /dev/null
git -C "$S" add -A && git -C "$S" commit -q -m stable
LAUNCHER="$SID/claude-agent.sh"
HELPER="$(realpath "$SID/github-app-token.sh")"

# Fake claude (logs where it runs, its arguments and the identity it was given) and fake doppler
# (logs its arguments, fails when asked to, else runs the command after `--`).
mkdir -p "$W/bin"
cat > "$W/bin/claude" <<EOF
#!/usr/bin/env bash
{ echo "pwd=\$PWD"; echo "args=\$*"; echo "GH_TOKEN=\${GH_TOKEN-unset}"; echo "GITHUB_TOKEN=\${GITHUB_TOKEN-unset}"
  echo "GIT_TERMINAL_PROMPT=\${GIT_TERMINAL_PROMPT-unset}"; echo "PATH1=\${PATH%%:*}"
  echo "SESSIONEND_MS=\${CLAUDE_CODE_SESSIONEND_HOOKS_TIMEOUT_MS-unset}"; } > "$W/claude.run"
EOF
cat > "$W/bin/doppler" <<EOF
#!/usr/bin/env bash
echo "\$*" >> "$W/doppler.calls"
[ ! -e "$W/doppler-fails" ] || { echo "Doppler Error: Unable to fetch secrets" >&2; exit 1; }
while [ \$# -gt 0 ] && [ "\$1" != -- ]; do shift; done; shift
exec "\$@"
EOF
chmod +x "$W/bin/claude" "$W/bin/doppler"
export PATH="$W/bin:$PATH"

# Workspaces: two with an App identity (their git helper is the stable copy's), one through doppler run
ws_app() { git init -q -b main "$1"; git -C "$1" config --local credential.https://github.com.helper "!bash $HELPER git-credential"; }
TOOL="$W/home/workspace/tools/agent-delivery-dv1"; CP1="$W/home/workspace/products/cloud-platform-dv1"
SB2="$W/home/workspace/products/saas-btp-dv2"
ws_app "$TOOL"; ws_app "$CP1"; git init -q -b main "$SB2"; mkdir -p "$CP1/infra/modules"

TABLE="$W/workspaces"
good_table() {
  cat > "$TABLE" <<'EOF'
# test table
tooling         ~/workspace/tools/agent-delivery-dv1         app

cloud-platform  ~/workspace/products/cloud-platform-dv<n>    app
saas-btp        ~/workspace/products/saas-btp-dv<n>          doppler-run  claude-code-bot  prd
EOF
}
good_table
export AGENT_DELIVERY_WORKSPACES="$TABLE"

# run <dir> <args...>: runs the launcher from <dir> with a GH_TOKEN and a GITHUB_TOKEN to drop
run() {
  local d="$1"; shift; local rc=0
  rm -f "$W/claude.run" "$W/doppler.calls" "$W/helper.calls"
  ( cd "$d" && GH_TOKEN=maintainers GITHUB_TOKEN=maintainers bash "$LAUNCHER" "$@" ) > "$W/out" 2> "$W/err" || rc=$?
  echo "$rc"
}
ran() { [ -f "$W/claude.run" ] && grep -qxF -- "$1" "$W/claude.run"; }
not_ran() { [ ! -e "$W/claude.run" ]; }

# The SessionEnd budget the launcher must give claude, in milliseconds: the plugin's SessionEnd hook
# timeout in hooks.json, in seconds, x 1000 (atseandco/agent-delivery#7). Claude Code does not let a
# plugin hook's timeout raise the 1.5-second SessionEnd budget; only
# CLAUDE_CODE_SESSIONEND_HOOKS_TIMEOUT_MS does (https://code.claude.com/docs/en/hooks-reference#sessionend).
HOOK_S="$(jq -r '[.hooks.SessionEnd[].hooks[] | select(.command | endswith("run-record.sh\" session-end")) | .timeout]
  | if length == 1 and (.[0] | type) == "number" then .[0] else empty end' "$ID_DIR/../hooks/hooks.json" 2> /dev/null)"
ok "hooks.json: one SessionEnd hook for run-record.sh session-end, with a timeout in seconds" '[[ "$HOOK_S" =~ ^[1-9][0-9]*$ ]]'
SESSIONEND_MS=$(( ${HOOK_S:-0} * 1000 ))

# 1. claude-agent tooling: an App workspace
expect "tooling" 0 "$(run "$W" tooling --resume abc)"
ok "tooling: claude runs in the workspace" 'ran "pwd=$TOOL"'
ok "tooling: the remaining arguments go to claude" 'ran "args=--resume abc"'
ok "tooling: gh comes from the stable copy's identity/bin" 'ran "PATH1=$SID/bin"'
ok "tooling: GH_TOKEN and GITHUB_TOKEN unset" 'ran "GH_TOKEN=unset" && ran "GITHUB_TOKEN=unset"'
ok "tooling: GIT_TERMINAL_PROMPT=0" 'ran "GIT_TERMINAL_PROMPT=0"'
ok "tooling: the SessionEnd budget is hooks.json's timeout, in ms" 'ran "SESSIONEND_MS=$SESSIONEND_MS"'
ok "tooling: the identity is obtained before the launch" 'grep -qxF "token $TOOL" "$W/helper.calls"'
ok "tooling: the token is never printed" '! grep -qF ghs_fake_token "$W/out" "$W/err"'

# 2. claude-agent cloud-platform <n>
expect "cloud-platform 1" 0 "$(run "$W" cloud-platform 1 -p hello)"
ok "cloud-platform 1: claude runs in cloud-platform-dv1" 'ran "pwd=$CP1"'
ok "cloud-platform 1: arguments after the number" 'ran "args=-p hello"'
ok "cloud-platform 1: gh from the stable copy" 'ran "PATH1=$SID/bin"'

# 3. claude-agent saas-btp <n>: doppler run, never its fallback snapshot
expect "saas-btp 2" 0 "$(run "$W" saas-btp 2 --model x)"
ok "saas-btp 2: claude runs in saas-btp-dv2" 'ran "pwd=$SB2"'
ok "saas-btp 2: doppler run --no-fallback with the table's project and config" \
  '[ "$(cat "$W/doppler.calls")" = "run --no-fallback --project claude-code-bot --config prd -- claude --model x" ]'
ok "saas-btp 2: GH_TOKEN and GITHUB_TOKEN unset, GIT_TERMINAL_PROMPT=0" 'ran "GH_TOKEN=unset" && ran "GITHUB_TOKEN=unset" && ran "GIT_TERMINAL_PROMPT=0"'
ok "saas-btp 2: the SessionEnd budget is hooks.json's timeout, in ms" 'ran "SESSIONEND_MS=$SESSIONEND_MS"'
ok "saas-btp 2: no App identity" '[ ! -e "$W/helper.calls" ] && ! ran "PATH1=$SID/bin"'

# 4. detection, from a workspace or one of its subdirectories
expect "detection from a subdirectory" 0 "$(run "$CP1/infra/modules" --model y)"
ok "detection: cloud-platform-dv1, the arguments to claude" 'ran "pwd=$CP1" && ran "args=--model y"'
expect "detection from the tooling workspace" 0 "$(run "$TOOL")"
ok "detection: tooling, no argument" 'ran "pwd=$TOOL" && ran "args="'
expect "detection from saas-btp-dv2" 0 "$(run "$SB2")"
ok "detection: saas-btp through doppler run --no-fallback" 'grep -qF "run --no-fallback --project claude-code-bot --config prd -- claude" "$W/doppler.calls"'
expect "detection outside every workspace" 2 "$(run "$W")"
ok "detection outside: usage, claude not run" 'grep -qF "Usage" "$W/err" && not_ran'

# 5. usage errors
expect "a numbered workspace without its number" 2 "$(run "$W" cloud-platform)"
ok "without its number: said" 'grep -qF "requires a workspace number" "$W/err"'
expect "a number that is not one" 2 "$(run "$W" cloud-platform 0)"
expect "an unknown workspace name" 2 "$(run "$W" nowhere)"
ok "usage errors: claude never run" 'not_ran'

# 6. a workspace that does not exist
expect "a missing workspace" 1 "$(run "$W" cloud-platform 9)"
ok "missing workspace: named, claude not run" 'grep -qF "workspace not found: $W/home/workspace/products/cloud-platform-dv9" "$W/err" && not_ran'

# 7. the table: missing, unreadable or incomplete, the faulty line named
expect "no table" 1 "$(AGENT_DELIVERY_WORKSPACES="$W/none" run "$W" tooling)"
ok "no table: named, claude not run" 'grep -qF "$W/none" "$W/err" && not_ran'
bad_line() { good_table; printf '%s\n' "$1" >> "$TABLE"; local rc; rc="$(run "$W" tooling)"; good_table; echo "$rc"; }
expect "an app line with a missing field" 1 "$(bad_line "lonely ~/workspace/x")"
ok "missing field: line 6 named" 'grep -qF "line 6" "$W/err" && not_ran'
expect "a doppler-run line without its config" 1 "$(bad_line "legacy ~/workspace/x doppler-run some-project")"
ok "doppler-run without config: line 6 named" 'grep -qF "line 6" "$W/err" && not_ran'
expect "an app line with extra fields" 1 "$(bad_line "extra ~/workspace/x app project config")"
expect "an unknown identity" 1 "$(bad_line "other ~/workspace/x ssh-key")"
ok "unknown identity: line 6 named" 'grep -qF "line 6" "$W/err" && not_ran'
expect "a relative directory" 1 "$(bad_line "rel workspace/x app")"
expect "a duplicate name" 1 "$(bad_line "tooling ~/workspace/x app")"
ok "duplicate name: line 6 named" 'grep -qF "line 6" "$W/err" && not_ran'
expect "a value shaped like a Doppler token" 1 "$(bad_line "leak ~/workspace/x doppler-run dp.st.prd.abcdef prd")"
ok "token-shaped value: refused without echoing it" 'grep -qF "line 6" "$W/err" && ! grep -qF "dp.st.prd.abcdef" "$W/err" && not_ran'
chmod 000 "$TABLE"
if [ -r "$TABLE" ]; then echo "SKIP an unreadable table (running as root)"; else
  expect "an unreadable table" 1 "$(run "$W" tooling)"; ok "unreadable table: claude not run" 'not_ran'; fi
chmod 600 "$TABLE"
expect "the repository's example table reads" 1 "$(AGENT_DELIVERY_WORKSPACES="$ID_DIR/workspaces.example" run "$W" example-tooling)"
ok "example table: valid, its workspace simply absent" 'grep -qF "workspace not found" "$W/err"'

# 8. the stable copy: no local change, and never one of the workspaces
touch "$S/stray"
expect "a stable copy with local changes" 1 "$(run "$W" tooling)"
ok "local changes: said, claude not run" 'grep -qF "local changes" "$W/err" && not_ran'
rm -f "$S/stray"
echo "# local edit" >> "$SID/github-app-token.sh"
expect "a stable copy with a modified file" 1 "$(run "$W" tooling)"
git -C "$S" checkout -q -- .
good_table; printf 'stable ~/workspace/tools/agent-delivery app\n' >> "$TABLE"
expect "a stable copy that is a workspace" 1 "$(run "$W" tooling)"
ok "copy is a workspace: said, claude not run" 'grep -qF "is a workspace" "$W/err" && not_ran'
good_table; printf 'stable ~/workspace/tools/agent-<n> app\n' >> "$TABLE"
ok "a numbered workspace that does not match the copy is no workspace" '[ "$(run "$W" tooling)" = 0 ]'
good_table

# 9. an App workspace whose git helper is not the stable copy's (the frozen copy's, say)
git -C "$CP1" config --local credential.https://github.com.helper "!bash $W/home/workspace/tools/saas-btp-main/.claude/identity/github-app-token.sh git-credential"
expect "a git helper from elsewhere" 1 "$(run "$W" cloud-platform 1)"
ok "helper elsewhere: names the setup to run, claude not run" 'grep -qF "$HELPER setup" "$W/err" && not_ran'
git -C "$CP1" config --local --unset credential.https://github.com.helper
expect "no git helper" 1 "$(run "$W" cloud-platform 1)"
git -C "$CP1" config --local credential.https://github.com.helper "!bash $HELPER git-credential"

# 10. no fallback: an identity that cannot be obtained stops the launch
touch "$W/token-fails"
rc="$(run "$W" tooling)"; ok "App token refused: exits non-zero" '[ "$rc" != 0 ]'
ok "App token refused: the helper's error shown, claude not run" 'grep -qF "HTTP 500" "$W/err" && not_ran'
rm -f "$W/token-fails"
touch "$W/doppler-fails"
rc="$(run "$W" saas-btp 2)"; ok "doppler fails: exits non-zero" '[ "$rc" != 0 ]'
ok "doppler fails: claude not run" 'not_ran'
rm -f "$W/doppler-fails"

# 11. missing commands
mkdir -p "$W/nobin"; for c in bash git realpath env cat grep sed; do ln -sf "$(command -v "$c")" "$W/nobin/$c"; done
rc=0; ( cd "$W" && PATH="$W/nobin" bash "$LAUNCHER" tooling ) > /dev/null 2> "$W/err" || rc=$?
expect "no claude" 1 "$rc"
ok "no claude: said" 'grep -qF "Claude Code not found" "$W/err"'
ln -sf "$W/bin/claude" "$W/nobin/claude"
rc=0; ( cd "$W" && PATH="$W/nobin" bash "$LAUNCHER" saas-btp 2 ) > /dev/null 2> "$W/err" || rc=$?
expect "no doppler for a doppler-run workspace" 1 "$rc"
ok "no doppler: said" 'grep -qF "Doppler not found" "$W/err"'

# 13. board, daily and after-merge, with the identity of the workspace (atseandco/agent-delivery#48)
mkdir -p "$S/plugins/agent-delivery/skills/board"
for c in board daily after-merge; do printf '#!/usr/bin/env bash\n{ echo "%s|$PWD|$*|${GH_TOKEN-unset}|${PATH%%%%:*}"; } > "%s"\nexit 6\n' "$c" "$W/script.run" > "$S/plugins/agent-delivery/skills/board/$c.sh"; done
git -C "$S" add -A && git -C "$S" commit -q -m board
as() { rm -f "$W/script.run"; run "$@"; }
expect "daily: the script's exit code" 6 "$(as "$W" daily cloud-platform 1)"
expect "daily: in the workspace, with its gh" "daily|$CP1||unset|$SID/bin" "$(cat "$W/script.run")"
expect "after-merge: its arguments" 6 "$(as "$W" after-merge tooling --post --time "1 merge" 8)"
expect "after-merge: passed on" "after-merge|$TOOL|--post --time 1 merge 8|unset|$SID/bin" "$(cat "$W/script.run")"
expect "board: from inside a workspace, without its name" 6 "$(as "$CP1/infra" board item 5)"
expect "board: that workspace" "board|$CP1|item 5|unset|$SID/bin" "$(cat "$W/script.run")"
expect "board: through doppler" 6 "$(as "$SB2" board)"
ok "board: through doppler run --no-fallback" 'grep -qF "run --no-fallback --project claude-code-bot --config prd -- bash" "$W/doppler.calls"'
expect "daily: neither a name nor a workspace" 2 "$(as "$W" daily)"
touch "$W/token-fails"; expect "daily: no identity can be obtained" 1 "$(as "$W" daily tooling)"; ok "daily: nothing is run then" '[ ! -e "$W/script.run" ]'; rm "$W/token-fails"
ok "claude is never run by them" 'not_ran'
expect "a workspace named as a command" 1 "$(bad_line "next ~/workspace/x app")"
ok "a workspace named as a command: line 6 named" 'grep -qF "line 6" "$W/err"'

# 12. the launcher's own file
ok "the launcher holds no path to saas-btp-main" '[ -f "$LAUNCHER_SRC" ] && ! grep -qF "saas-btp-main" "$LAUNCHER_SRC"'
ok "the launcher is executable" '[ -x "$LAUNCHER_SRC" ]'

echo "== $pass passed, $fail failed"
[ "$fail" -eq 0 ]
