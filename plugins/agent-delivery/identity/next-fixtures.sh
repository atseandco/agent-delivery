#!/usr/bin/env bash
# Sourced by claude-agent-next.test.sh and claude-agent-dispatch.test.sh: a world of its own. A stable copy that holds the real scripts of the
# board, a remote on disk, clones of it, and stand-ins for gh, claude and doppler. Nothing reaches GitHub, Doppler or Claude.
# shellcheck disable=SC2034
ID_DIR="$(cd "$(dirname "$(realpath "${BASH_SOURCE[0]}")")" && pwd)"; PLUG="${ID_DIR%/*}"
W="$(mktemp -d)"; W="$(realpath "$W")"; BG=()
trap '[ "${#BG[@]}" -eq 0 ] || kill "${BG[@]}" 2> /dev/null; rm -rf "${W:?}"' EXIT
pass=0; fail=0
expect() { if [ "$2" = "$3" ]; then echo "PASS $1"; pass=$((pass+1)); else printf 'FAIL %s\n  expected: %q\n  got:      %q\n  said: %s\n' "$1" "$2" "$3" "$(tail -n 12 "$W/out" 2> /dev/null)"; fail=$((fail+1)); fi; }
holds() { if grep -qF -- "$2" "$W/out"; then echo "PASS $1"; pass=$((pass+1)); else printf 'FAIL %s\n  not found: %q\n  in: %s\n' "$1" "$2" "$(cat "$W/out")"; fail=$((fail+1)); fi; }
command -v script > /dev/null || { echo "FAIL script (util-linux) is needed"; exit 1; }

export HOME="$W/home" GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t W
unset CLAUDE_PROJECT_DIR AGENT_PROFILE XDG_STATE_HOME
ST="$HOME/tools/stable"; SID="$ST/plugins/agent-delivery/identity"; P="$HOME/products"; LOCKS="$HOME/.local/state/agent-delivery/locks/o--r"
mkdir -p "$SID/bin" "$ST/plugins/agent-delivery/skills" "$P" "$W/bin"
cp "$ID_DIR"/*.sh "$SID/"; cp -r "$PLUG/skills/board" "$PLUG/skills/fix-issue" "$ST/plugins/agent-delivery/skills/"
printf '#!/usr/bin/env bash\n[ ! -e "$W/token-fails" ] || exit 1\necho ghs_fake\n' > "$SID/github-app-token.sh"
cat > "$W/bin/gh" <<'G'
#!/usr/bin/env bash
echo "$*" >> "$W/gh.log"
[ "$1" = api ] || exit 1; shift; ARGS="$*"
slurp=0; q=""; path=""
while [ $# -gt 0 ]; do case "$1" in --method) [ "$2" = GET ] || exit 1; shift 2 ;; --paginate) shift ;; --slurp) slurp=1; shift ;; --jq) q="$2"; shift 2 ;; -F|-f) shift 2 ;; -*) exit 1 ;; *) path="$1"; shift ;; esac; done
f="$W/api/$(sed -E 's/\?.*//; s#/#_#g' <<< "$path").json"
[[ "$path$ARGS" != graphql*closingIssuesReferences* ]] || { f="$W/api/linked.json"; [ ! -e "$W/then" ] || { mv "$W/then" "$W/now"; bash "$W/now" > /dev/null 2>&1; }; }   # what a person does meanwhile
[ -f "$f" ] || { echo "gh: HTTP 404: $path" >&2; exit 1; }
if [ "$slurp" = 1 ]; then jq '[.]' "$f"; elif [ -n "$q" ]; then jq -r "$q" "$f"; else cat "$f"; fi
G
printf '#!/usr/bin/env bash\nexec "$W/bin/gh" "$@"\n' > "$SID/bin/gh"
cat > "$W/bin/claude" <<'C'
#!/usr/bin/env bash
if [ "$*" = "agents --json" ]; then cat "$W/agents.json"; exit; fi
printf '%s|%s\n' "$PWD" "$*" >> "$W/claude.runs"; ls "$HOME/.local/state/agent-delivery/locks/o--r" > "$W/locks.seen" 2>&1
for _ in $(seq 600); do [ -e "$W/hold" ] || break; sleep 0.1; done   # at most a minute
exit "$(cat "$W/claude.exit" 2> /dev/null || echo 0)"
C
cat > "$W/bin/doppler" <<'D'
#!/usr/bin/env bash
# As the real one: a token is stored for a directory, and serves from there and below only
case "$PWD/" in "$HOME/products/till-dv1/"*) ;; *) echo "Doppler Error: you must provide a token" >&2; exit 1 ;; esac
echo "${*//$'\n'/ }" >> "$W/doppler.calls"; while [ "$1" != -- ]; do shift; done; shift; exec "$@"
D
# codex: an old one, which is not asked its quota, until a test writes $W/quota.json: the answer of `account/rateLimits/read`, as 0.180.0 gives it
cat > "$W/bin/codex" <<'X'
#!/usr/bin/env bash
case "${1:-}" in --version) if [ -e "$W/quota.json" ]; then echo "codex-cli 0.180.0"; else echo "codex-cli 0.0.0-stub"; fi; exit ;; app-server) ;; *) echo "$*" >> "$W/codex.model"; exit 1 ;; esac
echo x >> "$W/quota.reads"
while IFS= read -r line; do
  id="$(jq -r '.id // empty' <<< "$line")"
  case "$(jq -r .method <<< "$line")" in initialize) echo "{\"id\":$id,\"result\":{}}" ;; account/rateLimits/read) jq -c --argjson id "$id" '. + {id: $id}' "$W/quota.json" ;; esac
done
X
chmod +x "$W/bin"/* "$SID"/*.sh "$SID/bin/gh"; export PATH="$W/bin:$PATH"
git init -q -b main "$ST"; git -C "$ST" add -A; git -C "$ST" commit -qm stable
LAUNCHER="$SID/claude-agent.sh"
export AGENT_DELIVERY_WORKSPACES="$W/table"
echo 'shop ~/products/shop-dv<n> app
till ~/products/till-dv1 doppler-run project prd' > "$W/table"

put() { cat > "$W/api/$(sed 's#/#_#g' <<< "$1").json"; }
issue() { # <n> <title> <scope lines> [<jq edit>]
  jq -n --argjson n "$1" --arg t "$2" --arg b $'## Goal\n\nx\n\n## Scope\n\n'"$3"$'\n' '{number: $n, title: $t, body: $b, html_url: "u\($n)", user: {login: "maint"}, labels: [], type: null, issue_field_values: [], sub_issues_summary: {total: 0, completed: 0}, parent_issue_url: null}' | jq "${4:-.}"; }
issues() { jq -s . | tee "$W/api/repos_o_r_issues.json" | jq -c '.[]' | while IFS= read -r i; do n="$(jq .number <<< "$i")"; put "repos/o/r/issues/$n" <<< "$i"
  for k in timeline comments; do [ -f "$W/api/repos_o_r_issues_${n}_$k.json" ] || echo '[]' | put "repos/o/r/issues/$n/$k"; done; done; }
pull() { jq -n --arg b "$1" --arg r "$2" '[{number: 80, title: "x", body: $b, draft: false, labels: [], state: "open", html_url: "p80", base: {ref: "main"}, head: {sha: "s80", ref: $r, repo: {full_name: "o/r"}}}]' | put repos/o/r/pulls; }
linked() { jq -n '{data: {repository: {pullRequests: {pageInfo: {hasNextPage: false, endCursor: null}, nodes: ($ARGS.positional | map({number: 81, closingIssuesReferences: {pageInfo: {hasNextPage: false}, nodes: [{number: tonumber, repository: {nameWithOwner: "o/r"}}]}}))}}}}' --args "$@" > "$W/api/linked.json"; }
AREA='- Code areas (forecast): `src/a.ts`
- Shared resources (forecast): '
clone() { git clone -q "$W/origin.git" "$P/$1"; git -C "$P/$1" config credential.https://github.com.helper "!bash $SID/github-app-token.sh git-credential"; }
profile() { # <jq edit>: the profile that main holds; the clones are behind
  jq -n '{schema: "agent-profile/1", repository: "o/r", logins: {agent: "bot", maintainer: "maint"}, decisions_index: "d.md", issues: {convention: "c.md", classification: "labels", labels: []},
    protected_paths: [{class: 6, patterns: ["infra/**", "src/db/**"]}], verification: [{paths: ["**"], commands: ["true"]}],
    run_bounds: {attempts_per_issue: 2, main_moved_free_stops_per_issue: 2, minutes_per_run: 9, minutes_per_codex_review: 9},
    shared_resources: [{name: "staging", what: "the one staging"}, {name: "port", what: "a port"}], board: {headings: ["Goal"]}}' | jq "$1" > "$W/src/.claude/agent-profile.json"
  git -C "$W/src" add -A; git -C "$W/src" commit -q --allow-empty -m profile; git -C "$W/src" push -q "$W/origin.git" main; }
fresh() { # two workspaces, two issues that can start: 4, then 5
  rm -rf "${W:?}/api" "$W/src" "$W/origin.git" "${P:?}" "$HOME/.local" "$W/quota.json" "$W/quota.reads" "$W/hold" "$W/then" "$W/claude.exit" "$W/token-fails" "$W/doppler.calls" "$W/claude.runs"; mkdir -p "$W/api" "$P"; : > "$W/claude.runs"; echo '[]' > "$W/agents.json"
  git init -q -b main "$W/src"; mkdir -p "$W/src/.claude" "$W/src/src/db" "$W/src/infra"; echo .claude/logs/ > "$W/src/.gitignore"; touch "$W/src/src/a.ts" "$W/src/src/db/1.sql" "$W/src/infra/m.tf"
  git -C "$W/src" add -A; git -C "$W/src" commit -qm one; git clone -q --bare "$W/src" "$W/origin.git"; profile .; clone shop-dv1; clone shop-dv2; mkdir "$P/shop-dvx"
  profile "${1:-.}"
  echo '{"default_branch": "main"}' | put repos/o/r; echo '{"sha": "abcdef1234"}' | put repos/o/r/commits/main; echo '{"workflow_runs": []}' | put repos/o/r/actions/runs; echo '[]' | put repos/o/r/pulls; linked
  echo '{"check_runs": []}' | put repos/o/r/commits/s80/check-runs; echo '{"check_suites": []}' | put repos/o/r/commits/s80/check-suites
  { issue 4 "First" "$AREA"none; issue 5 "Second" "$AREA"none; } | issues; }
nx() { # <answer> <arguments>...: the exit code; what is said is in $W/out
  local rc=0 a="$1" o="${OUT:-$W/out}"; shift
  : > "$o.raw"
  { if [ -n "${MEANWHILE:-}" ]; then for _ in $(seq 300); do ! grep -q "Start it" "$o.raw" || break; sleep 0.1; done; eval "$MEANWHILE" > /dev/null 2>&1; fi; printf '%s\n' "$a"; } | (cd "$W" && script -qec "bash '$LAUNCHER' next $*" /dev/null) > "$o.raw" 2>&1 || rc=$?
  tr -d '\r' < "$o.raw" > "$o"; echo "$rc"; }
ran() { sed "s#^$P/##" "$W/claude.runs" | paste -sd ' ' -; }
left() { # <percent left of five hours> <of the week>: what the second reviewer's quota answers from now on
  jq -n --argjson a "$1" --argjson b "$2" --argjson t "$(($(date +%s) + 3600))" '{result: {accountId: "acct-SECRET-1", rateLimits: {primary: {usedPercent: (100 - $a), windowDurationMins: 300, resetsAt: $t}, secondary: {usedPercent: (100 - $b), windowDurationMins: 10080, resetsAt: ($t + 86400)}}}}' > "$W/quota.json"; }
lock() { # <issue> <workspace> <pid>: a lock as the command writes it, of that process
  mkdir -p "$LOCKS"; jq -n --argjson i "$1" --arg w "$P/$2" --argjson p "$3" --arg s "$(sed 's/.*) //' "/proc/$3/stat" 2> /dev/null | cut -d ' ' -f 20)" --arg b "$(cat /proc/sys/kernel/random/boot_id)" \
    '{repository: "o/r", issue: $i, workspace: $w, pid: $p, started: $s, boot: $b, at: "2026-01-01T10:00:00Z"}' > "$LOCKS/$1.json"; }
