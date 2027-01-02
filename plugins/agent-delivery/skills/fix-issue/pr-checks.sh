#!/usr/bin/env bash
# The pull request that a run has opened, and its checks (issues #23 and #90). Nothing here waits for a check, and
# nothing changes GitHub. SKILL.md, step 10, says when the first form runs.
#
#   pr-checks.sh --opened <pull request number>
#                              notes, for the run of the session, that its pull request is open, in .claude/logs/runs/<session>.opened, from
#                              which hooks/run-bounds.sh knows that no stop is to be declared any more. It asks GitHub nothing
#   pr-checks.sh --now <pull request number> [<required check>...]   the checks of its last commit as they are, without noting anything for a run
#                              (the maintainer, and skills/board/daily.sh, issue #47); then, for each name given, "required: <name>, passed", "not passed"
#                              or "not seen". "@<App id>:<name>" needs a check run of that App. A commit status of the
#                              name counts too: it may fail either form, and stands alone for a bare name only. When the statuses could not be read, each one is "not seen"; when the checks
#                              could not be read, nothing is said of them
#
# Printed by --now: one line with the pull request, its commit and the counts; then "failed: <check>, <conclusion>,
# <page>" with, under each, its annotations, "  <file>:<line> <title>" (the first line of the message
# when it has no title); then "still running: <check>, <status>" for each one that has not finished. In the line of
# counts, which daily.jq reads, "at the bound" says that something has still to end. A conclusion other than success,
# neutral and skipped is a failure. Each read is made once; when one fails, as with a token without the permission: one line that says so.
#
# Exit 0 whatever the checks are, unreadable included, since nothing stops on them; 2 on usage, and when --opened cannot write its note.
#
# Endpoints: "List check runs for a Git reference" and "List check run annotations"
# (https://docs.github.com/en/rest/checks/runs), "List check suites for a Git reference"
# (https://docs.github.com/en/rest/checks/suites). A GitHub App needs the repository permission
# Checks: read for them on a private repository
# (https://docs.github.com/en/rest/authentication/permissions-required-for-github-apps). Commit statuses, another API
# (https://docs.github.com/en/rest/commits/statuses), are read only for the names given.
# A suite tells that a workflow still has a job to start, whose check run does not exist yet; an App that is
# installed and runs no check leaves a suite queued for ever, with no check run: that one is not counted.

set -euo pipefail

die() { echo "pr-checks: $1" >&2; exit 2; }
form="${1:-}"; [ $# -eq 0 ] || shift
{ [ "$form" = --opened ] && [ $# -eq 1 ]; } || { [ "$form" = --now ] && [ $# -ge 1 ]; } \
  || die "usage: pr-checks.sh --opened <pull request number> | --now <pull request number> [<required check>...]"
case "$1" in ''|*[!0-9]*) die "not a pull request number: $1" ;; esac
pr="$1"; shift

if [ "$form" = --opened ]; then
  session="${CLAUDE_CODE_SESSION_ID:-}"
  [[ "$session" =~ ^[A-Za-z0-9_-][A-Za-z0-9._-]*$ ]] || die "#$pr is not noted as open: no usable session id in CLAUDE_CODE_SESSION_ID"
  state="${CLAUDE_PROJECT_DIR:-$(git rev-parse --show-toplevel 2>/dev/null || pwd)}/.claude/logs/runs"; note="$state/$session.opened"
  # In one step: the hook may read at any moment
  { mkdir -p "$state" && echo "#$pr" > "$note.new" && mv -fT "$note.new" "$note"; } 2>/dev/null || die "#$pr is not noted as open: cannot write $note"
  echo "opened: #$pr is noted, no stop is declared any more"
  exit 0
fi

T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
why() { head -n 1 "$T/err" | tr -d '[:cntrl:]'; }
# read_ <file> <path>: every page of a read, as a list
read_() { gh api --paginate "$2" > "$T/raw" 2> "$T/err" && jq -s . "$T/raw" > "$1" 2> "$T/err"; }
unread() { echo "checks: ${url:-pull request #$pr}: not read, $(why). Look at them on the pull request; nothing stops."; exit 0; }

url=""
read_ "$T/pull" "repos/{owner}/{repo}/pulls/$pr" || unread
url="$(jq -r '.[0].html_url' "$T/pull")"; sha="$(jq -r '.[0].head.sha' "$T/pull")"
{ read_ "$T/runs" "repos/{owner}/{repo}/commits/$sha/check-runs?per_page=100" \
  && read_ "$T/suites" "repos/{owner}/{repo}/commits/$sha/check-suites?per_page=100"; } || unread
jq '[.[].check_runs[]] | unique_by(.id)' "$T/runs" > "$T/all"
total="$(jq length "$T/all")"
open="$(jq -n --slurpfile r "$T/all" --slurpfile s "$T/suites" '[$r[0][], ($s[0][].check_suites[] | select((.latest_check_runs_count // 0) > 0)) | select(.status != "completed")] | length')"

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
