#!/usr/bin/env bash
# Tests `claude-agent.sh next` (atseandco/agent-delivery#48): the next piece of work, started in a free workspace after a yes. The stable copy
# is a temporary one that holds the real scripts of the board; gh, claude and doppler are stand-ins, the remote a repository on disk, and
# `script` (util-linux) gives the command the terminal that it asks for. Nothing reaches GitHub, Doppler or Claude.
#
#   bash plugins/agent-delivery/identity/claude-agent-next.test.sh   # from the repository root
set -u
# Each section has a world of its own and runs beside the others: this file starts itself once for each
SECTIONS=10
if [ $# -eq 0 ]; then
  all="$(mktemp -d)"; trap 'rm -rf "${all:?}"' EXIT
  for ((k = 1; k <= SECTIONS; k++)); do bash "$0" "$k" > "$all/$k" 2>&1 & done; wait
  for ((k = 1; k <= SECTIONS; k++)); do sed '$d' "$all/$k"; tail -n 1 "$all/$k" | grep -E '^== [0-9]+ passed, [0-9]+ failed$' || { tail -n 1 "$all/$k"; echo "FAIL section $k did not end"; echo "== 0 passed, 1 failed"; }; done > "$all/said"
  # A helper that is missing would skip its tests in silence
  if grep 'command not found' "$all/said" > "$all/lost"; then sed 's/^/FAIL /' "$all/lost" >> "$all/said"; echo "== 0 passed, 1 failed" >> "$all/said"; fi
  grep -v '^== ' "$all/said"
  awk '/^== / { p += $2; f += $4 } END { printf "== %d passed, %d failed\n", p, f; exit f > 0 }' "$all/said"; exit
fi
ID_DIR="$(cd "$(dirname "$(realpath "$0")")" && pwd)"; PLUG="${ID_DIR%/*}"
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
echo "${*//$'\n'/ }" >> "$W/doppler.calls"; while [ "$1" != -- ]; do shift; done; shift; exec "$@"
D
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
  rm -rf "${W:?}/api" "$W/src" "$W/origin.git" "${P:?}" "$HOME/.local" "$W/hold" "$W/then" "$W/claude.exit" "$W/token-fails" "$W/doppler.calls" "$W/claude.runs"; mkdir -p "$W/api" "$P"; : > "$W/claude.runs"; echo '[]' > "$W/agents.json"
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
lock() { # <issue> <workspace> <pid>: a lock as the command writes it, of that process
  mkdir -p "$LOCKS"; jq -n --argjson i "$1" --arg w "$P/$2" --argjson p "$3" --arg s "$(sed 's/.*) //' "/proc/$3/stat" 2> /dev/null | cut -d ' ' -f 20)" --arg b "$(cat /proc/sys/kernel/random/boot_id)" \
    '{repository: "o/r", issue: $i, workspace: $w, pid: $p, started: $s, boot: $b, at: "2026-01-01T10:00:00Z"}' > "$LOCKS/$1.json"; }

no() { expect "$1: refused" "1 " "$(nx yes shop --issue "$2") $(ran)"; holds "$1: said" "$3"; expect "$1: no lock" "" "$(ls "$LOCKS" 2> /dev/null | grep -v "${4:-^$}")"; }
sleep 100 & BG+=($!); SL=$!   # a process that lives as long as its section

# 1. The first item, in the first free workspace, brought up to date
section_1() {
fresh; expect "started: claude's exit code" 0 "$(nx yes shop)"
expect "started: the first item, in the first workspace, with its command as the first prompt" "shop-dv1|/agent-delivery:fix-issue 4" "$(ran)"
expect "started: on an up-to-date main" "$(git -C "$W/src" rev-parse HEAD)" "$(git -C "$P/shop-dv1" rev-parse HEAD)"
holds "shown: the workspace" "shop-dv1"; holds "shown: the item" "#4 First"; holds "shown: the command" "/agent-delivery:fix-issue 4"
expect "the lock is there while the session runs" 4.json "$(cat "$W/locks.seen")"; expect "and freed when it ends" "" "$(ls "$LOCKS")"
fresh; echo 7 > "$W/claude.exit"; expect "claude's exit code is given back" 7 "$(nx y shop)"; expect "the lock is freed then too" "" "$(ls "$LOCKS")"
fresh; expect "a no: nothing starts" "1 " "$(nx no shop) $(ran)"; expect "a no: no lock" "" "$(ls "$LOCKS" 2> /dev/null)"
fresh; expect "no answer: nothing starts" "1 " "$(nx "" shop) $(ran)"
fresh; (cd "$W" && yes | bash "$LAUNCHER" next shop) > "$W/out" 2>&1; expect "without a terminal: refused, nothing read" "1  0" "$? $(ran) $(ls "$LOCKS" 2> /dev/null | wc -l)"; holds "without a terminal: said" "from a terminal"
fresh; expect "an issue is chosen" "0 shop-dv1|/agent-delivery:fix-issue 5" "$(nx yes shop --issue 5) $(ran)"
expect "usage: no name" 2 "$(nx yes)"; expect "usage: a name that the table does not hold" 2 "$(nx yes shoe)"; expect "usage: not a number" 2 "$(nx yes shop --issue x)"; expect "usage: something else" 2 "$(nx yes shop --force)"
}

# 2. A workspace that is not free
section_2() {
busy() { # <name> <words>: the first workspace is passed over, and why is said
  expect "$1: the next workspace is taken" "0 shop-dv2|/agent-delivery:fix-issue 4" "$(nx yes shop) $(ran)"; holds "$1: said" "$2"; }
fresh; echo x > "$P/shop-dv1/new"; busy "not clean" "shop-dv1 is not free: its work tree is not clean: new"
fresh; git -C "$P/shop-dv1" switch -qc feat/x; busy "on another branch" "shop-dv1 is not free: it is on feat/x, not on main"
fresh; git -C "$P/shop-dv1" switch -qc feat/x; pull "Refs #9" feat/x; busy "a pull request waits on its branch" "it is on feat/x, whose pull request #80 is open"
fresh; git -C "$P/shop-dv1" branch feat/x; pull "Refs #9" feat/x; busy "back on main, the pull request of its branch still waits" "its branch feat/x has an open pull request, #80"
fresh; git -C "$P/shop-dv1" checkout -q --detach; busy "a detached HEAD" "shop-dv1 is not free: it is on no branch"
fresh; jq -n --arg d "$P/shop-dv1" '[{cwd: $d, pid: 4242}]' > "$W/agents.json"; busy "an open session" "a Claude Code session is open in it (process 4242)"
fresh; git -C "$P/shop-dv1" commit -q --allow-empty -m own; busy "a commit of its own" "shop-dv1 is not free: "
fresh; git -C "$P/shop-dv1" config --unset credential.https://github.com.helper; busy "without its identity" "github-app-token.sh setup"
fresh; echo x > "$P/shop-dv1/new"; echo x > "$P/shop-dv2/new"; expect "none is free" "1 " "$(nx yes shop) $(ran)"; holds "none is free: said" "no workspace of shop is free"
fresh; touch "$W/token-fails"; expect "an identity that cannot be obtained" "1 " "$(nx yes shop) $(ran)"
}

# 3. An issue that cannot start
section_3() {
fresh; { issue 4 First "$AREA"none '.issue_dependencies_summary = {blocked_by: 1}'; issue 5 Second "$AREA"none; } | issues; echo '[{"number": 3, "state": "open", "repository_url": "https://x.invalid/repos/o/r"}]' | put repos/o/r/issues/4/dependencies/blocked_by
no "blocked" 4 "waits for #3"
fresh; echo '[{"user": {"login": "bot"}, "body": "Run stopped: review"}, {"user": {"login": "bot"}, "body": "Run stopped: failure"}]' | put repos/o/r/issues/4/comments; no "at its attempts" 4 "2 attempts out of 2"
fresh; pull "Closes #4" feat/x; no "a pull request closes it" 4 "#80"
fresh; no "not an open issue" 77 "#77 is not an open item"
fresh; sleep 60 & BG+=($!); lock 4 shop-dv2 $!; no "taken by another launch" 4 "#4 is taken: started in shop-dv2" 4.json
expect "taken: the next item is started, and it is said" "0 shop-dv1|/agent-delivery:fix-issue 5" "$(nx yes shop) $(ran)"; holds "taken: said" "#4 is taken"
expect "taken: its lock is left alone" "4.json" "$(ls "$LOCKS")"
fresh; lock 9 shop-dv1 $!; expect "a workspace that a launch holds is not free" "0 shop-dv2|/agent-delivery:fix-issue 4" "$(nx yes shop) $(ran)"
fresh; mkdir -p "$P/shop-dv2/.claude/logs/runs"; echo '{"status": "open", "issue": 4, "session_id": "s"}' > "$P/shop-dv2/.claude/logs/runs/run-s-1.json"; jq -n --arg d "$P/shop-dv2" '[{cwd: $d, pid: 4242}]' > "$W/agents.json"
no "taken by a run that was started by hand" 4 "#4 is taken: a run is open in shop-dv2"
echo '[]' > "$W/agents.json"; expect "a run file whose session has ended takes nothing" "0 shop-dv1|/agent-delivery:fix-issue 4" "$(nx yes shop) $(ran)"
}

# 4. Protected paths, by the forecast of the issue
section_4() {
paths() { fresh; { issue 4 First "- Code areas (forecast): $1"$'\n- Shared resources (forecast): none' '.user.login = "bot"'; issue 5 Second "$AREA"none; } | issues; approve "" ; }
approve() { jq -n --arg b "$1" '{data: {repository: {issue: {url: "u4", body: "x", author: {__typename: "User", login: "other"}, editor: null, lastEditedAt: null, comments: {pageInfo: {hasNextPage: false, endCursor: null},
    nodes: (if $b == "" then [] else [{url: "c1", body: $b, author: {__typename: "User", login: "maint"}, editor: null, lastEditedAt: null}] end)}}}}}' > "$W/api/graphql.json"
  jq -n --arg b "$1" 'if $b == "" then [] else [{user: {login: "maint"}, body: $b}] end' | put repos/o/r/issues/4/comments; }
paths '`infra/m.tf`'; no "a protected file that is not approved" 4 "not open: infra/m.tf"
holds "a protected file that is not approved: the comment to post" "Approved (ADR-ORG-009 §4)"
expect "not approved: the next item is started" "0 shop-dv1|/agent-delivery:fix-issue 5" "$(nx yes shop) $(ran)"
paths '`infra/m.tf`'; approve $'Approved\n- `infra/m.tf`'; expect "a protected file that is approved" "0 shop-dv1|/agent-delivery:fix-issue 4" "$(nx yes shop --issue 4) $(ran)"
paths '`src/db/**`'; no "a protected directory of which nothing is approved" 4 "src/db/**"
paths '`src/db/`'; approve $'Approved\n- `src/db/2-<name>.sql`'; expect "a protected directory of which a new file is approved" "0 shop-dv1|/agent-delivery:fix-issue 4" "$(nx yes shop --issue 4) $(ran)"
paths '`src/**`'; expect "an area that holds a protected file among others starts" "0 shop-dv1|/agent-delivery:fix-issue 4" "$(nx yes shop --issue 4) $(ran)"; holds "and it is said" "src/** holds protected paths too"
paths '`infra/m.tf`'; jq '.body |= sub("\n- Shared resources[^\n]*"; "")' "$W/api/repos_o_r_issues_4.json" > "$W/x" && cp "$W/x" "$W/api/repos_o_r_issues_4.json"
no "a protected file, though the line of the resources is missing" 4 "not open: infra/m.tf"
fresh '.protected_paths[0].patterns = ["infra/*"]'; { issue 4 First '- Code areas (forecast): `infra/**`
- Shared resources (forecast): none'; } | issues; approve ""
expect "a directory of which only the first level is protected starts" "0 shop-dv1|/agent-delivery:fix-issue 4" "$(nx yes shop) $(ran)"; holds "and it is said" "infra/** holds protected paths too"
fresh '.protected_paths[0].patterns = ["infra/m*.tf"]'; { issue 4 First '- Code areas (forecast): `infra/m**.tf`
- Shared resources (forecast): none'; } | issues; approve ""; no "a glob of which every path is protected" 4 "all of infra/m**.tf is protected"
fresh; { issue 4 First "no forecast"; } | issues; expect "an issue without a forecast starts" "0 shop-dv1|/agent-delivery:fix-issue 4" "$(nx yes shop) $(ran)"; holds "and it is said" "does not say its code areas"
}

# 5. The limits of the profile
section_5() {
fresh '.launch_limits = {in_progress: 1}'; lock 9 shop-dv2 $SL; expect "work in progress at its limit" "1 " "$(nx yes shop) $(ran)"; holds "work in progress: said" "1 of 1 under way: #9"
fresh '.launch_limits = {in_progress: 1}'; pull "Closes #9" feat/x; expect "an open pull request that closes an issue is work in progress" "1 " "$(nx yes shop) $(ran)"
fresh '.launch_limits = {in_progress: 2}'; lock 9 shop-dv2 $SL; expect "below the limit" "0 shop-dv1|/agent-delivery:fix-issue 4" "$(nx yes shop) $(ran)"
shared() { fresh '.launch_limits = {exclusive: ["staging"]}'; { issue 4 First "$AREA$1"; issue 5 Second "$AREA"none; issue 9 Other "$AREA$2"; } | issues; lock 9 shop-dv2 $SL; }
shared staging "port, staging"; no "an exclusive resource that is taken" 4 "staging is taken by #9" 9.json
expect "an exclusive resource: the next item is started" "0 shop-dv1|/agent-delivery:fix-issue 5" "$(nx yes shop) $(ran)"
shared staging staging; jq '.body |= sub("- Code areas[^\n]*\n"; "")' "$W/api/repos_o_r_issues_9.json" > "$W/x" && cp "$W/x" "$W/api/repos_o_r_issues_9.json"
no "an exclusive resource, though the line of the areas is missing" 4 "staging is taken by #9" 9.json
fresh '.launch_limits = {in_progress: 1}'; linked 9; expect "a pull request linked by hand counts as work in progress" "1 " "$(nx yes shop) $(ran)"; holds "a pull request linked by hand: said" "1 of 1 under way: #9"
fresh; linked 4; no "a pull request linked by hand closes it" 4 "#4 is taken: the open pull request #81 closes it"
shared port port; expect "a shared resource that is not exclusive" "0 shop-dv1|/agent-delivery:fix-issue 4" "$(nx yes shop) $(ran)"
}

# 6. A lock left by a session that died
section_6() {
sleep 0 & DEAD=$!; wait $DEAD
fresh; lock 4 shop-dv2 $DEAD; expect "a dead lock: a no leaves it" "1  4.json" "$(nx no shop) $(ran) $(ls "$LOCKS")"; holds "a dead lock: said, before the question" "left by a session that died"
expect "a dead lock: a yes takes its place" "0 shop-dv1|/agent-delivery:fix-issue 4" "$(nx yes shop) $(ran)"; expect "a dead lock: gone at the end" "" "$(ls "$LOCKS")"
fresh; lock 4 shop-dv2 $SL; jq '.started = "1"' "$LOCKS/4.json" > "$W/x" && cp "$W/x" "$LOCKS/4.json"; nx no shop > /dev/null; holds "a process number that another program has now is a dead lock" "left by a session that died"
fresh; lock 4 shop-dv2 $DEAD; jq -n --arg d "$P/shop-dv2" '[{cwd: $d, pid: 4242}]' > "$W/agents.json"; no "the launcher died, the session did not" 4 "#4 is taken" 4.json
fresh; mkdir -p "$LOCKS"; echo "{" > "$LOCKS/4.json"; no "a lock that cannot be read" 4 "cannot be read" 4.json
}

# 6b. A signal that reaches the launcher alone
section_9() {
fresh; touch "$W/hold"; (nx yes shop > "$W/rc") & A=$!
for _ in $(seq 100); do [ ! -s "$W/claude.runs" ] || break; sleep 0.1; done
kill -TERM "$(jq .pid "$LOCKS/4.json")"; sleep 1
expect "a signal to the launcher: the lock stays while the session goes on" 4.json "$(ls "$LOCKS")"
rm "$W/hold"; wait $A; expect "a signal to the launcher: the lock is freed when the session ends" "" "$(ls "$LOCKS")"
}

# 6c. What changes while the question waits
section_10() {
meanwhile() { expect "$1: nothing starts" "1 " "$(MEANWHILE="$2" nx yes shop --issue 4) $(ran)"; holds "$1: said" "$3"; expect "$1: no lock" "" "$(ls "$LOCKS")"; }
fresh; meanwhile "a pull request closes the issue" 'pull "Closes #4" feat/x' "#80"
fresh; meanwhile "the issue is blocked" '{ issue 4 First "$AREA"none ".issue_dependencies_summary = {blocked_by: 1}"; } | issues; echo "[{\"number\": 3, \"state\": \"open\", \"repository_url\": \"https://x.invalid/repos/o/r\"}]" | put repos/o/r/issues/4/dependencies/blocked_by' "waits for #3"
fresh '.launch_limits = {in_progress: 1}'; meanwhile "another issue reaches the limit" 'pull "Closes #9" feat/x' "1 of 1 under way: #9"
fresh; meanwhile "a commit on main" 'git -C "$P/shop-dv1" commit -q --allow-empty -m own' "shop-dv1 is no longer free"
fresh; git -C "$P/shop-dv1" branch feat/y; meanwhile "a pull request is opened from another of its branches" 'pull "Refs #9" feat/y' "its branch feat/y has an open pull request, #80"
fresh; meanwhile "a file is changed while GitHub is read" 'echo "echo x > $P/shop-dv1/new" > "$W/then"' "its work tree is not clean: new"
fresh; meanwhile "a commit is made while GitHub is read" 'echo "git -C $P/shop-dv1 commit -q --allow-empty -m own" > "$W/then"' "shop-dv1 is no longer free"
fresh; mkdir -p "$LOCKS"; (exec 8> "$LOCKS/.guard"; flock 8; touch "$W/guarded"; while [ -e "$W/guarded" ]; do sleep 0.1; done) & for _ in $(seq 50); do [ ! -e "$W/guarded" ] || break; sleep 0.1; done
old="$(git -C "$P/shop-dv1" rev-parse HEAD)"; (nx yes shop --issue 5 > "$W/rc") & A=$!; sleep 3; lock 4 shop-dv1 $SL; rm "$W/guarded"; wait $A
expect "a workspace that another launch takes meanwhile is not brought up to date beneath it" "$old 0 shop-dv2|/agent-delivery:fix-issue 5" "$(git -C "$P/shop-dv1" rev-parse HEAD) $(cat "$W/rc") $(ran)"
}

# 7. Two launches at the same moment, each answered at once
section_7() {
fresh; touch "$W/hold"; issue 4 First "$AREA"none | issues
(OUT="$W/a" nx yes shop > "$W/a.rc") & A=$!; (OUT="$W/b" nx yes shop > "$W/b.rc") & B=$!
for _ in $(seq 500); do [ ! -s "$W/a.rc" ] && [ ! -s "$W/b.rc" ] || break; sleep 0.1; done; rm "$W/hold"; wait $A $B   # the session lasts until the other launch has ended
expect "two launches: one starts" "0 1" "$(sort "$W/a.rc" "$W/b.rc" | paste -sd ' ' -)"; expect "two launches: one session" 1 "$(grep -c . "$W/claude.runs")"
cat "$W/a" "$W/b" > "$W/out"; holds "two launches: the other one says it" "#4 is taken"
}

# 8. A workspace whose identity comes through doppler
section_8() {
fresh; git clone -q "$W/origin.git" "$P/till-dv1"; expect "doppler: started" "0 till-dv1|/agent-delivery:fix-issue 4" "$(nx yes till) $(ran)"
expect "doppler: every call without its fallback" "" "$(grep -v "^run --no-fallback --project project --config prd -- " "$W/doppler.calls")"
}

"section_$1"
echo "== $pass passed, $fail failed"
[ "$fail" -eq 0 ]
