#!/usr/bin/env bash
# Tests the agent-delivery plugin's identity/claude-agent-update.sh (atseandco/agent-delivery#37): the
# command that brings every clone of a product, and the stable copy of the launcher, to the commit the
# product pins. Local bare repositories stand in for GitHub, and a stub for `claude`; everything lives
# under mktemp -d. Nothing reaches GitHub or Claude, and no real session or setting is read, but for
# the process table, in which only the directories of this test are looked for.
#
# The stub does what Claude Code 2.1.358 was observed to do: `marketplace add` with the ref already
# recorded changes nothing; with another one, it moves the record that all clones share and, when the
# project's settings hold another ref, rewrites them with the new one and `enabledPlugins` moved up;
# `update` installs, for the current directory, the commit of the shared record.
#
#   bash plugins/agent-delivery/identity/claude-agent-update.test.sh   # from the repository root
set -u
ID_DIR="$(cd "$(dirname "$(realpath "$0")")" && pwd)"
W="$(mktemp -d)" || exit 1; W="$(realpath "$W")"
SESSION_PID=""
trap '[ -z "$SESSION_PID" ] || kill "$SESSION_PID" 2> /dev/null; rm -rf "${W:?}"' EXIT
pass=0; fail=0
expect() {
  if [ "$2" = "$3" ]; then echo "PASS $1 (exit $3)"; pass=$((pass+1)); return; fi
  echo "FAIL $1 (expected $2, got $3)"; fail=$((fail+1)); sed 's/^/  | /' "$W/out" "$W/err"
}
ok() { if eval "$2"; then echo "PASS $1"; pass=$((pass+1)); else echo "FAIL $1"; fail=$((fail+1)); fi; }

export HOME="$W/home" GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
unset CLAUDE_CONFIG_DIR CLAUDE_CODE_PLUGIN_CACHE_DIR XDG_CONFIG_HOME
mkdir -p "$W/bin"
PLUGINS="$HOME/.claude/plugins"; P="$HOME/workspace/products"; S="$HOME/workspace/tools/stable"
CMD="$S/plugins/agent-delivery/identity/claude-agent-update.sh"

# The stub for claude. It logs each call with its directory; a file $W/fault.<name> makes it misbehave.
{ printf '#!/usr/bin/env bash\nW=%q PLUGINS=%q\n' "$W" "$PLUGINS"; cat <<'STUB'
[ "${GH_TOKEN-unset}${GITHUB_TOKEN-unset}" = unsetunset ] || echo "a token reached claude" >> "$W/leaks"
here="$(pwd -P)"; name="${here##*/}"
if [ "$*" = "agents --json" ]; then
  [ ! -e "$W/fault.agents" ] || { echo "agents: not available" >&2; exit 1; }
  cat "$W/agents.json"; exit 0
fi
echo "$name $*" >> "$W/calls"
known="$PLUGINS/known_marketplaces.json"; inst="$PLUGINS/installed_plugins.json"; s=.claude/settings.json
case "$1 $2 $3" in
  "plugin marketplace add")
    [ ! -e "$W/fault.add.$name" ] || { echo "Failed to clone https://someone:hunter2@github.com/acme/tooling" >&2; exit 1; }
    [ "$5 $6" = "--scope project" ] || exit 9
    ref="${4#*#}"; repo="${4%%#*}"
    jq --arg r "$ref" --arg repo "$repo" '."acme-agents" = {source: {source: "github", repo: $repo, ref: $r}}' "$known" > "$known.n" && mv "$known.n" "$known"
    if [ "$(jq -r '.extraKnownMarketplaces."acme-agents".source.ref' "$s")" != "$ref" ]; then
      jq --arg r "$ref" '{model, statusLine, enabledPlugins} + . | .extraKnownMarketplaces."acme-agents".source.ref = $r' "$s" > "$s.n" && mv "$s.n" "$s"
    fi
    [ ! -e "$W/fault.stray.$name" ] || touch stray
    ;;
  "plugin update agent-delivery@acme-agents")
    [ ! -e "$W/fault.update.$name" ] || { echo "Failed to update plugin" >&2; exit 1; }
    [ "$4 $5" = "--scope project" ] || exit 9
    jq -e --arg d "$here" '.plugins."agent-delivery@acme-agents" | any(.projectPath == $d)' "$inst" > /dev/null \
      || { echo 'Plugin "agent-delivery" is not installed' >&2; exit 1; }
    ref="$(jq -r '."acme-agents".source.ref' "$known")"
    [ ! -e "$W/fault.other.$name" ] || ref="$(cat "$W/fault.other.$name")"
    v="$(git -C "$W/tooling" show "$ref:plugins/agent-delivery/.claude-plugin/plugin.json" | jq -r .version)"
    mkdir -p "$PLUGINS/cache/$v"
    jq --arg d "$here" --arg r "$ref" --arg v "$v" --arg p "$PLUGINS/cache/$v" \
      '(.plugins."agent-delivery@acme-agents"[] | select(.projectPath == $d)) |= (.gitCommitSha = $r | .version = $v | .installPath = $p)' \
      "$inst" > "$inst.n" && mv "$inst.n" "$inst"
    ;;
  *) echo "unexpected: $*" >&2; exit 9 ;;
esac
STUB
} > "$W/bin/claude"
chmod +x "$W/bin/claude"
export PATH="$W/bin:$PATH"

# The tooling's repository, with the scripts under test: V1 (1.0.0), V2 (1.1.0), then V3 (1.2.0), where
# the command's own file is another one, which prints "NEW FILE" wherever a shell would enter it.
T="$W/tooling"; TID="$T/plugins/agent-delivery/identity"
git init -q -b main "$T"; mkdir -p "$TID" "$T/plugins/agent-delivery/.claude-plugin" "$T/.claude-plugin"
for f in workspaces.sh sessions.sh claude-agent-update.sh; do cp "$ID_DIR/$f" "$TID/" 2> /dev/null; done
echo '{"name": "acme-agents", "plugins": [{"name": "agent-delivery", "source": "./plugins/agent-delivery"}]}' > "$T/.claude-plugin/marketplace.json"
tooling() {   # tooling <version>: commits that version, prints its SHA
  echo "{\"name\": \"agent-delivery\", \"version\": \"$1\"}" > "$T/plugins/agent-delivery/.claude-plugin/plugin.json"
  git -C "$T" add -A && git -C "$T" commit -q -m "$1" && git -C "$T" rev-parse HEAD
}
V1="$(tooling 1.0.0)"; V2="$(tooling 1.1.0)"
for _ in $(seq 3000); do echo 'echo "NEW FILE"; exit 0'; done > "$TID/claude-agent-update.sh"
V3="$(tooling 1.2.0)"
git clone -q --bare "$T" "$W/tooling.git"
s1="${V1:0:7}" s2="${V2:0:7}" s3="${V3:0:7}"

# settings <ref> [jq filter]: a product's settings, enabledPlugins last, as a person wrote them
settings() {
  jq -n --arg r "$1" '{model: "m", statusLine: {type: "command"},
    extraKnownMarketplaces: {"acme-agents": {source: {source: "github", repo: "acme/tooling", ref: $r}}},
    enabledPlugins: {"agent-delivery@acme-agents": true}}' | jq "${2:-.}"
}
# product <name> <settings>: a product's repository on the hub, and its source in $W/src/<name>
product() {
  local d="$W/src/$1"
  git init -q -b main "$d"; mkdir -p "$d/.claude"; printf '%s\n' "$2" > "$d/.claude/settings.json"
  echo one > "$d/file"; git -C "$d" add -A; git -C "$d" commit -q -m one
  git clone -q --bare "$d" "$W/hub/$1.git"; git -C "$d" remote add origin "$W/hub/$1.git"
}
# pin <product> <ref>: a pull request that moves the pin is merged
pin() {
  settings "$2" > "$W/src/$1/.claude/settings.json"
  git -C "$W/src/$1" commit -q -a -m "pin $2" && git -C "$W/src/$1" push -q origin HEAD:main
}

export AGENT_DELIVERY_WORKSPACES="$W/workspaces"
cat > "$AGENT_DELIVERY_WORKSPACES" <<'TABLE'
shop    ~/workspace/products/shop-dv<n>   doppler-run  some-project  prd
bank    ~/workspace/products/bank-dv<n>   app
nopin   ~/workspace/products/nopin        app
absent  ~/workspace/products/absent-dv<n> app
TABLE

# world: three clones of shop (dv1, dv2, dv10), one of bank, one of nopin, the stable copy; all at V1
world() {
  if [ -n "$SESSION_PID" ]; then kill "$SESSION_PID" 2> /dev/null; wait "$SESSION_PID" 2> /dev/null; SESSION_PID=""; fi
  rm -rf "${W:?}/home" "${W:?}/hub" "${W:?}/src"
  rm -f "${W:?}"/fault.* "${W:?}/leaks"
  mkdir -p "$P" "$PLUGINS/cache/1.0.0" "${S%/*}" "$W/hub" "$W/src"; echo '[]' > "$W/agents.json"
  product shop "$(settings "$V1")"; product bank "$(settings "$V1")"; product nopin '{"model": "m"}'
  local d
  for d in shop-dv1 shop-dv2 shop-dv10 bank-dv1; do git clone -q "$W/hub/${d%-dv*}.git" "$P/$d"; done
  git clone -q "$W/hub/nopin.git" "$P/nopin"
  mkdir -p "$P/shop-dvx" "$P/shop-dv1-old"   # neither is a numbered workspace
  git clone -q "$W/tooling.git" "$S" && git -C "$S" checkout -q --detach "$V1"
  jq -n --arg r "$V1" '{"acme-agents": {source: {source: "github", repo: "acme/tooling", ref: $r}}}' > "$PLUGINS/known_marketplaces.json"
  jq -n --arg r "$V1" --arg p "$P" --arg c "$PLUGINS/cache/1.0.0" '{version: 2, plugins: {"agent-delivery@acme-agents":
    ["shop-dv1", "shop-dv2", "shop-dv10", "bank-dv1"] | map({scope: "project", projectPath: "\($p)/\(.)", installPath: $c, version: "1.0.0", gitCommitSha: $r})}}' \
    > "$PLUGINS/installed_plugins.json"
}
run() {
  local rc=0; : > "$W/calls"
  ( cd "$W" && GH_TOKEN=maintainers GITHUB_TOKEN=maintainers bash "$CMD" "$@" ) > "$W/out" 2> "$W/err" || rc=$?
  echo "$rc"
}
line() { grep -qE -- "$1" "$W/out"; }
installed() { jq -r --arg d "$P/$1" '.plugins."agent-delivery@acme-agents"[] | select(.projectPath == $d) | .gitCommitSha' "$PLUGINS/installed_plugins.json"; }
recorded() { jq -r '."acme-agents".source.ref' "$PLUGINS/known_marketplaces.json"; }
clean() { [ -z "$(git -C "$P/$1" status --porcelain)" ]; }
at() { [ "$(git -C "$1" rev-parse HEAD)" = "$2" ]; }
hub_main() { git -C "$W/hub/$1.git" rev-parse main; }
quiet() { [ -s "$W/out" ] && [ ! -s "$W/calls" ]; }   # the command spoke, and asked nothing of claude
# state: what a run may change
state() {
  local d; cat "$PLUGINS"/*.json
  for d in "$P/shop-dv1" "$P/shop-dv2" "$P/shop-dv10" "$S"; do
    git -C "$d" for-each-ref; git -C "$d" rev-parse HEAD; git -C "$d" status --porcelain
  done
}

# 1. all up to date: before a pin is merged there is nothing to do
world; before="$(state)"
expect "all up to date" 0 "$(run shop)"
ok "up to date: one OK line for each clone, in the order of the numbers, with the commit and the version" \
  '[ "$(grep -E "^OK +shop-dv[0-9]+: $s1 1\.0\.0" "$W/out" | grep -oE "dv[0-9]+" | tr "\n" " ")" = "dv1 dv2 dv10 " ]'
ok "up to date: says there was nothing to do" 'line "[Nn]othing to do"'
ok "up to date: nothing changed, claude asked for no change" 'quiet && [ "$(state)" = "$before" ]'
ok "up to date: says how it tells the open sessions, and what it cannot tell" 'line "[Ss]ession.*cannot"'
ok "up to date: nothing said of another product on the same commit" 'line "^OK" && ! line "bank"'

# 2. a pin merged: every clone is behind
world; pin shop "$V2"
expect "a pin merged" 0 "$(run shop)"
ok "pin merged: each clone OK at the new commit and version" '[ "$(grep -cE "^OK +shop-dv(1|2|10): $s2 1\.1\.0" "$W/out")" = 3 ]'
ok "pin merged: installed for each, pulled, the work trees clean" \
  '(for d in shop-dv1 shop-dv2 shop-dv10; do [ "$(installed $d)" = "$V2" ] && at "$P/$d" "$(hub_main shop)" && clean $d || exit 1; done)'
ok "pin merged: marketplace add with that ref, then update, in each clone" \
  '[ "$(cat "$W/calls")" = "$(for d in 1 2 10; do echo "shop-dv$d plugin marketplace add acme/tooling#$V2 --scope project"; echo "shop-dv$d plugin update agent-delivery@acme-agents --scope project"; done)" ]'
ok "pin merged: the stable copy moved last to the same commit, detached" \
  'at "$S" "$V2" && ! git -C "$S" symbolic-ref -q HEAD > /dev/null && tail -n 3 "$W/out" | grep -qE "^OK +stable copy.*$s2 1\.1\.0"'
ok "pin merged: the maintainer's tokens reach neither claude nor the output" \
  '[ -s "$W/calls" ] && [ ! -e "$W/leaks" ] && ! grep -q maintainers "$W/out" "$W/err"'
ok "pin merged: the other product, which pins the former commit, is named with it" 'line "bank.*$s1"'
ok "pin merged: the other product's clone is untouched" 'line "^OK" && [ "$(installed bank-dv1)" = "$V1" ] && ! grep -q "^bank" "$W/calls"'

# 3. two runs in a row
before="$(state)"
expect "the second run" 0 "$(run shop)"
ok "second run: nothing changed, and it says so" 'quiet && [ "$(state)" = "$before" ] && line "[Nn]othing to do"'

# 4. one behind, the others already there
world; pin shop "$V2"
for d in shop-dv1 shop-dv10; do
  ( cd "$P/$d" && git pull -q && claude plugin marketplace add "acme/tooling#$V2" --scope project && claude plugin update agent-delivery@acme-agents --scope project )
done
expect "one behind" 0 "$(run shop)"
ok "one behind: all three OK, only that one updated" \
  '[ "$(grep -cE "^OK +shop-dv(1|2|10): $s2 1\.1\.0" "$W/out")" = 3 ] && [ "$(cut -d" " -f1 "$W/calls" | sort -u)" = shop-dv2 ]'

# 5. the command survives the change of its own file while it runs
world; pin shop "$V3"
expect "a pin whose commit changes the command's file" 0 "$(run shop)"
ok "its own file changed: the run ends as it began" \
  'grep -q "NEW FILE" "$CMD" && ! grep -q "NEW FILE" "$W/out" && [ ! -s "$W/err" ] && line "^OK +stable copy.*$s3 1\.2\.0"'

# stops <case> <reason>: shop-dv2 stops and says why, the two others are brought up to date
stops() {
  local reason="$2"   # `ok` evaluates its condition, where $2 would be its own
  expect "$1" 1 "$(run shop)"
  ok "$1: one STOP line, with the reason" '[ "$(grep -cE "^STOP +shop-dv2: " "$W/out")" = 1 ] && line "^STOP +shop-dv2: .*($reason)" && ! line "^OK +shop-dv2"'
  ok "$1: the others are OK all the same" \
    '[ "$(grep -cE "^OK +shop-dv(1|10): $s2 1\.1\.0" "$W/out")" = 2 ] && [ "$(installed shop-dv1)$(installed shop-dv10)" = "$V2$V2" ]'
  ok "$1: the stable copy stays, and it is said" 'at "$S" "$V1" && line "^STOP +stable copy.*shop-dv2"'
}
untouched() { ok "$1: claude changes nothing there" '[ -s "$W/calls" ] && ! grep -q "^shop-dv2 " "$W/calls"'; }

# 6. another branch, a detached HEAD
world; pin shop "$V2"; git -C "$P/shop-dv2" switch -q -c feat/x
stops "another branch" "feat/x"; untouched "another branch"
ok "another branch: left on it" '[ -s "$W/out" ] && [ "$(git -C "$P/shop-dv2" branch --show-current)" = feat/x ]'
world; pin shop "$V2"; git -C "$P/shop-dv2" checkout -q --detach
stops "a detached HEAD" "detached"

# 7. a dirty tree
world; pin shop "$V2"; echo mine >> "$P/shop-dv2/file"; touch "$P/shop-dv2/new"
stops "a dirty tree" "file.*new"; untouched "a dirty tree"
ok "a dirty tree: the changes are still there" '[ -s "$W/out" ] && grep -q mine "$P/shop-dv2/file" && [ -e "$P/shop-dv2/new" ]'

# 8. the case repaired: what `marketplace add` leaves when it is run before the pin is merged
early() { ( cd "$P/shop-dv2" && claude plugin marketplace add "acme/tooling#$V2" --scope project ); }
world; early; pin shop "$V2"
ok "an early add leaves the settings changed, the keys in another order" '[ "$(jq -c keys_unsorted "$P/shop-dv2/.claude/settings.json")" != "$(git -C "$P/shop-dv2" show HEAD:.claude/settings.json | jq -c keys_unsorted)" ]'
expect "the case repaired" 0 "$(run shop)"
ok "repaired: the difference is shown" 'line "^ *-.*$V1" && line "^ *\+.*$V2"'
ok "repaired: OK, clean, at the merged pin" 'line "^OK +shop-dv2: $s2 1\.1\.0" && clean shop-dv2 && [ "$(installed shop-dv2)" = "$V2" ]'
world; early
expect "the case repaired, its pin not merged yet" 0 "$(run shop)"
ok "repaired before the merge: the committed file and the record are back at the pin" \
  'line "^OK +shop-dv2: $s1 1\.0\.0" && clean shop-dv2 && [ "$(recorded)" = "$V1" ]'

# 9. the same with something more: left alone, and named
world; pin shop "$V2"; settings "$V2" '.model = "s3cret-value"' > "$P/shop-dv2/.claude/settings.json"; kept="$(cat "$P/shop-dv2/.claude/settings.json")"
stops "one more key changed" "model"; untouched "one more key changed"
ok "one more key: the file is left as it was, and its value is not printed" \
  '[ -s "$W/out" ] && [ "$(cat "$P/shop-dv2/.claude/settings.json")" = "$kept" ] && ! grep -q s3cret "$W/out" "$W/err"'
world; pin shop "$V2"; settings "$V2" 'del(.extraKnownMarketplaces."acme-agents".source.ref)' > "$P/shop-dv2/.claude/settings.json"
stops "the ref removed" "settings.json"
world; pin shop "$V2"; echo '{ not json' > "$P/shop-dv2/.claude/settings.json"
stops "settings that are not JSON" "settings.json"
world; pin shop "$V2"; early; touch "$P/shop-dv2/new"
stops "the ref changed, and another file" "new"
ok "another file: the settings are not restored" '[ -s "$W/out" ] && ! git -C "$P/shop-dv2" diff --quiet'
world; pin shop "$V2"; early; git -C "$P/shop-dv2" add -A
stops "the same change, staged" "settings.json"
ok "staged: left staged" '[ -s "$W/out" ] && ! git -C "$P/shop-dv2" diff --cached --quiet'
world; pin shop "$V2"; early; chmod +x "$P/shop-dv2/.claude/settings.json"
stops "the same change, and the file's mode" "settings.json"

# 10. an open session: a process named claude in the clone, or one that `claude agents` lists
world; pin shop "$V2"; mkdir -p "$P/shop-dv2/.claude/logs" "$W/proc"; cp "$(command -v bash)" "$W/proc/claude"; mkfifo "$W/fifo"
( cd "$P/shop-dv2/.claude/logs" && exec "$W/proc/claude" -c "read -r _ < '$W/fifo'" ) & SESSION_PID=$!
for _ in $(seq 50); do [ "$(cat "/proc/$SESSION_PID/comm" 2> /dev/null)" = claude ] && break; sleep 0.1; done
stops "an open session, in the process table" "session.*$SESSION_PID"; untouched "an open session"
ok "an open session: the clone is not pulled" '[ -s "$W/out" ] && ! at "$P/shop-dv2" "$(hub_main shop)"'
world; pin shop "$V2"; jq -n --arg d "$P/shop-dv2" '[{pid: 4242, cwd: $d, kind: "background", status: "idle"}]' > "$W/agents.json"
stops "an open session, listed by claude agents" "session.*4242"
world; pin shop "$V2"; jq -n --arg d "$P/shop-dv20" '[{pid: 4242, cwd: $d}]' > "$W/agents.json"
expect "a session in a directory whose name only begins the same" 0 "$(run shop)"
world; touch "$W/fault.agents"
expect "claude agents fails" 1 "$(run shop)"
ok "claude agents fails: every clone stops, its sessions unknown" '[ "$(grep -cE "^STOP +shop-dv[0-9]+: .*session" "$W/out")" = 3 ]'

# 11. a pull that is no fast-forward
world; pin shop "$V2"; echo local > "$P/shop-dv2/file"; git -C "$P/shop-dv2" commit -q -a -m local; mine="$(git -C "$P/shop-dv2" rev-parse HEAD)"
stops "a pull that is no fast-forward" "git pull"; untouched "no fast-forward"
ok "no fast-forward: the local commit is kept" '[ -s "$W/out" ] && at "$P/shop-dv2" "$mine"'

# 12. add or update that fails, that installs another commit, that leaves a file
world; pin shop "$V2"; touch "$W/fault.add.shop-dv2"
stops "add fails" "marketplace add"
ok "add fails: update is not run alone" '[ -s "$W/calls" ] && ! grep -q "^shop-dv2 plugin update" "$W/calls"'
ok "add fails: its message is given, without the password in it" 'line "github.com/acme/tooling" && ! grep -q hunter2 "$W/out" "$W/err"'
world; pin shop "$V2"; touch "$W/fault.update.shop-dv2"
stops "update fails" "plugin update"
world; pin shop "$V2"; echo "$V1" > "$W/fault.other.shop-dv2"
stops "another commit installed" "$s1"
world; pin shop "$V2"; touch "$W/fault.stray.shop-dv2"
stops "a file left by claude" "stray"
world; pin shop "$V2"; jq --arg d "$P/shop-dv2" '.plugins."agent-delivery@acme-agents" |= map(select(.projectPath != $d))' "$PLUGINS/installed_plugins.json" > "$W/i" && cp "$W/i" "$PLUGINS/installed_plugins.json"
stops "a clone where the plugin was never installed" "claude plugin install agent-delivery@acme-agents --scope project"

# 13. no network
world; pin shop "$V2"; before="$(state)"; mv "$W/hub/shop.git" "$W/hub/away.git"
expect "no network" 1 "$(run shop)"
ok "no network: every clone and the stable copy stop, nothing changed" \
  '[ "$(grep -cE "^STOP +shop-dv(1|2|10): " "$W/out")" = 3 ] && line "^STOP +stable copy" && quiet && [ "$(state)" = "$before" ]'
world; pin shop "$V2"; mv "$W/tooling.git" "$W/tooling.away"
expect "no network for the stable copy alone" 1 "$(run shop)"
ok "stable copy not fetched: the clones are OK, it stays" \
  '[ "$(grep -cE "^OK +shop-dv(1|2|10): $s2" "$W/out")" = 3 ] && at "$S" "$V1" && line "^STOP +stable copy"'
mv "$W/tooling.away" "$W/tooling.git"

# 14. a product without a pin, or with one that is no commit
world; expect "a product without a pin" 1 "$(run nopin)"
ok "no pin: said, nothing run" 'line "^STOP +nopin: .*pins no" && quiet && at "$S" "$V1"'
world; pin shop main; expect "a pin that is a branch" 1 "$(run shop)"
ok "a branch: refused, nothing run" 'line "^STOP +shop-dv1: .*full commit" && quiet'

# 15. the stable copy: a local change, a commit of its own, a pin that is not on the tooling's main
world; pin shop "$V2"; touch "$S/stray"
expect "the stable copy with a change" 1 "$(run shop)"
ok "stable copy with a change: the clones are OK, it stays, and why" \
  '[ "$(grep -cE "^OK +shop-dv(1|2|10): $s2" "$W/out")" = 3 ] && at "$S" "$V1" && [ -e "$S/stray" ] && line "^STOP +stable copy.*stray"'
world; pin shop "$V2"; git -C "$S" commit -q --allow-empty -m local; mine="$(git -C "$S" rev-parse HEAD)"
expect "the stable copy with a commit of its own" 1 "$(run shop)"
ok "stable copy with a commit of its own: it stays" 'at "$S" "$mine" && line "^STOP +stable copy"'
world; side="$(git -C "$T" commit-tree -m side "$V2^{tree}" -p "$V1")"; git -C "$T" push -q "$W/tooling.git" "$side:refs/heads/side"; pin shop "$side"
expect "a pin outside the tooling's main" 1 "$(run shop)"
ok "outside main: the stable copy, which the launcher runs, stays" 'at "$S" "$V1" && line "^STOP +stable copy.*main"'

# 16. usage, and a copy that is an agent workspace
world
expect "no name" 2 "$(run)"
expect "an unknown name" 2 "$(run nowhere)"
expect "a second argument" 2 "$(run shop 1)"
ok "usage: says it" 'grep -qF "Usage" "$W/err"'
expect "no clone on this computer" 1 "$(run absent)"
ok "no clone: said" 'grep -q "no clone of absent" "$W/err"'
cp "$AGENT_DELIVERY_WORKSPACES" "$W/table.kept"; echo "stable ~/workspace/tools/stable app" >> "$AGENT_DELIVERY_WORKSPACES"
expect "run from an agent workspace" 1 "$(run shop)"
ok "from an agent workspace: said, nothing run" 'grep -qF "is a workspace" "$W/err" && [ ! -s "$W/calls" ]'
cp "$W/table.kept" "$AGENT_DELIVERY_WORKSPACES"

echo "== $pass passed, $fail failed"
[ "$fail" -eq 0 ]
