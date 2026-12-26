#!/usr/bin/env bash
# The checks of a pull request that a run has opened (issue #23): waits for those of its last commit, then
# reports them. It reads GitHub and changes nothing there. SKILL.md, step 10, says when it runs.
#
#   pr-checks.sh <pull request number>
#   pr-checks.sh --now <pull request number> [<required check>...]   as they are, without waiting nor noting anything for a run
#                              (skills/board/daily.sh, issue #47); then, for each name given, "required: <name>, passed", "not passed"
#                              or "not seen". "@<App id>:<name>" needs a check run of that App. A commit status of the
#                              name counts too: it may fail either form, and stands alone for a bare name only. When the statuses could not be read, each one is "not seen"; when the checks
#                              could not be read, nothing is said of them
#
# Printed: one line with the pull request, its commit and the counts; then "failed: <check>, <conclusion>,
# <page>" with, under each, its annotations, "  <file>:<line> <title>" (the first line of the message
# when it has no title); then "still running: <check>, <status>" for each one that had not finished at the
# bound. A conclusion other than success, neutral and skipped is a failure. When GitHub refuses the read, as
# to a token without the permission, or ten reads failed in a row, or none worked before the bound: one line that says so.
#
# Exit 0 whatever the checks are, unreadable included, since nothing stops on them; 2 on usage.
#
# Endpoints: "List check runs for a Git reference" and "List check run annotations"
# (https://docs.github.com/en/rest/checks/runs), "List check suites for a Git reference"
# (https://docs.github.com/en/rest/checks/suites). A GitHub App needs the repository permission
# Checks: read for them on a private repository
# (https://docs.github.com/en/rest/authentication/permissions-required-for-github-apps). Commit statuses, another API
# (https://docs.github.com/en/rest/commits/statuses), are read only for the names given with --now.
# A suite tells that a workflow still has a job to start, whose check run does not exist yet; an App that is
# installed and runs no check leaves a suite queued for ever, with no check run: that one is not waited for.
#
# The bound is WAIT, less when the run's own duration bound comes first: the report must be read before the
# hook (hooks/run-bounds.sh) refuses every tool call. The script notes the opened pull request in
# .claude/logs/runs/<session>.opened, from which that hook knows that no stop is to be declared any more.
# PR_CHECKS_WAIT, PR_CHECKS_POLL and PR_CHECKS_NONE override the times, in seconds, for tests.

set -euo pipefail

WAIT="${PR_CHECKS_WAIT:-1800}"   # 30 minutes
POLL="${PR_CHECKS_POLL:-30}"
NONE="${PR_CHECKS_NONE:-180}"    # how long a commit without any check may be about to get one
FAILS=10                         # reads that fail in a row before it gives up: about five minutes
MARGIN=300                       # kept before the run's duration bound

die() { echo "pr-checks: $1" >&2; exit 2; }
now=0; if [ "${1:-}" = --now ]; then now=1; WAIT=0; shift; fi
[ $# -eq 1 ] || { [ "$now" -eq 1 ] && [ $# -gt 1 ]; } || die "usage: pr-checks.sh <pull request number> | --now <pull request number> [<required check>...]"
case "$1" in ''|*[!0-9]*) die "not a pull request number: $1" ;; esac
pr="$1"; shift
ROOT="${CLAUDE_PROJECT_DIR:-$(git rev-parse --show-toplevel 2>/dev/null || pwd)}"
STATE="$ROOT/.claude/logs/runs"
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT

began="$(date +%s)"; deadline=$((began + WAIT))
session="${CLAUDE_CODE_SESSION_ID:-}"; [ "$now" -eq 0 ] || session=""
if [[ "$session" =~ ^[A-Za-z0-9_-][A-Za-z0-9._-]*$ ]]; then
  if mkdir -p "$STATE" 2>/dev/null; then echo "#$pr" > "$STATE/$session.opened" || true; fi
  limit="$(jq -r '.run_bounds.minutes_per_run | select(type == "number" and . > 0) * 60 | floor' "${AGENT_PROFILE:-$ROOT/.claude/agent-profile.json}" 2>/dev/null || true)"
  start="$(CLAUDE_PROJECT_DIR="$ROOT" bash "$(dirname "$(realpath "$0")")/../../hooks/run-bounds.sh" began "$session" || true)"
  if [[ "$limit" =~ ^[0-9]+$ ]] && [[ "$start" =~ ^[0-9]+$ ]] && [ $((start + limit - MARGIN)) -lt "$deadline" ]; then
    deadline=$((start + limit - MARGIN))
  fi
fi

why() { head -n 1 "$T/err" | tr -d '[:cntrl:]'; }
# read_ <file> <path>: every page of a read, as a list. 0; 1 it may work later; 3 GitHub refused it
read_() {
  if gh api --paginate "$2" > "$T/raw" 2> "$T/err" && jq -s . "$T/raw" > "$1" 2> "$T/err"; then return 0; fi
  if grep -qE 'HTTP 40[134]' "$T/err" && ! grep -qi 'rate limit' "$T/err"; then return 3; fi
  return 1
}
unread() { echo "checks: ${url:-pull request #$pr}: not read, $(why). Look at them on the pull request; nothing stops."; exit 0; }
over() { [ "$(date +%s)" -ge "$deadline" ]; }
again() { # <exit of read_>: waits before another read, or gives up
  failed=$((failed + 1))
  if [ "$1" -eq 3 ] || [ "$failed" -ge "$FAILS" ] || over; then unread; fi
  sleep "$POLL"
}

url=""; failed=0
while :; do
  rc=0; read_ "$T/pull" "repos/{owner}/{repo}/pulls/$pr" || rc=$?
  [ "$rc" -ne 0 ] || break
  again "$rc"
done
url="$(jq -r '.[0].html_url' "$T/pull")"; sha="$(jq -r '.[0].head.sha' "$T/pull")"

ended=0
while :; do
  rc=0
  read_ "$T/runs" "repos/{owner}/{repo}/commits/$sha/check-runs?per_page=100" \
    && read_ "$T/suites" "repos/{owner}/{repo}/commits/$sha/check-suites?per_page=100" || rc=$?
  if [ "$rc" -ne 0 ]; then again "$rc"; ended=0; continue; fi
  failed=0
  jq '[.[].check_runs[]] | unique_by(.id)' "$T/runs" > "$T/all"
  total="$(jq length "$T/all")"
  open="$(jq -n --slurpfile r "$T/all" --slurpfile s "$T/suites" '[$r[0][], ($s[0][].check_suites[] | select((.latest_check_runs_count // 0) > 0)) | select(.status != "completed")] | length')"
  # ended twice in a row: a workflow may register its checks a moment after another one has finished
  if [ "$open" -eq 0 ] && { [ "$total" -gt 0 ] || [ $(( $(date +%s) - began )) -ge "$NONE" ]; }; then ended=$((ended + 1)); else ended=0; fi
  if [ "$ended" -ge 2 ] || over; then break; fi
  sleep "$POLL"
done

[ "$total" -gt 0 ] || echo "checks: $url at ${sha:0:7}: no check run"
# What a check prints is text from its own run: on one line, without control characters
CLEAN='def clean: (. // "") | gsub("[[:cntrl:]]+"; " ") | .[:300]; def passed: .conclusion as $c | ["success", "neutral", "skipped"] | index($c) != null;'
[ "$total" -eq 0 ] || jq -r --arg url "$url" --arg sha "${sha:0:7}" --argjson open "$open" "$CLEAN"'
  map(select(.status == "completed")) as $d | (length - ($d | length)) as $r
  | "checks: \($url) at \($sha): \(length) check runs: \($d | map(select(passed)) | length) passed, \($d | map(select(passed | not)) | length) failed, \($r) still running\(if $open > 0 then " at the bound" else "" end)\(if $open > 0 and $r == 0 then ", and a workflow has not finished" else "" end)"' "$T/all"
while IFS=$'\t' read -r id line; do
  [ -n "$id" ] || continue
  printf 'failed: %s\n' "$line"
  if read_ "$T/notes" "repos/{owner}/{repo}/check-runs/$id/annotations?per_page=100"; then
    jq -r "$CLEAN"'add // [] | if length == 0 then "  no annotation" else .[]
      | "  \(.path | clean):\(.start_line) \(if (.title // "") == "" then (.message // "" | split("\n")[0]) else .title end | clean)" end' "$T/notes"
  else echo "  annotations not read: $(why)"; fi
done < <(jq -r "$CLEAN"'.[] | select(.status == "completed" and (passed | not)) | "\(.id)\t\(.name | clean), \(.conclusion | clean), \(.html_url | clean)"' "$T/all")
jq -r "$CLEAN"'.[] | select(.status != "completed") | "still running: \(.name | clean), \(.status | clean)"' "$T/all"
[ $# -eq 0 ] || read_ "$T/statuses" "repos/{owner}/{repo}/commits/$sha/status?per_page=100" || { echo null > "$T/statuses"; echo '[]' > "$T/all"; }
for name in "$@"; do
  app=""; if [[ "$name" =~ ^@([0-9]+):(.+)$ ]]; then app="${BASH_REMATCH[1]}"; name="${BASH_REMATCH[2]}"; fi
  jq -r --arg n "$name" --arg app "$app" --slurpfile s "$T/statuses" "$CLEAN"'map(select(.name == $n and ($app == "" or (.app.id | tostring) == $app)))
      | (if $app != "" and . == [] then . else . + [ $s[0][]?.statuses[]? | select(.context == $n) | {status: "completed", conclusion: .state} ] end) | "required: \($n | clean), " + (if length == 0 then "not seen" elif all(.[]; .status == "completed" and passed) then "passed" else "not passed" end)' "$T/all"
done
