#!/usr/bin/env bash
# Tests for the run records of issue #371: run-record.sh (status line snapshot, start on
# /fix-issue, close, outcome, publication, idempotence, recovery). A stub `gh` stands in for
# GitHub: nothing is posted.
#
#   bash plugins/agent-delivery/hooks/run-record.test.sh      # from the repository root
set -u
PLUG="$(cd "$(dirname "$(realpath "$0")")/.." && pwd)"
RR="$PLUG/hooks/run-record.sh"
W="$(mktemp -d)"; trap 'rm -rf "$W"' EXIT
export AGENT_WITHHELD_DIR="$W/withheld"
pass=0; fail=0
expect() { if [ "$2" = "$3" ]; then echo "PASS $1 (exit $3)"; pass=$((pass+1)); else echo "FAIL $1 (expected $2, got $3)"; fail=$((fail+1)); fi; }
ok() { if eval "$2"; then echo "PASS $1"; pass=$((pass+1)); else echo "FAIL $1"; fail=$((fail+1)); fi; }

P="$W/dv2"; L="$W/runs"; G="$W/gh"; mkdir -p "$P" "$L" "$G/posts" "$W/bin"
printf '{"logins": {"agent": "bot", "maintainer": "maint"}, "run_bounds": {"attempts_per_issue": 2, "main_moved_free_stops_per_issue": 2, "minutes_per_run": 180, "minutes_per_codex_review": 15}}\n' > "$W/bounds.json"
echo '[]' > "$G/timeline.json"; echo '[]' > "$G/comments.json"
# The stub answers the calls run-record.sh and attempts.sh make, from files in $G.
cat > "$W/bin/gh" <<STUB
#!/usr/bin/env bash
args="\$*"
case "\$args" in
  *"repos/{owner}/{repo} --jq .full_name"*) echo o/r ;;
  *"--paginate --slurp repos/o/r/issues/"*"/timeline"*)
     [ -e "$G/fail-timeline" ] && { echo "stub gh: timeline refused" >&2; exit 1; }
     printf '['; cat "$G/timeline.json"; printf ']' ;;
  *"--paginate --slurp repos/o/r/issues/"*"/comments"*) printf '['; cat "$G/comments.json"; printf ']' ;;
  *"repos/o/r/issues/"*"/comments -F body=@"*)
     [ -e "$G/fail-post" ] && exit 1
     f="\${args##*body=@}"; n=\$(ls "$G/posts" | wc -l); cp "\$f" "$G/posts/\$n.md"
     jq --rawfile b "\$f" '. + [{body: \$b, created_at: "2000-01-01T00:00:00Z"}]' "$G/comments.json" > "$G/c.tmp" && mv "$G/c.tmp" "$G/comments.json"
     echo '{"html_url":"https://example.invalid/c"}' ;;
  *) echo "stub gh: unexpected \$args" >&2; exit 1 ;;
esac
STUB
chmod +x "$W/bin/gh"
rr() { CLAUDE_PROJECT_DIR="$P" RUN_LOG_DIR="$L" AGENT_PROFILE="$W/bounds.json" PATH="$W/bin:$PATH" bash "$RR" "$@"; }
runfile() { ls "$L"/run-*.json 2>/dev/null | grep -v published | head -1; }

# 1. The status line writes the session's cost snapshot and prints a line
out="$(rr statusline <<<'{"session_id":"s1","model":{"display_name":"Opus"},"cost":{"total_cost_usd":0.5,"total_duration_ms":120000}}')"; expect "statusline" 0 $?
ok "statusline: snapshot written" '[ "$(jq -r .cost_usd "$L/s1.cost.json")" = 0.5 ]'
ok "statusline: prints a line" '[ "$out" = "Opus · est. \$0.5 · 2 min" ]'
# The size of the context (issue #46), as Claude Code gives it; without a request yet, it gives none, and nothing is shown
line() { rr statusline <<<"{\"session_id\":\"s0\",\"model\":{\"display_name\":\"Opus\"},\"cost\":{\"total_cost_usd\":0.5,\"total_duration_ms\":120000}$1}"; }
ok "statusline: the size of the context" '[ "$(line ",\"context_window\":{\"total_input_tokens\":123456}")" = "Opus · context 123k · est. \$0.5 · 2 min" ]'
ok "statusline: a small context is not shown as 0k" '[ "$(line ",\"context_window\":{\"total_input_tokens\":400}")" = "Opus · context 1k · est. \$0.5 · 2 min" ]'
for none in '' ',"context_window":null' ',"context_window":{"total_input_tokens":null}' ',"context_window":{"total_input_tokens":0}' ',"context_window":{"total_input_tokens":"x"}'; do
  ok "statusline: no size, none shown: ${none:-no key}" '[ "$(line "$none")" = "Opus · est. \$0.5 · 2 min" ]'
done
# 2. Another command starts no run
rr expansion <<<'{"session_id":"s1","command_name":"deliver-bp","command_args":"BP-002"}'; expect "other command" 0 $?
ok "other command: no run" '[ -z "$(runfile)" ]'
# 3. /fix-issue 270 starts a run: cost baseline from the snapshot, attempts counted
echo "#50" > "$L/s1.opened"; echo "#51" > "$L/s9.opened"   # the pull request an earlier run of this session opened (issue #23)
echo '{}' > "$L/s1.technologies.json"; echo '{}' > "$L/s9.technologies.json"   # what an earlier run was given (atseandco/agent-delivery#82)
rr expansion <<<'{"session_id":"s1","command_name":"fix-issue","command_args":"270"}'; expect "fix-issue starts a run" 0 $?
ok "a new run: no pull request of its own is open yet" '[ ! -e "$L/s1.opened" ] && [ -e "$L/s9.opened" ]'
ok "a new run: what the session's earlier one was given is removed, no other's" '[ ! -e "$L/s1.technologies.json" ] && [ -e "$L/s9.technologies.json" ]'
rm -f "$L/s9.opened" "$L/s9.technologies.json"
f="$(runfile)"
ok "run: open, issue 270, workspace dv2" '[ "$(jq -r "[.status,.issue,.workspace]|join(\" \")" "$f")" = "open 270 dv2" ]'
ok "run: cost baseline is the snapshot" '[ "$(jq -r ".cost_baseline + \" \" + (.cost_start_usd|tostring)" "$f")" = "snapshot 0.5" ]'
ok "run: attempts before and limit" '[ "$(jq -r "[.attempts_before,.attempt_limit]|join(\" \")" "$f")" = "0 2" ]'
start="$(jq -r .started_at "$f")"; se="$(jq -r .started_epoch "$f")"
# 4. Codex calls inside the run's window, one outside; a pull request opened during the run
printf '{"at_epoch":%s,"step":"plan","cycle":1,"exit":0,"tokens":1200}\n{"at_epoch":%s,"step":"plan","cycle":2,"exit":0,"tokens":800}\n{"at_epoch":%s,"step":"diff","cycle":1,"exit":8,"tokens":null}\n{"at_epoch":1,"step":"plan","cycle":9,"exit":0,"tokens":99999}\n' "$se" "$se" "$se" > "$L/codex-calls.jsonl"
printf '{"at_epoch":%s,"waited_s":600,"held_s":250,"exit":0,"command":"dotnet"}\n{"at_epoch":%s,"waited_s":30,"held_s":60,"exit":1,"command":"dotnet"}\n{"at_epoch":1,"waited_s":9999,"held_s":9999,"exit":0,"command":"docker"}\n' "$se" "$se" > "$L/docker-lock.jsonl"
# The pull request is opened one second after the start, and the run ends at least two after it (issue #90)
opened="$(date -u -d "@$((se + 1))" +%Y-%m-%dT%H:%M:%SZ)"; while [ "$(date +%s)" -lt $((se + 2)) ]; do sleep 0.2; done
jq -n --arg t "$opened" '[{event:"cross-referenced", source:{issue:{number:375, state:"open", created_at:$t, body:"Closes #270", repository:{full_name:"o/r"}, pull_request:{merged_at:null}}}}]' > "$G/timeline.json"
rr statusline <<<'{"session_id":"s1","model":{"display_name":"Opus"},"cost":{"total_cost_usd":1.92,"total_duration_ms":2520000}}' >/dev/null
# 5. SessionEnd closes the run and publishes it
rr session-end <<<'{"session_id":"s1","hook_event_name":"SessionEnd","reason":"prompt_input_exit"}'; expect "session-end" 0 $?
ok "published: one comment" '[ "$(ls "$G/posts" | wc -l)" = 1 ]'
ok "published: first line" 'head -1 "$G/posts/0.md" | grep -qE "^Run record: pr-opened #375 on #270, [0-9]+ min, run s1-[0-9]+$"'
j="$W/rec.json"; sed -n '/^```json$/,/^```$/p' "$G/posts/0.md" | sed '1d;$d' > "$j"
ok "record: schema and outcome" '[ "$(jq -r "[.schema,.outcome,.pull_request,.end_source]|join(\" \")" "$j")" = "run-record/1 pr-opened 375 session-end" ]'
ok "record: when its pull request was opened, neither the start nor the end (issue #90)" '[ "$(jq -r .pull_request_opened_at "$j")" = "$opened" ] && [ "$(jq -r .started_at "$j")" \< "$opened" ] && [ "$opened" \< "$(jq -r .ended_at "$j")" ]'
ok "record: the end stays that of the session" '[ "$(jq -r "(.ended_at | fromdate) - (.started_at | fromdate) == .duration_seconds and .duration_seconds >= 2" "$j")" = true ]'
ok "record: cost is the run's share" '[ "$(jq -r "[.claude_cost.estimated_usd,.claude_cost.status]|join(\" \")" "$j")" = "1.42 estimated" ]'
ok "record: review cycles per step" '[ "$(jq -c .review_cycles "$j")" = "{\"diff\":1,\"plan\":2}" ]'
ok "record: Codex calls in the window only" '[ "$(jq -r "[(.codex.calls|length),.codex.total_tokens]|join(\" \")" "$j")" = "3 2000" ]'
ok "record: Docker workloads in the window only (#494)" '[ "$(jq -c .docker "$j")" = "{\"status\":\"measured\",\"workloads\":2,\"waited_seconds\":630,\"held_seconds\":310}" ]'
ok "published: local record kept as published" '[ -z "$(runfile)" ] && ls "$L"/run-*.published.json >/dev/null 2>&1'
# 6. Idempotent: the same record is not posted twice
cp "$(ls "$L"/run-*.published.json | head -1)" "$W/again.json"
jq '. + {status:"closed", started_epoch:0, cost_baseline:"snapshot"}' "$W/again.json" > "$L/run-again.json"
rr publish; expect "publish again" 0 $?
ok "idempotent: still one comment" '[ "$(ls "$G/posts" | wc -l)" = 1 ]'
rm -f "$L"/run-*.json
# 7. A failed post leaves the record pending, retried at the next session start
echo '[]' > "$G/timeline.json"; echo '[]' > "$G/comments.json"; rm -f "$L/codex-calls.jsonl" "$L/docker-lock.jsonl"
rr expansion <<<'{"session_id":"s2","command_name":"fix-issue","command_args":"271"}'
touch "$G/fail-post"
rr session-end <<<'{"session_id":"s2","reason":"other"}' 2>"$W/7.err"; expect "session-end with a failed post" 0 $?
ok "failed post: record pending" '[ "$(jq -r .status "$(runfile)")" = closed ]'
ok "no Docker log: not read, never zero (#494)" '[ "$(jq -c .docker "$(runfile)")" = "{\"status\":\"not-read\",\"workloads\":null,\"waited_seconds\":null,\"held_seconds\":null}" ]'
ok "failed post: said so" 'grep -qF "not published; they stay pending" "$W/7.err"'
ok "failed post: cost not read is not zero" '[ "$(jq -r ".claude_cost.status + \" \" + (.claude_cost.estimated_usd|tostring)" "$(runfile)")" = "not-read null" ]'
rm -f "$G/fail-post"
rr session-start <<<'{"session_id":"s3","source":"startup"}'; expect "session-start retries" 0 $?
ok "retried: posted, outcome interrupted" 'head -1 "$G/posts/1.md" | grep -qE "^Run record: interrupted on #271"'
sed -n '/^```json$/,/^```$/p' "$G/posts/1.md" | sed '1d;$d' > "$j"
ok "interrupted: no pull request, no time of its opening (issue #90)" 'jq -e "has(\"pull_request_opened_at\") and .pull_request == null and .pull_request_opened_at == null" "$j" > /dev/null'
# 8. A run left open by a session that ended without SessionEnd is recovered
echo '[]' > "$G/comments.json"
rr expansion <<<'{"session_id":"s4","command_name":"fix-issue","command_args":"272"}'
f="$(runfile)"; s4="$(jq -r .started_epoch "$f")"; s4iso="$(jq -r .started_at "$f")"
jq -n --argjson at "$((s4 + 600))" '{cost_usd: 0.3, measured_epoch: $at}' > "$L/s4.cost.json"
jq -n --arg t "$s4iso" '[{body: "Run stopped: duration\n\n- Value: 181 min", created_at: $t, user: {login: "bot"}}, {body: "Run stopped: review", created_at: $t, user: {login: "stranger"}}]' > "$G/comments.json"
rr session-start <<<'{"session_id":"s5","source":"startup"}'; expect "recovery" 0 $?
ok "recovered: stopped with its reason, a stranger's later stop left aside (atseandco/agent-delivery#48)" 'head -1 "$G/posts/2.md" | grep -qE "^Run record: stopped \(duration\) on #272, 10 min"'
sed -n '/^```json$/,/^```$/p' "$G/posts/2.md" | sed '1d;$d' > "$j"
ok "recovered: end source and assumed-zero baseline" '[ "$(jq -r "[.end_source,.claude_cost.baseline,.claude_cost.estimated_usd]|join(\" \")" "$j")" = "recovered assumed-zero 0.3" ]'
ok "stopped: no pull request, no time of its opening (issue #90)" 'jq -e "has(\"pull_request_opened_at\") and .pull_request == null and .pull_request_opened_at == null" "$j" > /dev/null'
# 9. A cost snapshot older than the run's start is stale, not a zero
echo '[]' > "$G/comments.json"
rr expansion <<<'{"session_id":"s6","command_name":"fix-issue","command_args":"273"}'
jq -n '{cost_usd: 0.9, measured_epoch: 1}' > "$L/s6.cost.json"
rr session-end <<<'{"session_id":"s6","reason":"other"}'
sed -n '/^```json$/,/^```$/p' "$G/posts/3.md" | sed '1d;$d' > "$j"
ok "stale cost" '[ "$(jq -r ".claude_cost.status + \" \" + (.claude_cost.estimated_usd|tostring)" "$j")" = "stale null" ]'
# 10. An issue whose timeline is larger than one command-line argument may be (128 KiB on
#     Linux) is published: the timeline never reaches jq as an argument
echo '[]' > "$G/comments.json"
rr expansion <<<'{"session_id":"s7","command_name":"fix-issue","command_args":"274"}'
s7iso="$(jq -r .started_at "$(runfile)")"
head -c 200000 /dev/zero | tr '\0' x > "$W/pad.txt"
jq -n --arg t "$s7iso" --rawfile pad "$W/pad.txt" '[{event:"commented", body:$pad}, {event:"cross-referenced", source:{issue:{number:380, state:"open", created_at:$t, body:"Closes #274", repository:{full_name:"o/r"}, pull_request:{merged_at:null}}}}]' > "$G/timeline.json"
ok "long timeline: larger than 128 KiB" '[ "$(wc -c < "$G/timeline.json")" -gt 131072 ]'
rr session-end <<<'{"session_id":"s7","reason":"other"}' 2>"$W/10.err"; expect "long timeline: session-end" 0 $?
ok "long timeline: published with its pull request" 'head -1 "$G/posts/4.md" 2>/dev/null | grep -qE "^Run record: pr-opened #380 on #274, [0-9]+ min"'
ok "long timeline: nothing pending" '[ -z "$(runfile)" ]'
echo '[]' > "$G/timeline.json"
# 11. A count attempts.sh cannot make is recorded as null, and its error is kept in the log
touch "$G/fail-timeline"
rr expansion <<<'{"session_id":"s8","command_name":"fix-issue","command_args":"275"}'; expect "attempts unavailable" 0 $?
ok "attempts unavailable: recorded as null" '[ "$(jq -r .attempts_before "$(runfile)")" = null ]'
ok "attempts unavailable: the error is logged" 'grep -qF "stub gh: timeline refused" "$L/errors.log" 2>/dev/null'
ok "attempts unavailable: the log names the issue" 'grep -qE "attempts.sh gave no count for #275" "$L/errors.log" 2>/dev/null'
rm -f "$G/fail-timeline"
ok "attempts unavailable: the limit falls back to the bounds file" '[ "$(jq -r .attempt_limit "$(ls "$L"/run-s8-*.json | head -1)")" = 2 ]'
# 12. A grant by the maintainer raises the recorded limit; one by an agent's account does not (#388)
jq -n '[{body:"Run attempts granted: 1", author_association:"OWNER", user:{login:"maint"}}, {body:"Run attempts granted: 5", author_association:"COLLABORATOR", user:{login:"bot"}}]' > "$G/comments.json"
rr expansion <<<'{"session_id":"s9","command_name":"fix-issue","command_args":"276"}'; expect "granted: run starts" 0 $?
ok "granted: the recorded limit is the granted one" '[ "$(jq -r .attempt_limit "$(ls "$L"/run-s9-*.json | head -1)")" = 3 ]'
echo '[]' > "$G/comments.json"

# 13. A run stopped at step 1 on the repository's setup is recorded with that reason, even when the
#     profile is the missing file (issue #17)
rr0() { CLAUDE_PROJECT_DIR="$P" RUN_LOG_DIR="$L" AGENT_PROFILE="$W/missing.json" PATH="$W/bin:$PATH" bash "$RR" "$@"; }
rm -f "$L"/run-*.json; n="$(ls "$G/posts" | wc -l)"
rr0 expansion <<<'{"session_id":"s10","command_name":"fix-issue","command_args":"277"}'; expect "setup stop: run starts without a profile" 0 $?
s10="$(jq -r .started_at "$(runfile)")"
jq -n --arg t "$s10" '[{body: "Run stopped: setup\n\n- Value: -", created_at: $t}]' > "$G/comments.json"
rr0 session-end <<<'{"session_id":"s10","reason":"other"}'; expect "setup stop: session-end" 0 $?
ok "setup stop: recorded with its reason" 'head -1 "$G/posts/$n.md" | grep -qE "^Run record: stopped \(setup\) on #277"'

rm -f "$L"/run-*.json; n="$(ls "$G/posts" | wc -l)"; echo '[]' > "$G/comments.json"
rr expansion <<<'{"session_id":"s11","command_name":"fix-issue","command_args":"278"}'; s11="$(jq -r .started_at "$(runfile)")"
jq -n --arg t "$s11" '[{body: "Run stopped: failure", created_at: $t, user: {login: "stranger"}}]' > "$G/comments.json"
rr session-end <<<'{"session_id":"s11","reason":"other"}'
ok "a stop declared by a stranger alone is none" 'head -1 "$G/posts/$n.md" | grep -qE "^Run record: interrupted on #278"'
rm -f "$L"/run-*.json; n="$(ls "$G/posts" | wc -l)"; echo '[]' > "$G/comments.json"
rr0 expansion <<<'{"session_id":"s12","command_name":"fix-issue","command_args":"279"}'; s12="$(jq -r .started_at "$(runfile)")"
jq -n --arg t "$s12" '[{body: "Run stopped: failure", created_at: $t, user: {login: "stranger"}}]' > "$G/comments.json"
rr0 session-end <<<'{"session_id":"s12","reason":"other"}'
ok "without a profile, which names no login, no other reason than setup is read" 'head -1 "$G/posts/$n.md" | grep -qE "^Run record: interrupted on #279"'
rm -f "$L"/run-*.json; echo '[]' > "$G/comments.json"

# 14. What each review cost (issue #10): Codex's model, effort and seconds; the subagent's step, cycle and
#     seconds, from the hooks as hooks.json runs them, each repeat an entry of its own
fired() { # <event> <json>: runs each run-record.sh command that hooks.json gives this event, its matcher included
  local a; while IFS= read -r a; do rr "$a" <<<"$2"; done < <(jq -r --arg e "$1" --argjson i "$2" '.hooks[$e][]
    | select((.matcher // "*") as $m | $m == "*" or (($i.tool_name // $i.agent_type) as $v | $v | test("^(" + $m + ")$")))
    | .hooks[].command | select(contains("run-record.sh")) | sub(".*run-record.sh\" *"; "")' "$PLUG/hooks/hooks.json"); }
ev() { jq -cn --arg e "$1" --arg s "$2" --arg a "$3" --arg t "${5:-agent-delivery:reviewer}" --arg f "${4:-}" \
  '{session_id: $s, hook_event_name: $e, agent_id: $a, agent_type: $t} + (if $e == "PreToolUse" then {tool_name: "Read", tool_input: {file_path: $f}} else {} end)'; }
rstart() { fired SubagentStart "$(ev SubagentStart "$@")"; }; rread() { fired PreToolUse "$(ev PreToolUse "$@")"; }; rstop() { fired SubagentStop "$(ev SubagentStop "$@")"; }
last_record() { sed -n '/^```json$/,/^```$/p' "$G/posts/$(( $(ls "$G/posts" | wc -l) - 1 )).md" | sed '1d;$d' > "$j"; }
echo '[]' > "$G/comments.json"; rm -f "$L"/run-*.json "$L"/*.jsonl
rstart s11 old; rread s11 old /s/plan-c9-claude.in; rstop s11 old; sleep 1   # before the run
rr expansion <<<'{"session_id":"s11","command_name":"fix-issue","command_args":"278"}'; se="$(jq -r .started_epoch "$(runfile)")"
rstart s11 a1; rread s11 a1 /repo/AGENTS.md; rread s11 a1 /s/plan-c1-claude.in; rread s11 a1 /s/diff-c2-claude.in; sleep 2; rstop s11 a1
rstart s11 a2; rread s11 a2 /s/plan-c1-claude.in; rstop s11 a2                 # the repeat of a refused output
rstart s11 a3; rread s11 a3 /s/diff-c1-claude.in                              # interrupted: no end
rstart s11 a4; rstop s11 a4                                                   # it never read an input
rstart s11 x1 "" Explore; rread s11 x1 /s/plan-c1-claude.in Explore; rstop s11 x1 "" Explore
rstart s12 b1; rread s12 b1 /s/plan-c7-claude.in; rstop s12 b1                # another session
printf '{"at_epoch":%s,"step":"plan","cycle":1,"exit":0,"tokens":1200,"model":"m-1","effort":"high","seconds":310,"level":"careful","model_asked":"m-2","model_check":"different","codex_version":"9.8.7","blocking":3,"quota":{"before":{"five_hours":{"left":56,"back":1},"week":null},"after":{"five_hours":{"left":53,"back":1},"week":null},"beside":false,"window_back":false,"usable":true},"readings":{"commands":7,"bytes":900,"largest":[{"bytes":500,"command":"cat TEXT-OF-A-COMMAND"},{"bytes":100,"command":"ls"}]},"input":"correction","input_rule":"a rule"}\n{"at_epoch":%s,"step":"plan","cycle":1,"exit":0,"tokens":900,"model":"m-1","effort":"high","seconds":200}\n{"at_epoch":%s,"step":"diff","cycle":1,"exit":0,"tokens":5}\n' "$se" "$se" "$se" > "$L/codex-calls.jsonl"
rr session-end <<<'{"session_id":"s11","reason":"other"}'; expect "the reviews: session-end" 0 $?; last_record
ok "Codex: model, effort and seconds, the repeat too" '[ "$(jq -c "[.codex.calls[:2][] | [.step,.cycle,.exit,.tokens,.model,.effort,.seconds]]" "$j")" = "[[\"plan\",1,0,1200,\"m-1\",\"high\",310],[\"plan\",1,0,900,\"m-1\",\"high\",200]]" ]'
ok "Codex: a line that an earlier version logged gives null, not nothing" '[ "$(jq -c ".codex.calls[2]" "$j")" = "{\"step\":\"diff\",\"cycle\":1,\"exit\":0,\"tokens\":5,\"model\":null,\"effort\":null,\"seconds\":null,\"level\":null,\"model_asked\":null,\"codex_version\":null,\"blocking\":null,\"quota\":null,\"readings\":null,\"input\":null,\"input_rule\":null}" ]'
ok "Codex: what was left of the quota around the call, and the size of what it read" '[ "$(jq -c "[.codex.calls[0] | .quota.before.five_hours.left, .quota.after.five_hours.left, .quota.usable, .readings]" "$j")" = "[56,53,true,{\"commands\":7,\"bytes\":900,\"largest\":[500,100]}]" ]'
ok "Codex: the text of a command stays on the computer: the record is published" '! grep -q "TEXT-OF-A-COMMAND" "$j"'
ok "Codex: the level, the model asked beside the one printed, the CLI, the blocking findings" '[ "$(jq -c "[.codex.calls[0] | .level, .model_asked, .model, .codex_version, .blocking]" "$j")" = "[\"careful\",\"m-2\",\"m-1\",\"9.8.7\",3]" ]'
ok "Codex: the kind of input of a second cycle, and the rule that decided it" '[ "$(jq -c "[.codex.calls[0] | .input, .input_rule]" "$j")" = "[\"correction\",\"a rule\"]" ]'
ok "the subagent: one entry for each review of this run, no other agent, session or time" '[ "$(jq -c "[.claude_reviews[] | [.step,.cycle]]" "$j")" = "[[\"plan\",1],[\"plan\",1],[\"diff\",1],[null,null]]" ]'
ok "the subagent: seconds from its start to its end" 'jq -e ".claude_reviews[0].seconds | . >= 2 and . < 30" "$j" >/dev/null'
ok "the subagent: a review without an end has null seconds" 'jq -e ".claude_reviews[2] | has(\"seconds\") and .seconds == null" "$j" >/dev/null'
ok "the record's format and the total its reader sums stay" '[ "$(jq -r "[.schema, .codex.total_tokens] | join(\" \")" "$j")" = "run-record/1 2105" ]'
# a targeted check of the plan (issue #25) has a name of its own and no cycle, and is no cycle of the plan
echo '[]' > "$G/comments.json"; rm -f "$L"/run-*.json "$L"/*.jsonl
rr expansion <<<'{"session_id":"s15","command_name":"fix-issue","command_args":"281"}'; se="$(jq -r .started_epoch "$(runfile)")"
rstart s15 a1; rread s15 a1 /s/plan-c2-claude.in; rstop s15 a1; rstart s15 a2; rread s15 a2 /s/plan-targeted-claude.in; rstop s15 a2
printf '{"at_epoch":%s,"step":"plan","cycle":2,"exit":0,"tokens":5}\n{"at_epoch":%s,"step":"plan-targeted","cycle":null,"exit":0,"tokens":7}\n' "$se" "$se" > "$L/codex-calls.jsonl"
rr session-end <<<'{"session_id":"s15","reason":"other"}'; last_record
ok "a targeted check: named, without a cycle, for both reviewers" '[ "$(jq -c "[(.codex.calls[1] | [.step, .cycle, .tokens]), (.claude_reviews[1] | [.step, .cycle])]" "$j")" = "[[\"plan-targeted\",null,7],[\"plan-targeted\",null]]" ]'
ok "  the plan's cycles are counted without it, its tokens with it" '[ "$(jq -c "[.review_cycles, .codex.total_tokens]" "$j")" = "[{\"plan\":2},12]" ]'
# a log that cannot be read is null, never an empty list
echo '[]' > "$G/comments.json"; rr expansion <<<'{"session_id":"s13","command_name":"fix-issue","command_args":"279"}'; echo 'not json' > "$L/claude-reviews.jsonl"
rr session-end <<<'{"session_id":"s13","reason":"other"}'; last_record; ok "an unreadable log of the reviews: null" 'jq -e "has(\"claude_reviews\") and .claude_reviews == null" "$j" >/dev/null'
# a record that an earlier version closed and could not post is published as it is
echo '[]' > "$G/comments.json"; rm -f "$L"/run-*.json "$L"/*.jsonl
jq -n '{schema: "run-record/1", run_id: "s14-1", issue: 280, workspace: "w", session_id: "s14", status: "closed", started_epoch: 1, started_at: "2026-01-01T00:00:00Z", ended_at: "2026-01-01T00:10:00Z", end_source: "session-end", duration_seconds: 600, attempts_before: 0, attempt_limit: 2, review_cycles: {plan: 1}, codex: {calls: [{step: "plan", cycle: 1, exit: 0, tokens: 7}], total_tokens: 7}, docker: null, claude_cost: null}' > "$L/run-s14-1.json"
jq '.run_id = "s14-2"' "$L/run-s14-1.json" > "$W/earlier.json"
rr publish; expect "a record closed by an earlier version" 0 $?; last_record
ok "published with what it holds, the rest null" '[ "$(jq -c "[.run_id, .codex.calls[0].tokens, .codex.total_tokens, .claude_reviews]" "$j")" = "[\"s14-1\",7,7,null]" ]'

# 15. The steps seen and the alerts raised (issue #14), from what run-watch.sh kept of this very run
echo '[]' > "$G/comments.json"; rm -f "$L"/run-*.json "$L"/*.jsonl
rr expansion <<<'{"session_id":"s16","command_name":"fix-issue","command_args":"282"}'; se="$(jq -r .started_epoch "$(runfile)")"
ok "a run that starts: step 1 is seen, the attempt counted" '[ "$(jq -c "[.issue, .attempt, .limit, (.steps | map(.step)), .run_id]" "$L/s16.watch.json")" = "[282,1,2,[1],\"s16-$se\"]" ]'
jq -c '.steps += [{step: 2, name: "plan", cycle: 1, began: (.steps[0].began + 60)}, {step: 10, name: "stopped", cycle: null, reason: "review", began: (.steps[0].began + 120)}]
  | .alerts = {failure: {count: 2, repeats: 5}} | .live = {kind: "failure", n: 5, what: "secret-command"} | .fails = {"123456789": 5}' "$L/s16.watch.json" > "$W/w.json"; cp "$W/w.json" "$L/s16.watch.json"
rr session-end <<<'{"session_id":"s16","reason":"other"}'; last_record
ok "the steps, each with when it began" '[ "$(jq -c ".steps | map([.step, .name, .cycle, (.began_at | fromdate) - $se])" "$j")" = "[[1,\"read\",null,0],[2,\"plan\",1,60],[10,\"stopped\",null,120]]" ]'
ok "the alerts, with their kind, their count and the most repetitions" '[ "$(jq -c .alerts "$j")" = "[{\"kind\":\"failure\",\"count\":2,\"repeats\":5}]" ]'
ok "no text of a command, nor a number that stands for one; the format stays" '! grep -qE "secret-command|123456789" "$G/posts/$(( $(ls "$G/posts" | wc -l) - 1 )).md" && [ "$(jq -r .schema "$j")" = run-record/1 ]'
# the state of another run of the session, or a broken one, is not this run's
for broken in '{"run_id": "s17-1", "steps": [{"step": 9, "name": "push", "cycle": null, "began": 1}], "alerts": {}}' '{"steps":'; do
  echo '[]' > "$G/comments.json"; rr expansion <<<'{"session_id":"s17","command_name":"fix-issue","command_args":"283"}'; echo "$broken" > "$L/s17.watch.json"
  rr session-end <<<'{"session_id":"s17","reason":"other"}'; last_record; ok "a state that is not this run's: null, never empty" '[ "$(jq -c "[has(\"steps\"), .steps, .alerts]" "$j")" = "[true,null,null]" ]'
done
echo '[]' > "$G/comments.json"; cp "$W/earlier.json" "$L/run-s14-2.json"; rr publish; last_record
ok "a record closed by an earlier version has neither key: it did not measure" 'jq -e ".run_id == \"s14-2\" and (has(\"steps\") or has(\"alerts\") | not)" "$j" >/dev/null'

# 16. The tokens of each step (issue #46), from the session's transcript, whose path the hook receives; null when it cannot be read, never zero
TR="$W/projects/s20.jsonl"; mkdir -p "$W/projects/s20/subagents"
asked() { jq -cn --arg id "$1" --argjson at "$2" --arg c "$3" '{type: "assistant", timestamp: ($at | todate), cwd: "/r", message: {id: $id, model: "m-1", usage: {input_tokens: 1, cache_read_input_tokens: 10, cache_creation_input_tokens: 5, output_tokens: 2},
  content: [{type: "tool_use", id: ("t" + $id), name: "Bash", input: {command: $c}}]}}'; }
recorded() { # <session> <transcript path>: a run of that session, closed one second or more after it began, and its record in $j
  echo '[]' > "$G/comments.json"; rm -f "$L"/run-*.json; rr expansion <<<"{\"session_id\":\"$1\",\"transcript_path\":\"$2\",\"command_name\":\"fix-issue\",\"command_args\":\"290\"}"; se="$(jq -r .started_epoch "$(runfile)")"
  { asked m0 "$((se - 60))" "ls"; jq -cn --argjson at "$se" '{type: "user", timestamp: ($at | todate), message: {content: "<command-name>/agent-delivery:fix-issue</command-name> secret-text"}}'
    asked m1 "$se" "gh issue view 290 secret-text"; asked m2 "$se" "/p/review.sh noids /s/secret-text"; } > "$TR"
  jq -c '.message.id = "a1"' <(asked a1 "$se" x) > "${TR%.jsonl}/subagents/agent-1.jsonl"; echo '{"agentType": "agent-delivery:reviewer"}' > "${TR%.jsonl}/subagents/agent-1.meta.json"
  rr session-end <<<"{\"session_id\":\"$1\",\"reason\":\"other\"}"; last_record; }
recorded s20 "$TR"
ok "the tokens of each step, of this run only" '[ "$(jq -c "[.claude_tokens.steps[] | [.step, .name, .cycle, .requests, .input, .cache_read, .cache_write, .output]]" "$j")" = "[[1,\"read\",null,1,1,10,5,2],[2,\"plan\",null,1,1,10,5,2]]" ]'
ok "  of each subagent, and the context" '[ "$(jq -c "[(.claude_tokens.subagents[] | [.agent, .step, .requests, .output]), .claude_tokens.context_peak, .claude_tokens.compactions]" "$j")" = "[[\"agent-delivery:reviewer\",2,1,2],16,0]" ]'
ok "  neither a text, nor the transcript's path, nor what its tools returned" '! grep -qE "secret-text|projects|transcript" "$j" && jq -e ".claude_tokens | has(\"largest\") or has(\"tools\") | not" "$j" > /dev/null'
recorded s21 "$W/projects/gone.jsonl"; ok "a transcript that is not there: null" 'jq -e "has(\"claude_tokens\") and .claude_tokens == null" "$j" > /dev/null'
recorded s22 ""; ok "no path was given: null" 'jq -e "has(\"claude_tokens\") and .claude_tokens == null" "$j" > /dev/null'
echo '[]' > "$G/comments.json"; rm -f "$L"/run-*.json; cp "$W/earlier.json" "$L/run-s14-2.json"; rr publish; last_record
ok "a record closed by an earlier version does not have the key" 'jq -e "has(\"claude_tokens\") | not" "$j" > /dev/null'

# 17. The knowledge of a technology that the run was given, and how many measures it made (atseandco/agent-delivery#83), from the state that technology.sh keeps
echo '[]' > "$G/comments.json"; rm -f "${L:?}"/run-*.json "${L:?}"/*.jsonl "${L:?}"/*.technologies.*
cp "$W/bounds.json" "$W/plain.json"; declares() { if [ "$1" = yes ]; then jq '.technologies = [{name: "nextjs", root: "web", paths: ["web/**"], measure: "run SECRET-COMMAND"}]' "$W/plain.json"; else cat "$W/plain.json"; fi > "$W/bounds.json"; }
begins() { rr expansion <<<"{\"session_id\":\"$1\",\"command_name\":\"fix-issue\",\"command_args\":\"$2\"}"; }
open_of() { grep -l '"status": "open"' "$L"/run-"$1"-*.json | tail -n 1; }
gave() { # <session> <version> [<run_id>]: the state of a run that was given one technology, measured before and after
  jq -n --arg id "${3:-$(jq -r .run_id "$(open_of "$1")")}" --arg v "$2" '("a" * 64) as $sha | {status: "measured", reason: null, commit: "c", base: "c", tree: "t", over: 0, lines: [{what: "/SECRET-PAGE", value: 1, unit: "kB", ceiling: 2}]} as $m
    | {schema: "technologies/1", run_id: $id, dir: "/home/SECRET-PATH", texts: {nextjs: {file: "/home/SECRET-PATH/t.md", sha256: "s", guide_sha256: $sha, bytes: 9, restorations: 3}},
       entries: [{name: "nextjs", root: "SECRET-ROOT", version: $v, found: "places", step: 2, late: false, late_step: null, active: true, given: true, gives: 1, docs: "/home/SECRET-PATH/docs", pages: ["p"], missing: [],
         delivered: {guide_sha256: $sha, bytes: 8000, restorations: 3}, measures: {runs: 4, before: $m, after: ($m | .lines[0].value = 3 | .over = 1)}}]}' > "$L/$1.technologies.json"; }
entry() { echo "[{\"name\":\"nextjs\",\"version\":\"$1\",\"guide_sha256\":\"$(printf 'a%.0s' $(seq 64))\",\"bytes\":8000,\"step\":2,\"late\":false,\"restorations\":3,\"measures\":{\"runs\":4,\"before\":1,\"after\":1,\"over\":1}}]"; }
ends() { rr session-end <<<"{\"session_id\":\"$1\",\"reason\":\"other\"}" 2>/dev/null; last_record; }
tech() { [ "$(jq -c 'if has("technologies") then .technologies else "no key" end' "$j")" = "$1" ]; }
of() { sed -n '/^```json$/,/^```$/p' $(grep -l "\"issue\": $1," "$G"/posts/*.md) | sed '1d;$d' > "$j"; }
none_said() { ! grep -qE 'SECRET|/home/|technologies_declared' "$(ls -t "$G"/posts/*.md | head -n 1)"; }
declares yes; begins t1 300; gave t1 16.5.3; ends t1
ok "given: each value of the state, published" 'tech "$(entry 16.5.3)"'; ok "  no command, no page, no path of this computer" none_said
ok "  nor in what stays of the record" '! grep -q SECRET "$L"/run-t1-*.published.json'
begins t2 301; id="$(jq -r .run_id "$(open_of t2)")"; jq -n --arg i "$id" '{schema: "technologies/1", run_id: $i, dir: "/d", entries: [], texts: {}}' > "$L/t2.technologies.json"; ends t2; ok "a selection that is verified and empty: an empty list" 'tech "[]"'
begins t3 302; ends t3; ok "declared, and no state: not known, never empty" 'tech null'
begins t4 303; echo '{' > "$L/t4.technologies.json"; ends t4; ok "a state that cannot be read: not known" 'tech null'
begins t5 304; gave t5 16.5.3 t5-1; ends t5; ok "the state of another run: not known" 'tech null'
n=0; for c in '.entries[0].version = "/home/x"' '.entries[0].delivered.guide_sha256 = "b"' '.entries[0].delivered.bytes = "8000"' '.entries[0].late = "no"' '.partial = true'; do n=$((n+1))
  begins t6$n 305; gave t6$n 16.5.3; jq "$c" "$L/t6$n.technologies.json" > "$W/s" && cp "$W/s" "$L/t6$n.technologies.json"; ends t6$n; ok "a value that proves nothing, $c: not known" 'tech null'; done
declares no; begins t7 306; ends t7; ok "nothing declared: no key" 'tech "\"no key\""'
begins t8 307; declares yes; gave t8 16.4.1; ends t8; ok "declared once the run had begun: what its state says" 'tech "$(entry 16.4.1)"'
begins t9 308; f="$(open_of t9)"; declares no; ends t9; ok "declared when it began, not any more, and no state: not known" 'tech null'
echo '{' > "$W/bounds.json"; begins t10 309; declares no; ends t10; ok "a profile that could not be read: not known" 'tech null'
# Closed by another session, and a publication that fails, then is made again
declares yes; begins t11 310; gave t11 16.5.0; touch "$G/fail-post"; rr session-start <<<'{"session_id":"other","source":"startup"}' 2>/dev/null; ok "recovered: in the record that waits" '[ "$(jq -c .technologies "$L"/run-t11-*.json)" = "$(entry 16.5.0)" ]'
rm -f "${G:?}/fail-post" "${L:?}/t11.technologies.json"; rr publish; of 310; ok "  published later, its state gone since" 'tech "$(entry 16.5.0)"'
# Two runs of one session: each its own
begins t12 311; gave t12 16.5.1; sleep 1; begins t12 312; ok "a second run of the session: the first is closed with its own, and nothing is left of it" '[ "$(jq -c .technologies $(grep -l "\"issue\": 311" "$L"/run-t12-*.json))" = "$(entry 16.5.1)" ] && [ -z "$(ls "$L" | grep "^t12.technologies")" ]'
gave t12 16.5.2; ends t12; of 311; ok "  published: the first" 'tech "$(entry 16.5.1)"'; of 312; ok "  the second" 'tech "$(entry 16.5.2)"'
# The hook of the second run dies once the state is set aside and before the first run is closed
# It kills the processes of run-record.sh, by its full name: this test is named run-record.test.sh, and was at times killed with them
begins t13 313; gave t13 16.5.4; mkdir -p "$W/dies"; printf '#!/usr/bin/env bash\np=$PPID; while grep -qaF run-record.sh "/proc/$p/cmdline"; do n="$(cut -d" " -f4 "/proc/$p/stat")"; kill -9 "$p"; p="$n"; done\n' > "$W/dies/date"; chmod +x "$W/dies/date"
(jq -n '{session_id: "t13", command_name: "fix-issue", command_args: "314"}' | CLAUDE_PROJECT_DIR="$P" RUN_LOG_DIR="$L" AGENT_PROFILE="$W/bounds.json" PATH="$W/dies:$W/bin:$PATH" bash "$RR" expansion) >/dev/null 2>&1
ok "a rollover cut in the middle: the first run is still open, its state is no longer the session's" '[ -n "$(open_of t13)" ] && [ ! -e "$L/t13.technologies.json" ]'
sleep 1; begins t13 315; gave t13 16.5.5; ends t13; of 313; ok "  the next run closes it with its own" 'tech "$(entry 16.5.4)"'; of 315; ok "  and has its own" 'tech "$(entry 16.5.5)"'
begins t14 316; gave t14 16.5.6; (jq -n '{session_id: "t14", command_name: "fix-issue", command_args: "317"}' | CLAUDE_PROJECT_DIR="$P" RUN_LOG_DIR="$L" AGENT_PROFILE="$W/bounds.json" PATH="$W/dies:$W/bin:$PATH" bash "$RR" expansion) >/dev/null 2>&1
rr session-start <<<'{"session_id":"other","source":"startup"}' 2>/dev/null; of 316; ok "  or another session does" 'tech "$(entry 16.5.6)"'; ok "  and nothing is left aside" '[ -z "$(ls "$L" | grep "technologies.earlier")" ]'
echo '[]' > "$G/comments.json"; rm -f "${L:?}"/run-*.json; cp "$W/earlier.json" "$L/run-s14-2.json"; rr publish; last_record; ok "a record closed by an earlier version does not have the key" 'tech "\"no key\""'
if [ -n "${SHOW_RECORD:-}" ]; then cat "$(grep -l '"issue": 300,' "$G"/posts/*.md)"; fi     # the record that the first of these runs published

echo "== $pass passed, $fail failed"
[ "$fail" -eq 0 ]
