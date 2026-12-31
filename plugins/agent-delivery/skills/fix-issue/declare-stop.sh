#!/usr/bin/env bash
# Declares the stop of a /fix-issue run on its issue (issue #370), as one comment in a
# fixed format that a script counts without AI (attempts.sh) and that the decision inbox
# (step 3 of the agent production system) takes over.
#
#   declare-stop.sh <issue> <reason> <value> <limit> <done>
#
#   reason  attempts | duration | codex-review | review | reviewer-unavailable | setup
#           | main-moved | decision | failure
#           attempts, duration and codex-review are the run bounds of the repository profile;
#           review is the review cap or a disagreement; reviewer-unavailable is a reviewer
#           or its validator that could not run (review.sh exit 6 or 7, issue #445);
#           setup is a repository that lacks what step 1 checks: its profile, missing or
#           invalid, or a required file, missing or incomplete (issue #17);
#           main-moved is the rebase onto origin/main at step 9 stopped on a conflict, main
#           having moved under the branch (issue #465), or bringing the change into a technology that the run
#           was not given (technology.sh, exit 8, atseandco/agent-delivery#82);
#           decision is an open decision or a question only the maintainer or the client
#           can answer; failure is anything else that stops the run.
#   value   what was observed for the bound ("<n> min", "<n> attempts"), or - for no bound
#   limit   the bound's limit ("<n> min"), or - for no bound
#   done    what the run did: branch, commits, pull request, last step reached
#
# The comment, posted on the issue:
#
#   Run stopped: <reason>
#
#   - Value: <value>
#   - Limit: <limit>
#   - Done: <done>
#   - Stopped at: <UTC time>
#
# With reviewer-unavailable only, a line "- To go on: ..." before the last one (issue #23): whether the
# change is uncommitted in the work tree, that what Done names is to be repaired, and that the same
# session then goes on from the refused call, until its duration bound when that can be read.
#
# Its first line alone identifies it; every stop except "attempts",
# "reviewer-unavailable" and "setup" counts as an attempt, and "main-moved" only beyond
# main_moved_free_stops_per_issue (attempts.sh).
# Exit 0 posted, 2 usage error or the post failed, 3 a secret-shaped value or 9 a path of the repository in
# the text (review.sh scan, as in run-plan.sh): nothing is posted, and the same stop is declared again without
# the value, or with the repository root replaced by "."; 15 the text holds a point that is withheld
# (withheld.sh, issue #13): the same stop, declared again without it, is posted.

set -euo pipefail

die() { echo "declare-stop: $1" >&2; exit 2; }

[ $# -eq 5 ] || die "usage: declare-stop.sh <issue> <reason> <value> <limit> <done>"
issue="$1" reason="$2" value="$3" limit="$4" done_text="$5"
case "$issue" in ''|*[!0-9]*) die "issue must be a number: $issue" ;; esac
case "$reason" in attempts|duration|codex-review|review|reviewer-unavailable|setup|main-moved|decision|failure) ;; *) die "unknown reason: $reason" ;; esac
[ -n "$value" ] && [ -n "$limit" ] && [ -n "$done_text" ] || die "value, limit and done must not be empty"

body="$(mktemp)"
trap 'rm -f "$body"' EXIT
printf 'Run stopped: %s\n\n- Value: %s\n- Limit: %s\n- Done: %s\n- Stopped at: %s\n' \
  "$reason" "$value" "$limit" "$done_text" "$(date -u +%Y-%m-%dT%H:%M:%SZ)" > "$body"
if [ "$reason" = reviewer-unavailable ]; then
  root="${CLAUDE_PROJECT_DIR:-$(git rev-parse --show-toplevel 2>/dev/null || pwd)}"; until=""; tree=""
  start="$(CLAUDE_PROJECT_DIR="$root" bash "$(dirname "$(realpath "$0")")/../../hooks/run-bounds.sh" began "${CLAUDE_CODE_SESSION_ID:-none}" 2>/dev/null || true)"
  limit_s="$(jq -r '.run_bounds.minutes_per_run | select(type == "number" and . > 0) * 60 | floor' "${AGENT_PROFILE:-$root/.claude/agent-profile.json}" 2>/dev/null || true)"
  if [[ "$start" =~ ^[0-9]+$ ]] && [[ "$limit_s" =~ ^[0-9]+$ ]]; then
    until=" It can until $(date -u -d "@$((start + limit_s))" +%Y-%m-%dT%H:%MZ), when it reaches its duration bound."
  fi
  if [ -n "$(git -C "$root" status --porcelain 2>/dev/null || true)" ]; then
    tree="the change is uncommitted in the work tree of $(basename "$root"): leave it there. "
  fi
  go="${tree}repair what Done names, then ask the same session to go on from the refused call.$until"
  LINE="- To go on: ${go}" awk '/^- Stopped at: / { print ENVIRON["LINE"] } { print }' "$body" > "$body.new" && mv "$body.new" "$body"
fi

HERE="$(dirname "$(realpath "$0")")"
rc=0; bash "$HERE/review.sh" scan "$body" || rc=$?
[ "$rc" -eq 0 ] || { echo "declare-stop: not posted (review.sh scan exit $rc). Declare the same stop again without the value; for a path (9), with the repository root replaced by ." >&2; exit "$rc"; }
bash "$HERE/withheld.sh" check "$body" || rc=$?
[ "$rc" -eq 0 ] || { echo "declare-stop: not posted (withheld.sh check exit $rc). Declare it again without the point" >&2; exit "$rc"; }
url="$(gh api "repos/{owner}/{repo}/issues/$issue/comments" -F "body=@$body" --jq '.html_url')" \
  || die "could not post the stop on issue #$issue"
echo "declared: $url"
