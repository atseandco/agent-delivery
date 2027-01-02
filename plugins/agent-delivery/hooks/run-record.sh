#!/usr/bin/env bash
# Run records of agent runs (issue #371). The agent never posts a record: hooks and
# review.sh collect it, this script closes and publishes it.
#
#   run-record.sh statusline      status line command: writes the session's cost snapshot, prints a short status
#                                 line. In a run, it begins with the issue, the step, its cycle, the minutes since it
#                                 began and the attempt, and before them the loop that the run is in (issue #14)
#   run-record.sh expansion       UserPromptExpansion on /fix-issue <N>: closes any open run
#                                 of the session, starts a new one
#   run-record.sh session-end     SessionEnd: closes the session's open run, publishes
#   run-record.sh session-start   SessionStart: closes runs left open by a session that ended
#                                 without SessionEnd, publishes every unpublished record
#   run-record.sh subagent-start  SubagentStart, SubagentStop and PreToolUse (Read) of the reviewer
#   run-record.sh subagent-stop   subagent: when each of its reviews starts and ends, and the input it
#   run-record.sh subagent-read   reads, whose name gives the step and the cycle (issue #10)
#   run-record.sh publish         publishes every closed, unpublished record of the workspace
#
# A workspace, a Claude Code session, a run (one /fix-issue invocation, its run_id) and an
# attempt (#370) are distinct. State lives in .claude/logs/runs/ (ignored by git;
# RUN_LOG_DIR overrides it, for tests): <session>.cost.json, run-<run_id>.json,
# <session>.watch.json (the steps and the loops of the session's run, created here, kept by run-watch.sh),
# codex-calls.jsonl (written by review.sh), claude-reviews.jsonl (the subagent-* modes),
# docker-lock.jsonl (written by scripts/ci/docker-lock.sh, #494), and errors.log, where the standard error of gh
# and attempts.sh is kept, since a hook's own output is not shown. A record is published
# once, as a comment on
# the run's issue: first line "Run record: <outcome> on #<N>, ...", then a JSON block in the
# format "run-record/1" (issues-convention.md). A version only adds keys to it: one that a record
# lacks is one that its version did not measure. pull_request_opened_at (atseandco/agent-delivery#90) is when GitHub created the pull request
# that pull_request names, null without one; ended_at stays the end of the session. codex.calls holds {step, cycle, exit, tokens, model,
# effort, seconds, level, model_asked, codex_version, blocking, quota, readings, input, input_rule}, where quota is what was left of the reviewer's quota
# before and after the call, {before, after, beside, window_back, usable}, each window {left, back} in percent and seconds, usable saying
# whether it measures this call alone (skills/fix-issue/codex-quota.sh), readings is what its commands returned, {commands, bytes, largest}, counted
# from the call's log (review.sh), largest being sizes alone: this record is published, and the text of a command stays in codex-calls.jsonl; input is what a second cycle of the diff review was
# given, "correction" or "whole", with the rule that decided it, where model and effort are what Codex printed, and claude_reviews {step, cycle, seconds}, one entry per call, a repeat included;
# what could not be read is null. The targeted check of the plan (issue #25) is the step "plan-targeted", with a
# null cycle: it is no cycle, and review_cycles leaves it out. steps {step, name, cycle, began_at} are those that run-watch.sh
# saw, in order, and alerts {kind, count, repeats} the loops it warned of: alerts raised, and the most repetitions; both are null
# when its state could not be read. claude_tokens (issue #46) holds, from the session's transcript, the requests and the input, cache_read, cache_write
# (of it, cache_write_1h) and output tokens of each step and of each subagent, with the size of the context and its compactions: see
# skills/fix-issue/run-tokens.sh, whose steps are seen in the commands; null when the transcript could not be read. technologies
# (atseandco/agent-delivery#83) holds one entry for each installation of a technology that the run was given, from the state that skills/fix-issue/technology.sh keeps:
# {name, version, guide_sha256, bytes, step, late, restorations, measures: {runs, before, after, over}}, where bytes is what that delivery put in the
# conversation and measures are counts, null for one that is not known, never what was measured. [] is a selection that was verified and is empty. null is not
# known: a state that cannot be read, is another run's, was begun again, or gave nothing though its selection was refused or held a technology; none, though the profile declares technologies; or a profile that could not be
# read. No key: nothing declared, or a version that did not record it. No text of a command is in a record: it is public. Publication is idempotent on run_id; a
# record that could not be published stays pending and is retried at the next session start.
#
# The estimated cost is the run's share of the session's cumulative cost the status line
# reports, a client-side estimate at list price, never a billed amount. An unavailable or
# stale measure is recorded as such, never as zero. No bound reads it (#370).

set -uo pipefail

ROOT="${CLAUDE_PROJECT_DIR:-$(pwd)}"
STATE="${RUN_LOG_DIR:-$ROOT/.claude/logs/runs}"
REVIEWER="agent-delivery:reviewer"
BOUNDS="${AGENT_PROFILE:-$ROOT/.claude/agent-profile.json}"
[ "${1:-}" = statusline ] || HERE="$(dirname "$(realpath "$0")")"   # the status line is run often: it starts no program it can spare
ATTEMPTS="${HERE:-}/../skills/fix-issue/attempts.sh"
WITHHELD="${HERE:-}/../skills/fix-issue/withheld.sh"
TOKENS="${HERE:-}/../skills/fix-issue/run-tokens.sh"
TECHNOLOGY="${HERE:-}/../skills/fix-issue/technology.sh"

command -v jq >/dev/null 2>&1 || { echo "run-record: jq is required" >&2; exit 1; }
[ -d "$STATE" ] || mkdir -p "$STATE" 2>/dev/null || { echo "run-record: cannot create $STATE" >&2; exit 1; }
LOG="$STATE/errors.log"

iso() { date -u -d "@$1" +%Y-%m-%dT%H:%M:%SZ; }
log() { printf '%s run-record %s: %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "${MODE:-}" "$*" >>"$LOG"; }
now() { date +%s; }
read_input() { input="$(cat)"; session="$(jq -r '.session_id // empty' <<<"$input" 2>/dev/null)"
  case "$session" in ''|*[!A-Za-z0-9._-]*) session="" ;; esac; }

# What the run was given of its technologies, as the record holds it; nothing when it declares none. The state is the session's, or the one that the
# next run set aside: its run_id says whose it is. It comes before what the profile said when the run began, since main can bring the declaration later.
given_to() { # file
  local id sess state got rc found="" twice=0 doubt=0
  id="$(jq -r .run_id "$1")"; sess="$(jq -r .session_id "$1")"
  for state in "$STATE/$sess.technologies.json" "$STATE/$sess.technologies.earlier."*; do
    [ -e "$state" ] || continue
    got="$(bash "$TECHNOLOGY" recorded "$state" "$id" 2>>"$LOG")"; rc=$?
    if [ "$rc" -eq 0 ] && [ -n "$got" ]; then [ -z "$found" ] || twice=1; found="$got"
    elif [ "$rc" -ne 1 ] || [[ "$state" == *.json ]]; then doubt=1; fi
  done
  if [ "$twice" -eq 1 ]; then echo null
  elif [ -n "$found" ]; then printf '%s\n' "$found"
  elif [ "$doubt" -eq 1 ] || [ "$(jq -r 'if has("technologies_declared") then .technologies_declared != false else false end' "$1")" = true ]; then echo null; fi
}
# Removes what was set aside for the runs of a session, once none of them is open
settle_aside() { # session
  local f
  for f in "$STATE"/run-*.json; do
    [ -e "$f" ] && [ "$(jq -r '.status + " " + .session_id' "$f")" = "open $1" ] && return 0
  done
  rm -f -- "${STATE:?}/$1.technologies.earlier."*
}

# Closes one run file: end time, cost share, Codex calls in the run's window.
close_run() { # file end_epoch end_source
  local f="$1" end="$2" src="$3" start sess cost_file c_end c_at c_start base status share
  start="$(jq -r .started_epoch "$f")"; sess="$(jq -r .session_id "$f")"
  cost_file="$STATE/$sess.cost.json"
  c_start="$(jq -r '.cost_start_usd // empty' "$f")"; base="$(jq -r .cost_baseline "$f")"
  status="not-read"; share="null"
  if [ -s "$cost_file" ]; then
    c_end="$(jq -r '.cost_usd // empty' "$cost_file")"; c_at="$(jq -r '.measured_epoch // 0' "$cost_file")"
    if [ -n "$c_end" ] && [ "$c_at" -ge "$start" ]; then
      share="$(jq -n --argjson e "$c_end" --argjson s "${c_start:-0}" '($e - $s) * 10000 | round / 10000')"; status="estimated"
    elif [ -n "$c_end" ]; then status="stale"; fi
  fi
  local calls="[]"
  if [ -s "$STATE/codex-calls.jsonl" ]; then
    calls="$(jq -s --argjson s "$start" --argjson e "$end" '[ .[] | select(.at_epoch >= $s and .at_epoch <= $e) ]' "$STATE/codex-calls.jsonl")"
  fi
  # The subagent's reviews of this session that started in the run's window. A review is what goes from a
  # start to the last stop before the next start of the same agent; a log missing or unreadable is null.
  local reviews="null" r
  if [ -s "$STATE/claude-reviews.jsonl" ]; then
    r="$(jq -s -c --arg sess "$sess" --argjson s "$start" --argjson e "$end" '
      [ reduce (.[] | select(.session == $sess)) as $v ({};
          if $v.event == "start" then .[$v.agent] += [{at: $v.at_epoch, step: null, cycle: null, seconds: null}]
          elif (.[$v.agent] // []) == [] then .
          elif $v.event == "read" then .[$v.agent][-1] |= (if .step == null then . + {step: $v.step, cycle: $v.cycle} else . end)
          else .[$v.agent][-1] |= (.seconds = $v.at_epoch - .at) end) | .[][] ]
      | map(select(.at >= $s and .at <= $e)) | sort_by(.at) | map({step, cycle, seconds})' \
      "$STATE/claude-reviews.jsonl" 2>>"$LOG")" && reviews="$r" || log "unreadable claude-reviews.jsonl"
  fi
  # Docker workloads in the run's window, from scripts/ci/docker-lock.sh (#494); a log that is
  # missing or unreadable is recorded as not read, never as zero.
  local docker='{"status":"not-read","workloads":null,"waited_seconds":null,"held_seconds":null}' d
  if [ -s "$STATE/docker-lock.jsonl" ]; then
    d="$(jq -s -c --argjson s "$start" --argjson e "$end" '
      [ .[] | select(.at_epoch >= $s and .at_epoch <= $e) ]
      | {status: "measured", workloads: length,
         waited_seconds: (map(.waited_s) | add // 0), held_seconds: (map(.held_s) | add // 0)}' \
      "$STATE/docker-lock.jsonl" 2>>"$LOG")" && docker="$d" || log "unreadable docker-lock.jsonl"
  fi
  # What run-watch.sh saw of this very run: the steps and the kinds of alert, never the text that goes with one
  local seen='{"steps":null,"alerts":null}' w
  if [ -s "$STATE/$sess.watch.json" ]; then
    w="$(jq -c --arg id "$(jq -r .run_id "$f")" 'select(.run_id == $id) | {
        steps: [ .steps[] | {step, name, cycle, began_at: (.began | todate)} ],
        alerts: [ .alerts | to_entries[] | {kind: .key, count: .value.count, repeats: .value.repeats} ] }' \
      "$STATE/$sess.watch.json" 2>>"$LOG")" || log "unreadable $sess.watch.json"
    [ -z "$w" ] || seen="$w"
  fi
  # The tokens of the run, from the transcript whose path the run's first hook received
  local spent="null" transcript
  transcript="$(jq -r '.transcript // empty' "$f")"
  if [[ "$transcript" != *.jsonl ]]; then log "no transcript is known for run $(jq -r .run_id "$f")"
  elif w="$(timeout 15 bash "$TOKENS" --json --from "$start" --to "$end" "$transcript" 2>>"$LOG" \
      | jq -ce '{models, steps, subagents, context_first, context_peak, compactions}' 2>>"$LOG")"; then spent="$w"
  else log "the tokens of run $(jq -r .run_id "$f") were not read"; fi
  local given; given="$(given_to "$f")"
  local tmp; tmp="$(mktemp)"
  jq --arg given "$given" --argjson spent "$spent" --argjson seen "$seen" --argjson end "$end" --arg endiso "$(iso "$end")" --arg src "$src" --argjson share "$share" \
     --arg status "$status" --argjson calls "$calls" --argjson docker "$docker" --argjson reviews "$reviews" '
    .status = "closed" | .ended_epoch = $end | .ended_at = $endiso | .end_source = $src
    | .duration_seconds = ($end - .started_epoch)
    | .codex = { calls: [ $calls[] | {step, cycle, exit, tokens, model, effort, seconds, level, model_asked, codex_version, blocking, quota,
                   readings: (.readings | if . == null then null else {commands, bytes, largest: [.largest[]?.bytes]} end), input, input_rule} ],
                 total_tokens: ([ $calls[] | .tokens // 0 ] | add // 0) }
    | .review_cycles = ([ $calls[] | select(.step != null and .cycle != null) ] | group_by(.step)
                        | map({ key: .[0].step, value: (map(.cycle) | max) }) | from_entries)
    | .claude_reviews = $reviews
    | .docker = $docker | . + $seen | .claude_tokens = $spent | del(.transcript, .technologies_declared)
    | (if $given == "" then . else .technologies = ($given | fromjson) end)
    | .claude_cost = { estimated_usd: $share, status: $status, baseline: .cost_baseline,
                       note: "client-side estimate at list price from the status line; not a billed amount" }' \
     "$f" > "$tmp" && mv "$tmp" "$f"
}

# Reads the run's outcome from GitHub: a pull request that closes the issue, opened after the
# run started, else a stop declared after it started by a login of the profile, else interrupted: anyone may
# comment on a public issue, and attempts.sh reads the same logins. Without a profile that names them, the only
# stop that a run can declare is "setup", and no other is read. The timeline and the
# comments reach jq through files: an issue's timeline can pass the size Linux allows a single
# command-line argument (128 KiB), and jq then fails with "Argument list too long".
resolve_outcome() { # file repo -> prints JSON {outcome, pull_request, pull_request_opened_at, stop_reason}
  local f="$1" repo="$2" issue started ended tl cm rc logins
  logins="$(jq -c '[.logins.agent, .logins.maintainer] | map(strings | select(. != "")) | select(length == 2)' "$BOUNDS" 2>/dev/null)"
  issue="$(jq -r .issue "$f")"; started="$(jq -r .started_at "$f")"; ended="$(jq -r .ended_at "$f")"
  tl="$(mktemp)"; cm="$(mktemp)"
  if ! gh api --paginate --slurp "repos/$repo/issues/$issue/timeline?per_page=100" 2>>"$LOG" | jq 'add // []' > "$tl" \
     || ! gh api --paginate --slurp "repos/$repo/issues/$issue/comments?per_page=100" 2>>"$LOG" | jq 'add // []' > "$cm"; then
    log "cannot read the timeline or the comments of #$issue"; rm -f "$tl" "$cm"; return 1
  fi
  jq -n --slurpfile t "$tl" --slurpfile c "$cm" --arg repo "$repo" --arg n "$issue" \
        --arg s "$started" --arg e "$ended" --argjson logins "${logins:-null}" '
    $t[0] as $t | $c[0] as $c
    | ([ $t[] | select(.event == "cross-referenced") | .source.issue
       | select(.pull_request != null and .repository.full_name == $repo)
       | select((.body // "") | test("(?i)\\b(close[sd]?|fix(e[sd])?|resolve[sd]?) #" + $n + "\\b"))
       | select(.created_at >= $s and .created_at <= $e) ] | sort_by(.created_at) | first) as $pr
    | ([ $c[] | select(.created_at >= $s and .created_at <= $e)
         | ((.body // "") | split("\n")[0] | sub("\r$"; "") | capture("^Run stopped: (?<r>[a-z-]+)$").r) as $r
         | select(if $logins == null then $r == "setup" else .user.login | IN($logins[]) end) | $r ]
       | last) as $stop
    | if $pr != null then {outcome: "pr-opened", pull_request: $pr.number, pull_request_opened_at: $pr.created_at, stop_reason: null}
      elif $stop != null then {outcome: "stopped", pull_request: null, pull_request_opened_at: null, stop_reason: $stop}
      else {outcome: "interrupted", pull_request: null, pull_request_opened_at: null, stop_reason: null} end' 2>>"$LOG"
  rc=$?; rm -f "$tl" "$cm"
  [ "$rc" -eq 0 ] || log "cannot resolve the outcome of #$issue (jq exit $rc)"
  return "$rc"
}

publish() {
  local f repo published=0 failed=0
  shopt -s nullglob
  local files=("$STATE"/run-*.json)
  [ ${#files[@]} -gt 0 ] || return 0
  repo="$(cd "$ROOT" && gh api "repos/{owner}/{repo}" --jq .full_name 2>>"$LOG")" || {
    log "cannot resolve the repository; records stay pending"
    echo "run-record: cannot resolve the repository; records stay pending" >&2; return 1; }
  for f in "${files[@]}"; do
    [ "$(jq -r .status "$f")" = closed ] || continue
    local id issue outcome existing body tmp
    id="$(jq -r .run_id "$f")"; issue="$(jq -r .issue "$f")"
    outcome="$(resolve_outcome "$f" "$repo")" || { failed=$((failed+1)); continue; }
    # Idempotent: a record already on the issue is not posted again.
    existing="$(gh api --paginate --slurp "repos/$repo/issues/$issue/comments?per_page=100" 2>>"$LOG" \
      | jq --arg id "$id" '[ add // [] | .[] | select((.body // "") | contains("\"run_id\": \"" + $id + "\"")) ] | length')" \
      || { log "cannot read the comments of #$issue to check run $id"; failed=$((failed+1)); continue; }
    tmp="$(mktemp)"
    jq --argjson o "$outcome" --arg repo "$repo" '. + $o + {repository: $repo}
      | {schema, run_id, repository, issue, workspace, session_id, started_at, ended_at, end_source,
         duration_seconds, outcome, pull_request, pull_request_opened_at, stop_reason, attempts_before, attempt_limit,
         review_cycles, codex, claude_reviews, docker, claude_cost}
        + (if has("steps") then {steps, alerts} else {} end) + (if has("claude_tokens") then {claude_tokens} else {} end)
        + (if has("technologies") then {technologies} else {} end)' "$f" > "$tmp.json"
    if [ "$existing" -eq 0 ]; then
      body="$(jq -r '"Run record: \(.outcome)\(if .pull_request then " #\(.pull_request)" elif .stop_reason then " (\(.stop_reason))" else "" end) on #\(.issue), \(.duration_seconds / 60 | floor) min, run \(.run_id)"' "$tmp.json")"
      { printf '%s\n\n```json\n' "$body"; jq . "$tmp.json"; printf '```\n'; } > "$tmp"
      if ! (cd "$ROOT" && bash "$WITHHELD" check "$tmp") 2>>"$LOG" >/dev/null; then
        log "the record of run $id is not posted: withheld.sh check refused it"
        failed=$((failed+1)); rm -f "$tmp" "$tmp.json"; continue
      fi
      if ! gh api "repos/$repo/issues/$issue/comments" -F "body=@$tmp" >/dev/null 2>>"$LOG"; then
        log "cannot post the record of run $id on #$issue"
        failed=$((failed+1)); rm -f "$tmp" "$tmp.json"; continue
      fi
    fi
    mv "$tmp.json" "${f%.json}.published.json"; rm -f "$f" "$tmp"
    published=$((published+1))
  done
  [ "$failed" -eq 0 ] || { echo "run-record: $failed record(s) not published; they stay pending" >&2; return 1; }
}

# The status line's two outputs, a line each: the cost snapshot, then what is shown, in 100 columns at most. When it is too long, the
# model goes first, then the cost and the time of the session, then the size of the context, then what the loop repeats.
LINE='
  now as $t
  | (.model.display_name // "Claude") as $model
  | "est. $\((.cost.total_cost_usd // 0) * 100 | round / 100) · \((.cost.total_duration_ms // 0) / 60000 | floor) min" as $spent
  | (.context_window.total_input_tokens? // 0 | if type == "number" and . > 0 then "context \([. / 1000 | round, 1] | max)k" else null end) as $context
  | ((try ($w | fromjson) catch null) as $r
     | try ($r.steps[-1] | [
         "#\($r.issue | numbers) · \(.step | numbers) \(.name | strings)\(if .reason then " (\(.reason))" else "" end)\(if .cycle then " c\(.cycle)" else "" end) \([$t - .began, 0] | max / 60 | floor) min",
         "attempt \($r.attempt // "?")/\($r.limit // "?")" ] | join(" · ")) catch null) as $run
  | (if $run == null then null else (try ($w | fromjson).live catch null) end) as $loop
  | (if $loop == null then null else "LOOP \($loop.n)x \({failure: "fails", refusal: "refused", "back-and-forth": "back and forth"}[$loop.kind])" end) as $alert
  | (if $alert == null then null else "\($alert): \($loop.what)" end) as $full
  | def line: map(select(. != null)) | join(" · ");
    ({cost_usd: (.cost.total_cost_usd // null), duration_ms: (.cost.total_duration_ms // null), measured_epoch: ($t | floor)} | tojson),
    (if $run == null then [$model, $context, $spent] | line
     else first((([$full, $run, $context, $model, $spent], [$full, $run, $context, $spent], [$full, $run, $context], [$full, $run], [$alert, $run]) | line | select(length <= 100)),
                ([$alert, $run] | line | .[0:100])) end)'

MODE="${1:-}"
case "$MODE" in
  statusline)
    # Claude Code cancels it when another update comes: all is read and computed first, then the snapshot takes its place
    # in one move, then the line is printed whole.
    input="$(cat)"; watch=/dev/null; session=""
    if [[ "$input" =~ \"session_id\"[[:space:]]*:[[:space:]]*\"([A-Za-z0-9._-]+)\" ]]; then
      session="${BASH_REMATCH[1]}"; [ ! -r "$STATE/$session.watch.json" ] || watch="$STATE/$session.watch.json"
    fi
    out="$(jq -r --rawfile w "$watch" "$LINE" <<<"$input" 2>/dev/null)" || exit 0
    if [ -n "$session" ]; then
      printf '%s\n' "${out%%$'\n'*}" > "$STATE/$session.cost.json.tmp" && mv -f "$STATE/$session.cost.json.tmp" "$STATE/$session.cost.json"
    fi 2>/dev/null
    printf '%s\n' "${out#*$'\n'}"
    exit 0
    ;;
  expansion)
    read_input
    [ -n "$session" ] || exit 0
    name="$(jq -r '.command_name // empty' <<<"$input")"; args="$(jq -r '.command_args // empty' <<<"$input")"
    [[ "$name" =~ (^|:)fix-issue$ ]] || exit 0
    issue="${args%% *}"; case "$issue" in ''|*[!0-9]*) exit 0 ;; esac
    # First of all, so that nothing that fails below leaves them to this run: what the earlier one was given (technology.sh). It is set aside, since the
    # record of that run, closed below or by another session if this hook stops here, is made from it
    given="$STATE/$session.technologies.json"
    [ ! -e "$given" ] || mv -f -- "$given" "$STATE/$session.technologies.earlier.$$" 2>/dev/null || rm -f -- "$given"
    rm -f -- "$STATE/$session.opened"   # the pull request of the session's earlier run (pr-checks.sh)
    t="$(now)"
    for f in "$STATE"/run-*.json; do
      [ -e "$f" ] || continue
      [ "$(jq -r '.status + " " + .session_id' "$f")" = "open $session" ] && close_run "$f" "$t" "next-run"
    done
    settle_aside "$session"
    # From the repository root, as publish resolves the repository; the script's error is kept.
    counted="$(cd "$ROOT" && timeout 20 bash "$ATTEMPTS" "$issue" 2>>"$LOG")"; rc=$?
    before="$(sed -n 's/^attempts: \([0-9]*\) on.*/\1/p' <<<"$counted")"
    [ -n "$before" ] || log "attempts.sh gave no count for #$issue (exit $rc)"
    # The limit attempts.sh applied, the maintainer's grants included (#388); the bounds
    # file's value only when attempts.sh gave no line.
    limit="$(sed -n 's/.*); limit \([0-9]*\) (.*/\1/p' <<<"$counted")"
    [ -n "$limit" ] || limit="$(jq -r '.run_bounds.attempts_per_issue // empty' "$BOUNDS" 2>/dev/null)"
    cstart="null"; base="assumed-zero"
    if [ -s "$STATE/$session.cost.json" ] && [ "$(jq -r '.cost_usd // empty' "$STATE/$session.cost.json")" != "" ]; then
      cstart="$(jq -r .cost_usd "$STATE/$session.cost.json")"; base="snapshot"
    fi
    declared="$(jq -c 'if type == "object" then has("technologies") else null end' "$BOUNDS" 2>/dev/null)"
    case "$declared" in true|false) ;; *) declared=null ;; esac
    id="$session-$t"
    jq -n --argjson declared "$declared" --arg id "$id" --argjson issue "$issue" --arg ws "$(basename "$ROOT")" --arg sess "$session" \
          --argjson t "$t" --arg tiso "$(iso "$t")" --arg before "$before" --arg limit "$limit" \
          --argjson cstart "$cstart" --arg base "$base" --arg transcript "$(jq -r '.transcript_path // empty' <<<"$input")" '
      {schema: "run-record/1", run_id: $id, issue: $issue, workspace: $ws, session_id: $sess,
       status: "open", started_epoch: $t, started_at: $tiso,
       attempts_before: (if $before == "" then null else ($before | tonumber) end),
       attempt_limit: (if $limit == "" then null else ($limit | tonumber) end),
       cost_start_usd: $cstart, cost_baseline: $base, transcript: $transcript, technologies_declared: $declared}' > "$STATE/run-$id.json"
    # What run-watch.sh observes from here on: the event that brought us here is step 1
    jq -c '{run_id, issue, attempt: (if .attempts_before == null then null else .attempts_before + 1 end), limit: .attempt_limit,
            now: 1, steps: [{step: 1, name: "read", cycle: null, began: .started_epoch}],
            alerts: {}, live: null, fails: {}, seen: {}, refused: {}, files: {}, moves: {}}' "$STATE/run-$id.json" > "$STATE/$session.watch.json.new" 2>>"$LOG" \
      && mv -f "$STATE/$session.watch.json.new" "$STATE/$session.watch.json" || log "the steps of run $id will not be seen"
    exit 0
    ;;
  subagent-start|subagent-stop|subagent-read)
    read_input
    agent="$(jq -r --arg r "$REVIEWER" 'select(.agent_type == $r) | .agent_id // empty' <<<"$input" 2>/dev/null)"
    { [ -n "$session" ] && [ -n "$agent" ]; } || exit 0
    step=""; cycle="null"
    if [ "$MODE" = subagent-read ]; then
      read_path="$(jq -r '.tool_input.file_path // empty' <<<"$input")"
      if [[ "${read_path##*/}" =~ ^(.+)-c([0-9]+)-claude\.in$ ]]; then step="${BASH_REMATCH[1]}"; cycle="$((10#${BASH_REMATCH[2]}))"
      elif [ "${read_path##*/}" = plan-targeted-claude.in ]; then step="plan-targeted"
      else exit 0; fi
    fi
    jq -cn --argjson at "$(now)" --arg e "${MODE#subagent-}" --arg s "$session" --arg a "$agent" --arg step "$step" --argjson c "$cycle" \
      '{at_epoch: $at, event: $e, session: $s, agent: $a} + (if $step == "" then {} else {step: $step, cycle: $c} end)' \
      >> "$STATE/claude-reviews.jsonl" 2>>"$LOG" || log "a review of the subagent was not logged"
    exit 0
    ;;
  session-end)
    read_input
    t="$(now)"
    for f in "$STATE"/run-*.json; do
      [ -e "$f" ] || continue
      [ "$(jq -r '.status + " " + .session_id' "$f")" = "open $session" ] && close_run "$f" "$t" "session-end"
    done
    [ -z "$session" ] || settle_aside "$session"
    publish
    exit 0
    ;;
  session-start)
    read_input
    # A run left open by another session ended without SessionEnd (terminal closed, process
    # killed): its end is the last status line update of its session, else its start.
    for f in "$STATE"/run-*.json; do
      [ -e "$f" ] || continue
      [ "$(jq -r .status "$f")" = open ] || continue
      s="$(jq -r .session_id "$f")"; [ "$s" = "$session" ] && continue
      end="$(jq -r '.measured_epoch // empty' "$STATE/$s.cost.json" 2>/dev/null)"
      st="$(jq -r .started_epoch "$f")"
      { [ -n "$end" ] && [ "$end" -ge "$st" ]; } || end="$st"
      close_run "$f" "$end" "recovered"
      settle_aside "$s"
    done
    publish
    exit 0
    ;;
  publish) publish; exit $? ;;
  *) echo "usage: run-record.sh statusline|expansion|subagent-start|subagent-stop|subagent-read|session-end|session-start|publish" >&2; exit 2 ;;
esac
