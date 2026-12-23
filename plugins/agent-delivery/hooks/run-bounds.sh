#!/usr/bin/env bash
# Duration bound of an agent run (issue #370). Claude Code runs it as a hook of the
# agent-delivery plugin (hooks/hooks.json), with the hook's JSON input on stdin:
#
#   run-bounds.sh session-start   SessionStart: notes when the run started
#   run-bounds.sh pre-tool-use    PreToolUse: refuses every tool call once the run has
#                                 lasted minutes_per_run, except the command that
#                                 declares the stop (skills/fix-issue/declare-stop.sh of the plugin)
#
# The limit comes from run_bounds of the repository profile, .claude/agent-profile.json
# (AGENT_PROFILE overrides it, for tests).
# The start of a run is kept per session in .claude/logs/runs/<session_id>.start, which git
# ignores. Nothing here reads the status line.
#
# A missing tool or an unreadable bounds file refuses the tool call (exit 2, message on
# stderr) rather than letting the bound stop acting silently. One command still runs without
# readable bounds: the declared stop with reason "setup", which says that the profile is missing or
# invalid (issue #17).

set -uo pipefail

ROOT="${CLAUDE_PROJECT_DIR:-$(pwd)}"
BOUNDS="${AGENT_PROFILE:-$ROOT/.claude/agent-profile.json}"
STATE="$ROOT/.claude/logs/runs"
PLUGIN="${CLAUDE_PLUGIN_ROOT:-$(cd "$(dirname "$(realpath "$0")")/.." && pwd)}"
STOP_SCRIPT="$PLUGIN/skills/fix-issue/declare-stop.sh"

fail() { echo "run-bounds: $1" >&2; exit 2; }

command -v jq >/dev/null 2>&1 || fail "jq is required to check the run bounds; install it or stop the run"

input="$(cat)"
session="$(jq -r '.session_id // empty' <<<"$input" 2>/dev/null)" || fail "hook input is not JSON"
[ -n "$session" ] || fail "hook input has no session_id"
case "$session" in *[!A-Za-z0-9._-]*) fail "unexpected session_id: $session" ;; esac
start_file="$STATE/$session.start"

note_start() {
  mkdir -p "$STATE" || fail "cannot create $STATE"
  [ -s "$start_file" ] || date +%s > "$start_file" || fail "cannot write $start_file"
}

# declared_stop [<reason>]: is the tool call a single invocation of the script that declares the
# stop, with no shell control character that could chain another command? With <reason>, only for
# that reason. The script's path is the plugin's, quoted or not, alone or after "bash".
declared_stop() {
  local tool cmd rest
  tool="$(jq -r '.tool_name // empty' <<<"$input")"
  cmd="$(jq -r '.tool_input.command // empty' <<<"$input")"
  rest="${cmd#bash }"; rest="${rest#\"$STOP_SCRIPT\"}"; [ "$rest" = "${cmd#bash }" ] && rest="${rest#"$STOP_SCRIPT"}"
  [ "$tool" = "Bash" ] && [ "$rest" != "${cmd#bash }" ] && [[ "$rest" == [[:space:]]* ]] \
    && [[ "$cmd" != *[\;\&\|\`\<\>$'\n']* ]] && [[ "$cmd" != *'$('* ]] || return 1
  [ -z "${1:-}" ] || [[ "$rest" =~ ^[[:space:]]+[0-9]+[[:space:]]+"$1"[[:space:]] ]]
}

case "${1:-}" in
  session-start)
    # A resumed or compacted session keeps the start it already has; a new one gets now.
    note_start
    exit 0
    ;;
  pre-tool-use)
    # Once the run has opened its pull request, which pr-checks.sh notes (issue #23), no stop is declared:
    # one would count as an attempt on an issue whose work is delivered.
    opened="$(head -n 1 "$STATE/$session.opened" 2>/dev/null | tr -cd '#0-9')"
    if [ -n "$opened" ] && declared_stop; then
      jq -n --arg reason "The pull request $opened of this run is open: no stop is declared any more. Say in the conversation what is left, and end." \
        '{hookSpecificOutput: {hookEventName: "PreToolUse", permissionDecision: "deny", permissionDecisionReason: $reason}}'
      exit 0
    fi
    limit="$(jq -er '.run_bounds.minutes_per_run | select(type == "number" and . > 0)' "$BOUNDS" 2>/dev/null)" || {
      declared_stop setup && exit 0
      fail "cannot read a positive minutes_per_run from $BOUNDS. Every tool call is refused except one: in a fix-issue run, declare the stop with $STOP_SCRIPT <issue> setup - - \"<what the repository profile lacks; the maintainer fixes the repository, not the run>\", then report the same in the conversation and stop"
    }
    # A session whose SessionStart hook did not run is bounded from its first tool call.
    note_start
    started="$(cat "$start_file")"
    case "$started" in ''|*[!0-9]*) fail "unreadable start in $start_file" ;; esac
    now="$(date +%s)"
    elapsed=$(( (now - started) / 60 ))
    if awk -v e="$elapsed" -v l="$limit" 'BEGIN { exit !(e < l) }'; then
      exit 0
    fi

    # Past the bound, only the command that declares the stop runs.
    declared_stop && exit 0

    reason="Run bound reached: duration. This run has lasted $elapsed minutes; the limit is $limit minutes (minutes_per_run in the repository profile). Every tool call is now refused except one: declare the stop on the issue with $STOP_SCRIPT <issue> duration \"$elapsed min\" \"$limit min\" \"<what was done: branch, commits, pull request, last step reached>\". Then report the same in the conversation and stop."
    [ -z "$opened" ] || reason="Run bound reached: duration. This run has lasted $elapsed minutes; the limit is $limit minutes (minutes_per_run in the repository profile). Its pull request $opened is open. Declare no stop: say in the conversation what is known of its checks, and end. Every tool call is now refused."
    ends="declares its stop and stops"; [ -z "$opened" ] || ends="has opened $opened, and ends"
    jq -n --arg reason "$reason" --arg msg "Run bound reached: duration $elapsed min, limit $limit min. Tool calls are refused; the run $ends." '{
      systemMessage: $msg,
      hookSpecificOutput: {
        hookEventName: "PreToolUse",
        permissionDecision: "deny",
        permissionDecisionReason: $reason
      }
    }'
    exit 0
    ;;
  *)
    fail "usage: run-bounds.sh session-start|pre-tool-use"
    ;;
esac
