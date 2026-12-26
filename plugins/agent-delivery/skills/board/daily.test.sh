#!/usr/bin/env bash
# Tests daily.sh (issue #47): the board, then the sheet of each pull request that waits for the maintainer, against a stand-in for gh that
# answers reads alone. No network, no token.
#
#   bash plugins/agent-delivery/skills/board/daily.test.sh   # from the repository root
set -u
HERE="$(cd "$(dirname "$(realpath "$0")")" && pwd)"
W="$(mktemp -d)"; W="$(realpath "$W")"; trap 'rm -rf "${W:?}"' EXIT
pass=0; fail=0
expect() { if [ "$2" = "$3" ]; then echo "PASS $1"; pass=$((pass+1)); else printf 'FAIL %s\n  expected: %q\n  got:      %q\n' "$1" "$2" "$3"; fail=$((fail+1)); fi; }
holds() { case "$3" in *"$2"*) echo "PASS $1"; pass=$((pass+1)) ;; *) printf 'FAIL %s\n  not found: %q\n  in: %s\n' "$1" "$2" "$3"; fail=$((fail+1)) ;; esac; }
export GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null; unset CLAUDE_PROJECT_DIR AGENT_PROFILE
mkdir -p "$W/bin"
cat > "$W/bin/gh" <<'G'
#!/usr/bin/env bash
echo "$*" >> "$W/gh.log"
[ "$1" = api ] || exit 1; shift
slurp=0; q=""; path=""
while [ $# -gt 0 ]; do case "$1" in --method) [ "$2" = GET ] || exit 1; shift 2 ;; --paginate) shift ;; --slurp) slurp=1; shift ;; --jq) q="$2"; shift 2 ;; -*) exit 1 ;; *) path="$1"; shift ;; esac; done
path="${path/\{owner\}\/\{repo\}/o/r}"; f="$W/api/$(sed -E 's/\?.*//; s#/#_#g' <<< "$path").json"
[ ! -e "$W/no-login" ] || { echo "To get started with GitHub CLI, please run:  gh auth login" >&2; exit 4; }
[ -f "$f" ] || { echo "gh: Resource not accessible by integration (HTTP 403)" >&2; exit 1; }
[[ "$path" != */timeline* ]] || [ ! -f "$W/api/later" ] || cp "$W/api/later" "$W/api/repos_o_r_pulls_8.json"   # it changes while it is read
if [ "$slurp" = 1 ]; then jq '[.]' "$f"; elif [ -n "$q" ]; then jq -r "$q" "$f"; else cat "$f"; fi
G
chmod +x "$W/bin/gh"; export W
put() { cat > "$W/api/$(sed 's#/#_#g' <<< "$1").json"; }
edit() { local f; f="$W/api/$(sed 's#/#_#g' <<< "$1").json"; jq "$2" "$f" > "$W/e" && cp "$W/e" "$f"; }
git init -q -b main "$W/p"; mkdir "$W/p/.claude"
SHA=2222222222222222222222222222222222222222
BODY=$'## Summary\n\nx\n\n## To weigh before merging\n\n<!-- ten lines -->\nNothing.\n\n## Closing\n\nCloses #5\n'
record() { # <jq edit of the record>: the comment that the run posted
  jq -n '{schema: "run-record/1", run_id: "a-1", issue: 5, started_at: "2026-01-01T09:00:00Z", ended_at: "2026-01-01T10:10:00Z", outcome: "pr-opened", pull_request: 8, stop_reason: null,
    codex: {calls: [{step: "plan", cycle: 1, exit: 0, blocking: 0}, {step: "diff", cycle: 1, exit: 0, blocking: 1}, {step: "diff", cycle: 2, exit: 0, blocking: 0}]},
    claude_reviews: [{step: "plan", cycle: 1, seconds: 9}, {step: "diff", cycle: 1, seconds: 9}, {step: "diff", cycle: 2, seconds: 9}], steps: []}' | jq "$1" > "$W/r"
  jq -n --rawfile r "$W/r" '{id: 1, issue_url: "https://x.invalid/issues/5", user: {login: "bot"}, created_at: "2026-01-01T10:10:05Z", body: "Run record: pr-opened #8 on #5\n\n```json\n\($r)\n```"}'
}
fresh() { # one pull request that may be merged on its sheet
  rm -rf "${W:?}/api"; mkdir "$W/api"; : > "$W/gh.log"
  jq -n '{schema: "agent-profile/1", repository: "o/r", logins: {agent: "bot", maintainer: "maint"}, decisions_index: "d.md",
    issues: {convention: "c.md", classification: "labels", labels: []}, protected_paths: [{class: 6, patterns: ["CLAUDE.md"]}], verification: [{paths: ["**"], commands: ["true"]}],
    run_bounds: {attempts_per_issue: 2, main_moved_free_stops_per_issue: 2, minutes_per_run: 9, minutes_per_codex_review: 9},
    sensitive_areas: [{paths: ["auth/**"], stake: "who signs in"}], critical_areas: [{paths: ["money/**"], stake: "what is paid"}],
    risk_classes: [{class: 4, patterns: ["db/**"]}, {class: 1, patterns: ["docs/**"]}]}' > "$W/p/.claude/agent-profile.json"
  echo '{"default_branch": "main"}' | put repos/o/r; echo '{"sha": "abcdef1234"}' | put repos/o/r/commits/main; echo '{"workflow_runs": []}' | put repos/o/r/actions/runs
  jq -n --arg s "$SHA" --arg b "$BODY" '{number: 8, title: "feat: x", html_url: "https://x.invalid/8", state: "open", draft: false, labels: [], body: $b, created_at: "2026-01-01T10:09:00Z",
    base: {ref: "main"}, head: {ref: "feat/x", sha: $s}, user: {login: "bot"}, changed_files: 2, merged_by: null}' > "$W/pull"
  put repos/o/r/pulls/8 < "$W/pull"; jq -s . "$W/pull" | put repos/o/r/pulls; jq -n '[{number: 8, pull_request: {}, labels: []}]' | put repos/o/r/issues
  files src/a.ts docs/b.md
  jq -n '[{commit: {committer: {date: "2026-01-01T10:08:00Z"}, message: "feat: x"}, parents: [{}]}]' | put repos/o/r/pulls/8/commits
  echo '{"check_runs": [{"id": 1, "name": "build", "status": "completed", "conclusion": "success", "html_url": "u"}]}' | put "repos/o/r/commits/$SHA/check-runs"
  echo '{"check_suites": [{"status": "completed", "latest_check_runs_count": 1}]}' | put "repos/o/r/commits/$SHA/check-suites"
  echo '[{"type": "required_status_checks", "parameters": {"required_status_checks": [{"context": "build"}]}}]' | put repos/o/r/rules/branches/main
  echo '{"protected": true, "protection": {"required_status_checks": {"contexts": []}}}' | put repos/o/r/branches/main
  record . | jq -s . | put repos/o/r/issues/comments
  echo '{"statuses": []}' | put "repos/o/r/commits/$SHA/status"; echo '[{"event": "committed"}]' | put repos/o/r/issues/8/timeline; policy
}
policy() { jq -n --arg c "$(base64 -w0 "$W/p/.claude/agent-profile.json")" '{content: $c}' | put repos/o/r/contents/.claude/agent-profile.json; }   # that of main
files() { printf '%s\n' "$@" | jq -R '{filename: .}' | jq -s . | put repos/o/r/pulls/8/files; edit repos/o/r/pulls/8 ".changed_files = $#"; }
daily() { ( cd "$W/p" && PATH="$W/bin:$PATH" bash "$HERE/daily.sh" "$@" 2>&1; echo "exit $?" ); }
reads() { local o; o="$(daily)"; holds "$1" "Read the diff: " "$o"; holds "$1: why" "$2" "$(grep -A9 'Read the diff: ' <<< "$o")"; }

fresh; out="$(daily)"
expect "a sheet that is enough" "exit 0" "$(tail -n 1 <<< "$out")"
holds "the board comes first" $'o/r at abcdef1\n\nWaits for you (1)\n  #8' "$out"
holds "the sheet says so" "You may merge on this sheet, at ${SHA:0:7}." "$out"
holds "its class, and the file that gives it" "class 3: src/a.ts" "$out"
holds "the issue that it closes" "  issue: #5" "$out"
holds "its checks" "1 check runs: 1 passed" "$out"
holds "the required ones" "required: build, passed" "$out"
holds "its reviews" "diff cycle 2" "$out"
holds "what the record does not hold is said" "not in the record" "$out"
holds "what to weigh" "to weigh: nothing" "$out"

fresh; files CLAUDE.md; reads "class 6" "class 6 (CLAUDE.md)"
fresh; files db/1.sql; reads "class 4" "class 4 (db/1.sql)"
fresh; jq 'del(.risk_classes)' "$W/p/.claude/agent-profile.json" > "$W/x" && cp "$W/x" "$W/p/.claude/agent-profile.json"; policy; reads "a class that the profile does not give" "the class of docs/b.md is not known"
fresh; files src/a.ts auth/b.ts; reads "a sensitive area" "auth/b.ts is in a sensitive or critical area"
fresh; files src/a.ts money/b.ts; reads "a critical area" "money/b.ts is in a sensitive or critical area"
fresh; files src/a.ts; edit repos/o/r/pulls/8/files '.[0].previous_filename = "auth/a.ts"'; reads "a file moved out of an area" "auth/a.ts is in a sensitive"
fresh; edit repos/o/r/pulls/8 '.changed_files = 3'; reads "files that were not all read" "its files could not all be read"
fresh; rm "$W/api/repos_o_r_pulls_8_files.json"; reads "files that cannot be read" "its files could not all be read"
fresh; echo '[{"type": "required_status_checks", "parameters": {"required_status_checks": [{"context": "e2e"}]}}]' | put repos/o/r/rules/branches/main; reads "a required check that has not reported" "required check e2e: not seen"
fresh; edit repos/o/r/branches/main '.protection.required_status_checks.contexts = ["old"]'; reads "a check that the branch protection requires" "required check old: not seen"
fresh; rm "$W/api/repos_o_r_rules_branches_main.json"; reads "required checks that cannot be read" "which checks are required could not be read"
fresh; rm "$W/api/repos_o_r_commits_${SHA}_check-runs.json"; reads "checks that cannot be read" "not every check has passed, or they could not be read"
fresh; edit "repos/o/r/commits/$SHA/check-runs" '.check_runs[0].conclusion = "failure"'; echo '[]' | put repos/o/r/check-runs/1/annotations; reads "a check that failed" "not every check has passed"
fresh; edit "repos/o/r/commits/$SHA/check-runs" '.check_runs[0].status = "in_progress"'
expect "a pull request whose checks run is not ready: no sheet" 0 "$(daily | grep -cE 'Read the diff|You may merge')"
weigh() { edit repos/o/r/pulls/8 ".body |= sub(\"Nothing\\\\.\"; \"$1\")"; }
fresh; weigh "- Set X before merging"; reads "something to weigh" 'something is written under "To weigh before merging"'; holds "what to weigh is shown" "    - Set X before merging" "$(daily)"
fresh; weigh ""; reads "an empty section says nothing" '"To weigh before merging" is missing or empty'
fresh; edit repos/o/r/pulls/8 '.body = "x"'; reads "no such section" '"To weigh before merging" is missing or empty'
fresh; for k in repos/o/r/pulls/8; do edit $k '.draft = true'; done; edit repos/o/r/pulls '.[0].draft = true'; reads "a draft" "it is a draft"
rec() { fresh; record "$2" | jq -s . | put repos/o/r/issues/comments; reads "$1" "$3"; }
rec "Codex left something open" '.codex.calls[-1].blocking = 2' "the second reviewer left 2 finding(s) open"
rec "Codex failed at the end" '.codex.calls += [{step: "diff", cycle: 2, exit: 6, blocking: null}]' "the last call to the second reviewer did not end"
rec "a blocking count that was not read" '.codex.calls[-1].blocking = null' "what the second reviewer left open is not in the record"
rec "Codex never read the diff" '.codex.calls |= .[:1]' "the second reviewer did not read the diff"
rec "calls not read" '.codex.calls = null' "the second reviewer did not read the diff"
rec "the subagent did not read the last cycle" '.claude_reviews |= .[:2]' "the first reviewer's review of diff cycle 2 is not in the record"
rec "the subagent's review did not end" '.claude_reviews[-1].seconds = null' "the first reviewer's review of diff cycle 2 is not in the record"
fresh; record '.pull_request = 9' | jq -s . | put repos/o/r/issues/comments; for k in "" /commits /files; do cp "$W/api/repos_o_r_pulls_8${k/\//_}.json" "$W/api/repos_o_r_pulls_9${k/\//_}.json"; done; reads "the record of another pull request" "no run record names it"
fresh; echo '[]' | put repos/o/r/issues/comments; reads "no record" "no run record names it"
fresh; edit repos/o/r/issues/comments '.[0].user.login = "stranger"'; reads "a record by a stranger" "no run record names it"
fresh; rm "$W/api/repos_o_r_issues_comments.json"; reads "records that cannot be read" "the run records could not be read"
fresh; edit repos/o/r/issues/comments '. + [{id: 2, issue_url: "https://x.invalid/issues/5", user: {login: "bot"}, created_at: "2026-01-01T10:00:00Z", body: "Run stopped: review"}]'; reads "a stop before it was opened" "its run declared a stop (review)"
fresh; edit repos/o/r/pulls/8/commits '. + [{commit: {committer: {date: "2026-01-02T00:00:00Z"}, message: "fix"}, parents: [{}]}]'; reads "a commit after the run" "it holds a commit that no reviewer is known to have read"
fresh; edit repos/o/r/pulls/8/commits '. + .'; reads "two commits of the run" "it holds a commit that no reviewer is known to have read"
fresh; echo '[{"event": "head_ref_force_pushed"}]' | put repos/o/r/issues/8/timeline; reads "a commit replaced since" "its commit was replaced since it was opened"
fresh; rm "$W/api/repos_o_r_issues_8_timeline.json"; reads "a timeline that cannot be read" "whether its commit was replaced could not be read"
fresh; jq '.critical_areas[0].paths = ["src/**"]' "$W/p/.claude/agent-profile.json" > "$W/x"; jq -n --arg c "$(base64 -w0 "$W/x")" '{content: $c}' | put repos/o/r/contents/.claude/agent-profile.json; reads "the areas are those of main, not of the clone" "src/a.ts is in a sensitive or critical area"
fresh; rm "$W/api/repos_o_r_contents_.claude_agent-profile.json.json"; reads "the profile of main that cannot be read" "the profile of main could not be read"
fresh; edit repos/o/r/pulls/8 '.base.ref = "release"'; echo '[]' | put repos/o/r/rules/branches/release; echo '{}' | put repos/o/r/branches/release; reads "another base branch" "it goes into release, whose profile was not read"
fresh; jq '.base.ref = "release"' "$W/api/repos_o_r_pulls_8.json" > "$W/api/later"; reads "another base while it was read" "it changed while it was read"
fresh; jq '.head.sha = "3333333333333333333333333333333333333333"' "$W/api/repos_o_r_pulls_8.json" > "$W/api/later"; reads "another commit while it was read" "it changed while it was read"
need() { fresh; echo "[{\"type\": \"required_status_checks\", \"parameters\": {\"required_status_checks\": [{\"context\": \"build\", \"integration_id\": $1}]}}]" | put repos/o/r/rules/branches/main; edit "repos/o/r/commits/$SHA/check-runs" '.check_runs[0].app = {id: 7}'; }
need 9; reads "a required check by another App" "required check build: not seen"
need 7; holds "a required check by its App" "You may merge" "$(daily)"
fresh; edit repos/o/r/branches/main '.protection.required_status_checks.checks = [{context: "build", app_id: 9}]'; reads "the App that the branch protection names" "required check build: not seen"
for l in "Draft for the maintainer's arbitration (ADR-ORG-010 §5): open P1 findings below." "Disagreement carried (ADR-ORG-017 §4): x" "A point of this run waits for the maintainer."; do
  fresh; L="$l" jq '.body = env.L + "\n\n" + .body' "$W/api/repos_o_r_pulls_8.json" > "$W/x"; cp "$W/x" "$W/api/repos_o_r_pulls_8.json"; reads "its body: ${l:0:24}" "its body says that a point is left open"; done

fresh; echo '[]' | put repos/o/r/pulls; echo '[]' | put repos/o/r/issues; out="$(daily)"; holds "nothing is ready: said" "No pull request waits for you." "$out"; expect "nothing is ready: exit 0" "exit 0" "$(tail -n 1 <<< "$out")"
fresh; out="$(cd "$W" && PATH="$W/bin:$PATH" bash "$HERE/daily.sh" "$W/p" "$W/p" 2>&1)"; expect "two products, from elsewhere" 2 "$(grep -c "You may merge" <<< "$out")"
fresh; rm "$W/api/repos_o_r_pulls.json"; expect "a board that cannot be read" "exit 2" "$(daily | tail -n 1)"
expect "usage" "exit 2" "$(daily --post | tail -n 1)"
expect "the checkout is as it was" "?? .claude/" "$(git -C "$W/p" status --porcelain)"

# No identity: the command to type is that of the sheets, not of the board (atseandco/agent-delivery#48)
fresh; touch "$W/no-login"; echo "shop $W/p app" > "$W/table"
expect "no identity: the command to type" $'board: no GitHub identity here. Type: claude-agent daily shop\nexit 2' \
  "$(cd "$W/p" && AGENT_DELIVERY_WORKSPACES="$W/table" PATH="$W/bin:$PATH" bash "$HERE/daily.sh" 2>&1; echo "exit $?")"
rm "$W/no-login"

echo "== $pass passed, $fail failed"
[ "$fail" -eq 0 ]
