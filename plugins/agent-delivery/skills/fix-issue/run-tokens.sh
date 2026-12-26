#!/usr/bin/env bash
#
# Where the Claude tokens of a session went (issue #46), from its transcript on this computer. It calls no model and writes nothing.
#
#   run-tokens.sh [--json] [--from <epoch>] [--to <epoch>] [--top <n>] <session id | transcript.jsonl>
#       for each step of the skill, and for each subagent: its requests, and their input, cache read, cache write (of it, what is
#       written for an hour) and output tokens; then what entered the context, by tool, and the largest of it. --from and --to keep
#       the requests of one run, --top the number of the largest, 20 by default.
#
# It prints numbers, and names of tools, of known programs, of scripts, of subagents and of models: never a text of the transcript, a
# path, an argument or the name of another program ("Bash other").
#
# The steps are seen in the commands, by the rules of hooks/run-watch.jq; what comes before /fix-issue, or a session without it,
# is the step 0, "session". A size is in bytes of text. What the context holds beside it (the system prompt, the tools, CLAUDE.md)
# is in no result: "context at first" counts it. A transcript is Claude Code's own file, whose format may change: what cannot be read is said, never
# counted as zero.
#
# Exit codes: 0, read; 1, no such session, or no request to count; 2, usage.
set -uo pipefail
HERE="$(dirname "$(realpath "$0")")"
usage() { echo "run-tokens: usage: run-tokens.sh [--json] [--from <epoch>] [--to <epoch>] [--top <n>] <session id | transcript.jsonl>" >&2; exit 2; }

json=false; from=null; to=null; top=20; target=""
while [ $# -gt 0 ]; do
  case "$1" in
    --json) json=true ;;
    --from|--to|--top) [[ "${2:-}" =~ ^[0-9]{1,12}$ ]] || usage; printf -v "${1#--}" '%s' "$((10#$2))"; shift ;;
    -*) usage ;;
    *) [ -z "$target" ] || usage; target="$1" ;;
  esac; shift
done
[ -n "$target" ] || usage
if [[ "$target" == *.jsonl ]]; then f="$target"
else
  [[ "$target" =~ ^[A-Za-z0-9_-]+$ ]] || usage
  f="$(find "${CLAUDE_CONFIG_DIR:-$HOME/.claude}/projects" -mindepth 2 -maxdepth 2 -name "$target.jsonl" -type f 2> /dev/null | head -n 1)"
fi
[ -n "$f" ] && [ -r "$f" ] || { echo "run-tokens: no transcript of this session on this computer" >&2; exit 1; }

# What is needed of each line, one object a line: the texts stay behind, but for the commands and the beginning of an answer, which say the step.
# These may hold anything: they go from one jq to the next through a pipe, never to a file. The last line says that all was read
CUT='
  def words: if type == "string" then . elif type == "array" then map(if type == "string" then . else .text? // "" end) | join("") else "" end;
  def when: .timestamp | capture("^(?<d>[^.Z]+)(\\.(?<f>[0-9]+))?") | (.d + "Z" | fromdate) + ("0." + (.f // "0") | tonumber);
  (try fromjson catch {type: "unreadable"}) | select(type == "object")
  | if .type == "unreadable" then {kind: "unreadable"}
    elif .type == "assistant" and (.message.usage | type) == "object" then
      {kind: "assistant", at: when, cwd, id: .message.id, model: (.message.model // "" | if test("^[A-Za-z0-9<>._:/@-]{1,80}$") then . else "other" end), usage: .message.usage,
       calls: [ .message.content[]? | select(.type == "tool_use") | {id, name, input: (.input | {command, file_path, notebook_path, skill})} ]}
    elif .type == "user" then (.message.content | if type == "string" then [{type: "text", text: .}] else . end) as $c
      | {kind: "user", at: when, meta: (.isMeta == true), summary: (.isCompactSummary == true),
         run: any($c[]; .type == "text" and (.text | test("<command-name>/([^<]*:)?fix-issue</command-name>"))),
         results: [ $c[] | select(.type == "tool_result") | (.content | words) as $t | {id: .tool_use_id, bytes: ($t | utf8bytelength), head: $t[:4000]} ],
         texts: [ $c[] | select(.type == "text") | {bytes: (.text | utf8bytelength), skill: (.text | startswith("Base directory for this skill"))} ]}
    elif .type == "system" and .subtype == "compact_boundary" then {kind: "compaction", at: when}
    else empty end'
cut_lines() { jq -cR "$CUT" "$1" 2> /dev/null && echo '{"kind":"end"}'; }
# One object a subagent, then the end, once each of them was read whole: a subagent that is missing would make the totals look right
subagents() {
  local s agent
  if [ -d "${f%.jsonl}/subagents" ]; then
    while IFS= read -r -d '' s; do
      agent="$(jq -r '.skillName // empty' "${s%.jsonl}.forked-skill.json" 2> /dev/null)"
      [ -n "$agent" ] || agent="$(jq -r '.agentType // empty' "${s%.jsonl}.meta.json" 2> /dev/null)"
      [[ "$agent" =~ ^[A-Za-z0-9:_-]{1,80}$ ]] || agent=other
      cut_lines "$s" | jq -sc --arg a "$agent" '{agent: $a, whole: any(.[]; .kind == "end"), lines: map(select(.kind == "assistant") | del(.calls[].input))}' || return 1
    done < <(find "${f%.jsonl}/subagents" -name 'agent-*.jsonl' -type f -print0 | sort -z)
    wait "$!" || return 1
  fi
  echo '{"end": true}'
}

out="$(jq -n -c -L "$HERE" -L "$HERE/../../hooks" --slurpfile main <(cut_lines "$f") --slurpfile subs <(subagents) --arg session "$(basename "$f" .jsonl)" \
  --argjson from "$from" --argjson to "$to" --argjson top "$top" 'include "run-tokens";
  if any($main[]; .kind == "end") and $subs[-1].end == true and all($subs[:-1][]; .whole) then
    {session: $session, main: $main, subagents: $subs[:-1], from: $from, to: $to, top: $top, unreadable: ([ $main[] | select(.kind == "unreadable") ] | length)} | report
  else error("not whole") end' 2> /dev/null)" \
  || { echo "run-tokens: this transcript cannot be read: its format is not the one known" >&2; exit 1; }
[ "$out" != null ] || { echo "run-tokens: no request to count" >&2; exit 1; }
if $json; then printf '%s\n' "$out"; else printf '%s\n' "$out" | jq -r -L "$HERE" -L "$HERE/../../hooks" 'include "run-tokens"; page'; fi
