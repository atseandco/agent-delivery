#!/usr/bin/env bash
# Where a fix-issue run is, and whether it goes round in circles (issue #14), observed from its tool calls. Claude Code
# runs it as a PostToolBatch hook of the agent-delivery plugin (hooks/hooks.json), in the background ("async"), with
# the hook's JSON input on stdin: every call of the batch with what it answered, a call that failed or that a guard
# refused included (https://code.claude.com/docs/en/hooks). It declares nothing to the agent, refuses no call and stops
# no run: whatever happens it exits 0 and prints nothing, and its errors go to errors.log beside its state.
#
# The state is <session>.watch.json in .claude/logs/runs/ (RUN_LOG_DIR overrides it, for tests). `run-record.sh expansion`
# creates it when /fix-issue is typed: without it, the session is in no run, and nothing is read. `run-record.sh
# statusline` shows it, and the run record takes its steps and its alerts. A resumed session keeps its own. It holds:
#   run_id, issue, attempt, limit    of the run
#   steps    [{step, name, cycle, began}], in the order seen, a step seen again being a new entry
#   alerts   {<kind>: {count: alerts raised, repeats: the most repetitions seen}}
#   live     the alert to show now, {kind, n, what}, or null. "what" is for the status line of this computer only
#   and what the loops are computed from, numbers that stand for texts: no command, answer or content is kept.
#
# run-watch.jq says which event shows each step, and what a loop is. A subagent's calls (agent_id) are left aside.

set -uo pipefail
shopt -s nullglob

ROOT="${CLAUDE_PROJECT_DIR:-$(pwd)}"
STATE="${RUN_LOG_DIR:-$ROOT/.claude/logs/runs}"
input="$(cat)"
known=("$STATE"/*.watch.json); [ ${#known[@]} -gt 0 ] || exit 0
exec > /dev/null 2>> "$STATE/errors.log" || exit 0
log() { printf '%s run-watch: %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$*" >&2; }

# The session, then the files that the batch edited, one a line; nothing for a subagent
head="$(jq -r 'select(has("agent_id") | not) | (.session_id // "" | select(test("^[A-Za-z0-9._-]+$"))),
  ([ .tool_calls[]? | select(.tool_name | IN("Edit", "Write", "NotebookEdit")) | .tool_input | .file_path // .notebook_path // empty
     | select(test("\n") | not) ] | unique[])' <<<"$input")" || { log "unreadable input"; exit 0; }
[ -n "$head" ] || exit 0
mapfile -t lines <<<"$head"
f="$STATE/${lines[0]}.watch.json"
[ -s "$f" ] || exit 0

# Two batches of a session follow each other, but both hooks may still run
if command -v flock > /dev/null; then exec 9> "$f.lock" && flock -w 5 9 || { log "${f##*/} is locked"; exit 0; }; fi
state="$(< "$f")"
jq -e '(.steps | length) > 0 and (.alerts | type) == "object"' <<<"$state" > /dev/null \
  || { log "${f##*/} is broken: left aside, nothing more is observed of this run"; mv -f "$f" "$f.broken"; exit 0; }

shas='{}'
for p in "${lines[@]:1}"; do
  [ -f "$p" ] && sha="$(sha256sum < "$p")" && shas="$(jq -c --arg p "$p" --arg s "${sha%% *}" '.[$p] = $s' <<<"$shas")"
done
# Only between the branch and the first change: a change that a command made shows in the work tree, not in the call
dirty=false
if [[ "$state" =~ \"now\":3[,}] ]] && [ -n "$(git -C "$ROOT" --no-optional-locks status --porcelain 2> /dev/null | head -n 1)" ]; then dirty=true; fi

new="$(jq -c -L "$(dirname "$(realpath "$0")")" --slurpfile state <(printf '%s' "$state") --argjson shas "$shas" --argjson dirty "$dirty" \
  --arg root "$ROOT" --argjson at "$(date +%s)" 'include "run-watch"; batch($state[0]; $at; $shas; $dirty; $root)' <<<"$input")" \
  && [ -n "$new" ] || { log "a batch of calls was not read"; exit 0; }
printf '%s\n' "$new" > "$f.tmp" && mv -f "$f.tmp" "$f" || log "${f##*/} was not written"
exit 0
