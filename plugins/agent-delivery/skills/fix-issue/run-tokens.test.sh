#!/usr/bin/env bash
# Tests run-tokens.sh (issue #46): the tokens of a session per step of the skill and per subagent, and what its tools returned, from a
# transcript made here. Every text of it holds the word SECRET, which nothing printed may hold.
#
#   bash plugins/agent-delivery/skills/fix-issue/run-tokens.test.sh   # from the repository root
set -u
HERE="$(cd "$(dirname "$(realpath "$0")")" && pwd)"
T="$HERE/run-tokens.sh"
W="$(mktemp -d)"; trap 'rm -rf "$W"' EXIT
pass=0; fail=0
is() { if [ "$2" = "$3" ]; then echo "PASS $1"; pass=$((pass+1)); else printf 'FAIL %s\n  expected: %s\n  got:      %s\n' "$1" "$2" "$3"; fail=$((fail+1)); fi; }
ok() { if eval "$2"; then echo "PASS $1"; pass=$((pass+1)); else echo "FAIL $1"; fail=$((fail+1)); fi; }

P="$W/projects/-repo"; mkdir -p "$P/s1/subagents"; F="$P/s1.jsonl"; : > "$F"; n=0
stamp() { date -u -d "@$((1767225600 + n))" +%Y-%m-%dT%H:%M:%S.500Z; }   # 2026-01-01T00:00:00Z, one second a line
line() { n=$((n+1)); jq -c --arg t "$(stamp)" '. + {timestamp: $t, cwd: "/repo"}' >> "${OUT:-$F}"; }
said() { line < <(jq -cn --arg x "$1" '{type: "user", message: {role: "user", content: $x}}'); }
# req <id> <input> <cache read> <cache write 5m> <cache write 1h> <output> [<tool> <input>]...: a request, on one line per block, as Claude Code
# writes it, the usage repeated on each
req() { local id="$1" u; u="$(jq -cn --argjson i "$2" --argjson r "$3" --argjson a "$4" --argjson b "$5" --argjson o "$6" \
    '{input_tokens: $i, cache_read_input_tokens: $r, cache_creation_input_tokens: ($a + $b), cache_creation: {ephemeral_5m_input_tokens: $a, ephemeral_1h_input_tokens: $b}, output_tokens: $o}')"; shift 6
  line < <(jq -cn --arg id "$id" --argjson u "$u" '{type: "assistant", message: {id: $id, model: "m-1", content: [{type: "text", text: "SECRET thought"}], usage: $u}}')
  local k=0; while [ $# -gt 0 ]; do k=$((k+1))
    line < <(jq -cn --arg id "$id" --argjson u "$u" --arg n "$1" --argjson in "$2" --arg t "$id-$k" '{type: "assistant", message: {id: $id, model: "m-1", content: [{type: "tool_use", id: $t, name: $n, input: $in}], usage: $u}}'); shift 2; done; }
res() { line < <(jq -cn --arg t "$1" --arg c "$2" '{type: "user", message: {role: "user", content: [{type: "tool_result", tool_use_id: $t, content: $c}]}}'); }
bash_in() { jq -cn --arg c "$1" '{command: $c}'; }
R=/plug/skills/fix-issue/review.sh

req m0 1 10 0 5 2                                                                        # before the run
said '<command-name>/agent-delivery:fix-issue</command-name> <command-args>9 SECRET</command-args>'
line < <(jq -cn '{type: "user", isMeta: true, message: {role: "user", content: [{type: "text", text: "Base directory for this skill: /plug SECRET"}]}}')
START="$((1767225600 + n))"
req m1 3 100 0 50 7 Bash "$(bash_in 'gh issue view 9')"; res m1-1 "SECRET issue"
req m2 1 150 0 20 9 Bash "$(bash_in "$R noids /s/SECRET.md")" Read '{"file_path": "/repo/SECRET.md"}'; res m2-1 ""; res m2-2 "SECRET$(printf 'x%.0s' $(seq 994))"
req m3 1 170 0 30 5 Bash "$(bash_in "$R scan /s/plan-c1-claude.in")"; res m3-1 "é"
req m4 1 200 0 10 5 Agent '{"subagent_type": "agent-delivery:reviewer", "prompt": "SECRET"}' Bash "$(bash_in "$R codex /s/plan-c1-codex.in x y z")"; res m4-1 "SECRET verdict"; res m4-2 "SECRET"
OUT="$P/s1/subagents/agent-a1.jsonl"; echo '{"agentType": "agent-delivery:reviewer", "description": "SECRET"}' > "${OUT%.jsonl}.meta.json"
req a1 2 0 400 0 60 Read '{"file_path": "/s/SECRET"}'; res a1-1 "SECRET"; req a2 2 400 100 0 40; unset OUT
req m5 1 210 0 10 5 Bash "$(bash_in 'git push origin feat/SECRET')"; res m5-1 "PreToolUse:Bash hook error: Run guard: no SECRET"   # refused: shows no step
line < <(jq -cn '{type: "system", subtype: "compact_boundary", content: "SECRET"}')
line < <(jq -cn '{type: "user", isCompactSummary: true, message: {role: "user", content: "SECRET summary"}}')
req m6 1 0 0 90 5 Bash "$(bash_in 'git switch -c feat/SECRET')"; res m6-1 ""
req m7 1 90 0 5 5 Bash "$(bash_in 'cat SECRET.md')"; res m7-1 "SECRET"
req m8 1 95 0 5 5 Bash "$(bash_in $'python3 - <<\'EOF\'\nSECRET\nEOF')"; res m8-1 "SECRET"           # the first command that may change a file
req m9 1 100 0 5 5 Bash "$(bash_in "/plug/skills/fix-issue/verified-diff.sh record /s/SECRET")"; res m9-1 "SECRET"
req m10 1 105 0 5 5 Bash "$(bash_in "$R codex /s/diff-c2-codex.in x y z")"; res m10-1 "SECRET"
OUT="$P/s1/subagents/agent-a2.jsonl"; echo '{"agentType": "general-purpose"}' > "${OUT%.jsonl}.meta.json"; echo '{"skillName": "code-review"}' > "${OUT%.jsonl}.forked-skill.json"
req b1 1 0 10 0 1; unset OUT
END="$((1767225600 + n))"
req m11 1 110 0 5 5 Bash "$(bash_in "SECRET=1 ./SECRET --SECRET")"; res m11-1 "SECRET"
echo '{"type": "assistant", "message": {"id": "s", "model": "<synthetic>", "content": [], "usage": {"input_tokens": 0, "output_tokens": 0}}, "timestamp": "2026-01-01T01:00:00.000Z"}' >> "$F"

j="$W/r.json"; bash "$T" --json "$F" > "$j" 2> "$W/err"; is "a transcript: read" 0 $?
step() { jq -c --argjson s "$1" --arg n "$2" --argjson c "$3" '[.steps[] | select(.step == $s and .name == $n and .cycle == $c) | [.requests, .input, .cache_read, .cache_write, .cache_write_1h, .output]]' "$j"; }
is "the steps, in order, those of run-watch.jq" '[[0,"session",null],[1,"read",null],[2,"plan",null],[2,"plan",1],[3,"branch",null],[4,"change",null],[6,"verify",null],[7,"review",2]]' "$(jq -c '[.steps[] | [.step, .name, .cycle]]' "$j")"
is "a request is counted once, whatever its lines" '[[1,3,100,50,50,7]]' "$(step 1 read null)"
is "  it counts for the step that its own calls show" '[[1,1,150,20,20,9]]' "$(step 2 plan null)"
is "  and the next ones too, a call that a guard refused shows nothing" '[[3,3,580,50,50,15]]' "$(step 2 plan 1)"
is "  a command that only reads begins no change, one that may write does" '[[2,2,90,95,95,10]] [[1,1,95,5,5,5]]' "$(step 3 branch null) $(step 4 change null)"
is "what came before the run is apart" '[[1,1,10,5,5,2]]' "$(step 0 session null)"
is "the subagents: name, model, step and tokens" '[["agent-delivery:reviewer","m-1",2,1,2,4,400,500,0,100],["code-review","m-1",7,2,1,1,0,10,0,1]]' \
  "$(jq -c '[.subagents[] | [.agent, .model, .step, .cycle, .requests, .input, .cache_read, .cache_write, .cache_write_1h, .output]]' "$j")"
is "the context: at the run's first request, at its largest, and the compactions" '[153,221,1]' "$(jq -c '[.context_first, .context_peak, .compactions]' "$j")"
is "the largest results: tool, step, size, and the requests that carried it before a compaction" '["Read",2,1000,3]' "$(jq -c '.largest[0] | [.tool, .step, .bytes, .carried]' "$j")"
is "  bytes, not characters" '2' "$(jq '[.tools[] | select(.tool == "Bash review.sh scan") | .bytes][0]' "$j")"
is "the names: a tool, a program that is known, a script; another program is not named" '["Agent","Bash cat","Bash gh issue","Bash git push","Bash git switch","Bash other","Bash python3","Bash review.sh codex","Bash review.sh noids","Bash review.sh scan","Bash verified-diff.sh record","Read","compaction summary","prompt","skill text"]' "$(jq -c '[.tools[].tool] | sort' "$j")"
is "  each with its calls and its total" '[2,2]' "$(jq -c '[.tools[] | select(.tool == "Bash review.sh codex") | .calls][0] as $c | [$c, ([.largest[] | select(.tool == "Bash review.sh codex")] | length)]' "$j")"
ok "no text of the transcript in the JSON" '! grep -q SECRET "$j" "$W/err"'
bash "$T" "$F" > "$W/page"; is "for a person: read" 0 $?
ok "  the steps, the subagents and the results, without a text" 'grep -qE "^ *7 review c2 " "$W/page" && grep -q "agent-delivery:reviewer" "$W/page" && grep -q "Bash review.sh codex" "$W/page" && ! grep -q SECRET "$W/page"'

is "a window: the requests of one run only, its subagents too" '[[1,2,3,4,6,7],["agent-delivery:reviewer","code-review"],10]' \
  "$(bash "$T" --json --from "$START" --to "$END" "$F" | jq -c '[([.steps[].step] | unique), [.subagents[].agent], ([.steps[].requests] | add)]')"
is "a session's identifier: found among the projects" '12' "$(CLAUDE_CONFIG_DIR="$W" bash "$T" --json s1 | jq '[.steps[].requests] | add')"
# A run recorded by an earlier Claude Code, or a session without subagents
cp "$F" "$P/s2.jsonl"; is "no subagents: an empty list" '[]' "$(bash "$T" --json "$P/s2.jsonl" | jq -c .subagents)"
echo 'SECRET not json' >> "$P/s2.jsonl"; is "a line that is not JSON is left out and counted" '[1,12]' "$(bash "$T" --json "$P/s2.jsonl" 2>/dev/null | jq -c '[.unreadable_lines, ([.steps[].requests] | add)]')"
# What the review of issue #46 found
F="$P/s3.jsonl"; : > "$F"
req n1 1 10 0 0 1 Bash "$(bash_in 'git switch -c feat/x')"; res n1-1 ""; req n2 1 11 0 0 1 Bash "$(bash_in 'git push origin feat/x')"; res n2-1 ""
is "a session without fix-issue: one step, whatever its commands" '[[0,"session",2]]' "$(bash "$T" --json "$F" | jq -c '[.steps[] | [.step, .name, .requests]]')"
F="$P/s4.jsonl"; : > "$F"
req p1 1 10 0 0 1 Bash "$(bash_in 'tools/publish.sh private-customer')" Bash "$(bash_in 'git private-alias')" Bash "$(bash_in 'pnpm private-script')" Bash "$(bash_in '/p/review.sh check /s/x')"
for i in 1 2 3 4; do res "p1-$i" "x"; done; WITHIN="$((1767225600 + n))"; req p2 1 11 0 0 1; WINDOW="$((1767225600 + n))"; req p3 1 12 0 0 1; req p4 1 13 0 0 1
is "an argument is never taken for a subcommand: only the known ones are printed" '["Bash git","Bash pnpm","Bash publish.sh","Bash review.sh check"]' "$(bash "$T" --json "$F" | jq -c '[.tools[].tool] | sort')"
is "a window: what carried a result is counted in it alone" '1 3' "$(bash "$T" --json --to "$WINDOW" "$F" | jq '.largest[0].carried') $(bash "$T" --json "$F" | jq '.largest[0].carried')"
F="$P/s6.jsonl"; : > "$F"
req q1 1 10 0 0 1 Bash "$(bash_in 'git clone x')" Bash "$(bash_in 'git config y')" Bash "$(bash_in './deploy.sh pending')" Bash "$(bash_in 'git decide')" Bash "$(bash_in '/p/bp.sh mode 9')" Bash "$(bash_in 'dotnet test')" Bash "$(bash_in '/p/withheld.sh add x')"
is "a subcommand is one of its own program, a script's one of a script of the plugin" '["Bash bp.sh mode","Bash deploy.sh","Bash dotnet test","Bash git","Bash git clone","Bash git config","Bash withheld.sh add"]' \
  "$(for i in 1 2 3 4 5 6 7; do res "q1-$i" x; done; bash "$T" --json "$F" | jq -c '[.tools[].tool] | sort')"
mkdir "$W/tmp"; F="$P/s1.jsonl"; cat > "$W/spy.sh" <<'SPY'
cd "$1" && while [ ! -e stop ]; do grep -rlq SECRET . 2>/dev/null && : > ../leaked; done
SPY
bash "$W/spy.sh" "$W/tmp" & SPY=$!; TMPDIR="$W/tmp" bash "$T" "$F" > /dev/null; : > "$W/tmp/stop"; wait "$SPY"
ok "no text of the transcript in a temporary file, not even for a moment" '[ ! -e "$W/leaked" ] && ! grep -qE "mktemp|<<" "$T"'
echo '{"type": "assistant", "message": {"id": 1, "usage": {}}, "timestamp": 5}' > "$P/s5.jsonl"

bad() { local out rc; out="$(CLAUDE_CONFIG_DIR="$W" bash "$T" "${@:3}" 2>&1)"; rc=$?; is "$1" "$2 no text" "$rc $(grep -q 'SECRET' <<<"$out" && echo text || echo 'no text')"; }
bad "no such session" 1 s9
bad "no request in the window: nothing is said to cost zero" 1 --json --from 1 --to 2 "$F"
bad "another format of the transcript: said, never counted" 1 --json "$P/s5.jsonl"
# A subagent whose lines were not all read: jq fails for it alone, and the rest would look whole
mkdir "$W/bin"; printf '#!/bin/sh\ncase " $* " in *" --arg a "*) exit 5 ;; esac\nexec "%s" "$@"\n' "$(command -v jq)" > "$W/bin/jq"; chmod +x "$W/bin/jq"
PATH="$W/bin:$PATH" bad "a subagent that could not be read: said, never left out of the totals" 1 --json "$F"
bad "a usage error" 2
bad "  an identifier that is a pattern" 2 '*'
bad "  a window that is not a number" 2 --from x "$F"

echo "== $pass passed, $fail failed"
[ "$fail" -eq 0 ]
