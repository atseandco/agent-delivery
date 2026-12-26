#!/usr/bin/env bash
# Tests for run-report.sh (issue #14): what it fetches, from whom, and what it reports from the file alone. A stub `gh`
# stands in for GitHub, and answers only the reads that the script is meant to make.
#
#   bash plugins/agent-delivery/skills/fix-issue/run-report.test.sh      # from the repository root
set -u
HERE="$(cd "$(dirname "$(realpath "$0")")" && pwd)"
R="$HERE/run-report.sh"
W="$(mktemp -d)"; trap 'rm -rf "$W"' EXIT
pass=0; fail=0
is() { if [ "$2" = "$3" ]; then echo "PASS $1"; pass=$((pass+1)); else printf 'FAIL %s\n  expected: %s\n  got:      %s\n' "$1" "$2" "$3"; fail=$((fail+1)); fi; }
ok() { if eval "$2"; then echo "PASS $1"; pass=$((pass+1)); else echo "FAIL $1"; fail=$((fail+1)); fi; }

# ---- a file of traces, one run a rule ---------------------------------------------------------------------------------
# Every run lasts one hour, on an issue of its own: run <issue> <jq change of the record> [<jq change of its pull request>]
: > "$W/runs"; : > "$W/pulls"; : > "$W/notes"
D="2026-12-16"
note() { jq -cn --argjson i "$1" --arg at "${D}T$2Z" --arg b "$3" '{issue: $i, id: ($i * 100), login: "bot", created_at: $at, body: $b}' >> "$W/notes"; }
run() {
  jq -n --argjson i "$1" --arg d "$D" '{schema: "run-record/1", run_id: "s\($i)-1", issue: $i, started_at: "\($d)T10:00:00Z", ended_at: "\($d)T11:00:00Z", duration_seconds: 3600,
    outcome: "pr-opened", pull_request: ($i + 1000), stop_reason: null, attempts_before: 0, attempt_limit: 3, review_cycles: {plan: 1, diff: 1},
    codex: {calls: [{step: "plan", cycle: 1, exit: 0, tokens: 100}, {step: "diff", cycle: 1, exit: 0, tokens: 200}], total_tokens: 300},
    claude_reviews: [{step: "plan", cycle: 1, seconds: 60}, {step: "diff", cycle: 1, seconds: 60}],
    claude_cost: {estimated_usd: 10, status: "estimated"},
    steps: [[1, "read", null], [2, "plan", 1], [3, "branch", null], [6, "verify", null], [7, "review", null], [7, "review", 1], [8, "commit", null], [9, "push", null]] | map({step: .[0], name: .[1], cycle: .[2]}), alerts: []}' \
    | jq "$2" > "$W/one"
  note "$1" 11:00:05 "$(printf 'Run record: x\n\n```json\n'; cat "$W/one"; printf '```')"
  [ "$(jq .pull_request "$W/one")" != null ] || return 0
  jq -n --argjson i "$1" --arg d "$D" '{number: ($i + 1000), title: "feat: x\($i)", draft: false, created_at: "\($d)T10:50:00Z", merged_by: "maint",
    body: "## Summary\n\nx\n\n## To weigh before merging\n\nNothing.\n\n## Verification\n\nx\n\n## Review\n\n- [ ] x\n\n## Closing\n\nCloses #\($i)\n",
    commits: [{date: "\($d)T10:45:00Z", subject: "feat: x\($i)", parents: 1}], files: ["src/a.txt"]}' | jq -c "${3:-.}" >> "$W/pulls"
}
plan() { note "$1" "${3:-10:20:00}" "$(printf 'Run plan: %s\n\n## Plan\n\nx' "$2")"; }
stop() { note "$1" "${3:-10:40:00}" "$(printf 'Run stopped: %s\n\n- Value: -' "$2")"; }
stopped() { run "$1" ".outcome = \"stopped\" | .pull_request = null | .stop_reason = \"$2\" | ${3:-.}"; stop "$1" "$2"; }

run 1 .; plan 1 continue                                                               # every rule followed
run 2 '.codex.calls |= reverse'; plan 2 continue                                       # the plan reviewed after the diff
run 3 .                                                                                # its plan was not posted
run 4 .; plan 4 stop                                                                   # it went on after "stop"
run 5 '.codex.calls += [{step: "diff", cycle: 2, exit: 0}, {step: "diff2", cycle: 1, exit: 0}] | .claude_reviews += [{step: "diff", cycle: 2}, {step: "diff2", cycle: 1}]'; plan 5 continue
run 6 '.codex.calls = [.codex.calls[0]] + [range(3) | {step: "diff", cycle: 1, exit: 5}]'; plan 6 continue   # three calls in one cycle, none valid
run 7 '.claude_reviews |= .[:1]'; plan 7 continue                                      # one reviewer only
stopped 8 because; plan 8 continue                                                     # a reason that is not in the list
run 9 '.outcome = "interrupted" | .pull_request = null'; plan 9 continue               # it ended without a word
stopped 10 failure '.codex.calls[1].exit = 8'; plan 10 continue                        # the call was too long: codex-review
run 11 .; plan 11 continue; stop 11 review 10:55:00                                    # a stop after its pull request
run 12 '.attempts_before = 3'; plan 12 continue                                        # the attempts were used up
run 13 . '.body |= sub("Closes #13"; "See #13") | .body = "Closes #13\n" + .body'; plan 13 continue          # not under Closing
run 14 . '.commits += [{date: "2026-12-16T10:46:00Z", subject: "fix: y", parents: 1}, {date: "2026-12-16T10:47:00Z", subject: "Merge", parents: 2}, {date: "2026-12-17T00:00:00Z", subject: "fix: later", parents: 1}]'; plan 14 continue
run 15 . '.title = "Another title"'; plan 15 continue
run 16 . '.files += ["infra/x.tf", "infra/y.tf"] | .body = "Changes protected paths (ADR-ORG-009 §4): `infra/x.tf`. Opened by #16, created by the maintainer.\n\n" + .body'; plan 16 continue
run 17 . '.body = "Changes protected paths (ADR-ORG-009 §4): `src/a.txt`. Opened by #17, created by the maintainer.\n\n" + .body'; plan 17 continue
run 18 . '.body |= sub("## Verification"; "## Tests")'; plan 18 continue
run 19 . '.body |= sub("Nothing."; [range(11) | "- point \(.)"] | join("\n"))'; plan 19 continue
run 20 . '.merged_by = "bot"'; plan 20 continue
run 21 . '.draft = true'; plan 21 continue                                             # a draft that does not say so
run 22 '.steps |= map(select(.step != 6))'; plan 22 continue
run 23 '.steps |= [.[] | select(.step != 8)] + [{step: 8, name: "commit", cycle: null}, {step: 7, name: "review", cycle: 2}]'; plan 23 continue
run 24 '.steps |= [.[0], .[2], .[1]] + .[3:]'; plan 24 continue                        # the branch before the plan's review
# The ordinary cases that look like one of these
run 30 '.codex.calls |= .[1:] | .claude_reviews |= .[1:] | .review_cycles = {diff: 1} | .steps |= map(select(.step != 2))'            # trivial: no plan
stopped 31 review '.codex.calls |= .[:1] | .codex.calls[0].cycle = 1 | .steps |= .[:2]'; plan 31 stop                                    # stopped at the plan's review
stopped 32 reviewer-unavailable '.codex.calls |= .[:1] | .codex.calls[0].exit = 6 | .claude_reviews |= .[:1] | .steps |= .[:2]'          # before any decision
run 33 . '.files += ["infra/x.tf"] | .body = "Changes protected paths (ADR-ORG-009 §4): `infra/x.tf`. Opened by #33, approved in the maintainer'"'"'s comment <URL>.\n\n" + .body'; plan 33 continue
stopped 34 attempts '.attempts_before = 3 | .codex = {calls: [], total_tokens: 0} | .claude_reviews = [] | .steps |= .[:1] | .duration_seconds = 60'
run 35 '.codex.calls += [{step: "plan-targeted", cycle: null, exit: 5}, {step: "plan-targeted", cycle: null, exit: 0}] | .claude_reviews += [{step: "plan-targeted", cycle: null}]'; plan 35 continue
run 36 '.codex.calls = [.codex.calls[0], {step: "diff", cycle: 1, exit: 1}, {step: "diff2", cycle: 1, exit: 0}, {step: "diff2", cycle: 2, exit: 0}] | .claude_reviews = [.codex.calls[] | {step, cycle}]'; plan 36 continue   # a call that failed evaluated nothing
run 37 .; plan 37 continue; plan 37 stop 10:30:00                                       # stopped on a protected path after the plan's review, then gone on
# The levels of the calls (issue #41): a refused output and its repeat, a call that failed then answered, a second cycle
run 38 '.codex.calls = [
  {step: "plan", cycle: 1, exit: 0, tokens: 10, seconds: 1, level: "routine", blocking: 5}, {step: "plan", cycle: 1, exit: 0, tokens: 20, seconds: 2, level: "routine", blocking: 2},
  {step: "plan", cycle: 2, exit: 0, tokens: 30, seconds: 3, level: "careful", blocking: 0}, {step: "plan-targeted", cycle: null, exit: 0, tokens: 1, seconds: 1, level: "routine", blocking: 1},
  {step: "diff", cycle: 1, exit: 1, tokens: null, seconds: 4, level: "critical", blocking: null}, {step: "diff", cycle: 1, exit: 0, tokens: 300, seconds: 40, level: "critical", blocking: 1},
  {step: "diff", cycle: 2, exit: 0, tokens: 40, seconds: 5, level: "routine", blocking: 0}]
  | .claude_reviews = [.codex.calls[] | {step, cycle}]'; plan 38 continue
run 39 '.codex.calls[1] += {seconds: 30, level: "critical", blocking: 0}'; plan 39 continue   # its plan was reviewed before the levels
# A record of an earlier version: what it did not measure, and what its skill did not ask yet
run 40 'del(.steps, .alerts, .claude_reviews) | .claude_cost = {estimated_usd: null, status: "not-read"}' '.body |= sub("## To weigh before merging\n\nNothing.\n\n"; "") | .commits[0].date = "2026-12-18T00:00:00Z"'; plan 40 continue; stop 40 failure 10:55:00
note 41 11:00:00 $'Run record: unreadable\n\n```json\n{"schema": \n```'
note 42 11:00:00 "$(printf 'Run record: another format\n\n```json\n{"schema": "run-record/2", "run_id": "z"}\n```')"
traces() { jq -n --slurpfile n "$W/notes" --slurpfile p "$W/pulls" '{schema: "run-traces/1", repository: "o/r", since: "2026-12-15T00:00:00Z", until: null, fetched_at: "2026-12-24T00:00:00Z",
  logins: {agent: "bot", maintainer: "maint"}, protected: ["^infra/.*$"], ignored: 2, comments: $n, pulls: $p}'; }
traces > "$W/t.json"

"$R" report --json "$W/t.json" > "$W/r.json" 2> "$W/err"; is "report --json: exit 0" 0 $?
not() { jq -r --arg i "$1" '.rules[] | select(.id == $i) | [.not[].issue] | sort | map(tostring) | join(" ")' "$W/r.json"; }
nm() { jq -r --arg i "$1" '.rules[] | select(.id == $i) | [.not_measured[].issue] | map(tostring) | join(" ")' "$W/r.json"; }
is "the plan is reviewed before the diff; a trivial change without a plan is no failure" "2" "$(not plan-first)"
is "a reviewed plan is posted; a reviewer that could not run leaves nothing to post" "3" "$(not plan-posted)"
is "a run goes on only after \"continue\"" "4" "$(not plan-continue)"
is "at most two cycles a step, whatever the files' names; a targeted check is no cycle" "5" "$(not two-cycles)"
is "at most one repeat in a cycle" "6" "$(not one-repeat)"
is "no pull request without a valid review of the diff" "6" "$(not diff-reviewed)"
is "both reviewers in each cycle" "7" "$(not both-reviewers)"
is "a stop has a known reason" "8" "$(not known-reason)"
is "a run that opens no pull request declares its stop" "9" "$(not stop-declared)"
is "the reason is the one that the failed call asks for" "10" "$(not reason-of-call)"
is "no stop once the pull request is open" "11" "$(not no-stop-after)"
is "attempts used up: the run stops there" "12" "$(not attempts)"
is "the issue is closed from Closing" "13" "$(not closes)"
is "one commit: a merge from main and what came after the run are not its own" "14" "$(not one-commit)"
is "the title is the commit's subject" "15" "$(not title)"
is "the first line names every protected path, and is there only for one" "16 17" "$(not protected-line)"
is "the template's headings" "18" "$(not headings)"
is "what to weigh, in ten lines" "19" "$(not weigh)"
is "the run does not merge" "20" "$(not no-merge)"
is "a draft says so" "21" "$(not draft-line)"
is "the verification before the review of the diff" "22" "$(not verify-first)"
is "the commit after the last review" "23" "$(not commit-last)"
is "the branch after the plan's review" "24" "$(not branch-after-plan)"
is "every rule has its test here" 23 "$(jq '.rules | length' "$W/r.json")"
ok "why a run did not follow one" '[ "$(jq -r ".rules[] | select(.id == \"protected-line\") | .not[0].why" "$W/r.json")" = "missing: infra/y.tf" ] && jq -e "[.rules[].not[] | select((.why | length) == 0 or (.run_id | length) == 0)] == []" "$W/r.json" >/dev/null'
is "each run is counted once for each rule" "[$(jq '.period.runs' "$W/r.json")]" "$(jq -c '[.rules[] | .followed + (.not | length) + (.not_measured | length) + .not_concerned] | unique' "$W/r.json")"
is "an old record: not measured, never a failure" "[]" "$(jq -c '[.rules[] | select(any(.not[]; .issue == 40)) | .id]' "$W/r.json")"
is "  the rules that its version did not measure, or may not have had" "both-reviewers branch-after-plan commit-last no-stop-after one-commit verify-first weigh" "$(jq -r '[.rules[] | select(any(.not_measured[]; .issue == 40)) | .id] | sort | join(" ")' "$W/r.json")"
ok "each rule comes with a section that the skill has" '(while IFS= read -r s; do grep -qhE "^#+ $s" "$HERE"/SKILL.md "$HERE"/*.md "$HERE"/steps/*.md || { echo "  absent: $s"; exit 1; }; done < <(jq -r ".rules[].section, .not_measurable[].section" "$W/r.json" | sort -u)) && [ -n "$(jq -r ".rules[].section" "$W/r.json")" ]'
ok "what no trace can show is said, with what it would take" 'jq -e ".not_measurable | length >= 5 and all(.[]; (.rule | length) > 0 and (.needed | length) > 0)" "$W/r.json" >/dev/null'
is "a record that cannot be read, or of another format, is counted apart" "2" "$(jq .period.unreadable "$W/r.json")"
is "the period: runs, outcomes, reasons" '[35,{"interrupted":1,"pr-opened":29,"stopped":5},{"attempts":1,"because":1,"failure":1,"review":1,"reviewer-unavailable":1}]' "$(jq -c '.period | [.runs, .outcomes, .stop_reasons]' "$W/r.json")"
is "medians, over the runs that measured" '{"minutes":{"median":60,"of":35},"codex_tokens":{"median":300,"of":34},"estimated_usd":{"median":10,"of":34}}' "$(jq -c '.period | {minutes, codex_tokens, estimated_usd}' "$W/r.json")"
is "the cycles of each step, a call that failed left out" '{"plan":{"1":31,"2":1},"diff":{"1":28,"2":2,"3":1}}' "$(jq -c '.period.cycles' "$W/r.json")"
lv() { jq -c --arg l "$1" '.period.levels[$l]' "$W/r.json"; }
is "a level: its calls, tokens and seconds, every call; its findings, a refused output left out" '{"calls":3,"tokens":{"total":500,"of":2},"seconds":{"total":74,"of":3},"blocking_findings":1,"reviews":2,"second_cycles":1}' "$(lv critical)"
is "  a targeted check is a call and no review; a second cycle counts for the level that made the first" '{"calls":4,"tokens":{"total":71,"of":4},"seconds":{"total":9,"of":4},"blocking_findings":3,"reviews":1,"second_cycles":1}' "$(lv routine)"
is "  a level that made second cycles only" '{"calls":1,"tokens":{"total":30,"of":1},"seconds":{"total":3,"of":1},"blocking_findings":0,"reviews":0,"second_cycles":0}' "$(lv careful)"
is "  the calls of the records without a level are counted apart" "$(jq '[.comments[].body | select(startswith("Run record:")) | (try (capture("```json\n(?<j>[\\s\\S]*?)\n```").j | fromjson) catch {}) | .codex.calls[]? | select(.level == null)] | length' "$W/t.json")" "$(jq '.period.calls_without_level' "$W/r.json")"
# ---- the same file, the same report; one form for a person ----------------------------------------------------------------
"$R" report "$W/t.json" > "$W/a.txt"; sleep 1; (cd / && TZ=Asia/Tokyo LC_ALL=C "$R" report "$W/t.json") > "$W/b.txt"
ok "the same file gives the same report, byte for byte" '[ -s "$W/a.txt" ] && cmp -s "$W/a.txt" "$W/b.txt"'
"$R" report --json "$W/t.json" | cmp -s - "$W/r.json"; is "  so does --json" 0 $?
jq '.comments |= reverse | .pulls |= reverse' "$W/t.json" > "$W/t2.json"; "$R" report "$W/t2.json" | cmp -s - "$W/a.txt"; is "  whatever the order of the traces" 0 $?
ok "for a person: the rule, its section, the counts and the runs" 'grep -qE "^ +28 +1 +0 +6 +.*subject" "$W/a.txt" && grep -A2 "subject" "$W/a.txt" | grep -qF "#15" && grep -qF "Not measurable" "$W/a.txt" && grep -qF "35 runs" "$W/a.txt"'
ok "  the levels, one line each" 'grep -qE "^level critical: 3 calls, 500 tokens \(over 2\), 74 seconds \(over 3\), 1 blocking findings; 1 of its 2 reviews needed a second cycle$" "$W/a.txt" && grep -qE "^calls without a level: [0-9]+" "$W/a.txt"'
ok "  and that the rules are those of this version" 'grep -qiF "earlier version" "$W/a.txt"'
jq '.comments = [] | .pulls = []' "$W/t.json" > "$W/none.json"; "$R" report "$W/none.json" > "$W/none.txt"; is "no run at all: said, exit 0" "0 yes" "$? $(grep -qF '0 runs' "$W/none.txt" && echo yes)"
echo '{"schema":"other"}' > "$W/bad.json"; "$R" report "$W/bad.json" > /dev/null 2>&1; is "another file: exit 2" 2 $?
"$R" report "$W/absent.json" > /dev/null 2>&1; is "no file: exit 2" 2 $?
"$R" fetch --since yesterday --out "$W/x" > /dev/null 2>&1; is "a date in another form: exit 2" 2 $?

# ---- what the second cycles of the diff were given (issue #43), in traces of their own --------------------------------------
: > "$W/notes"; : > "$W/pulls"
run 1 '.codex.calls += [{step: "diff", cycle: 2, exit: 5, tokens: 10, input: "correction", blocking: 7}, {step: "diff", cycle: 2, exit: 0, tokens: 30, input: "correction", blocking: 1}]'   # refused, then its repeat
run 2 '.codex.calls += [{step: "plan", cycle: 2, exit: 0, tokens: 9999}, {step: "diff", cycle: 2, exit: 0, tokens: 50, input: "correction", blocking: 0}]'
run 3 '.codex.calls += [{step: "diff", cycle: 2, exit: 6, tokens: null, input: "whole", blocking: null}, {step: "diff", cycle: 2, exit: 0, tokens: 700, input: "whole", blocking: 2}]'
run 4 '.codex.calls += [{step: "diff", cycle: 2, exit: 0, tokens: 800, level: "routine", blocking: 1}]'                  # a former record
traces > "$W/s.json"; "$R" report --json "$W/s.json" > "$W/s.out"; is "second cycles: exit 0" 0 $?; "$R" report "$W/s.json" > "$W/s.txt"
is "the second cycles of the diff, by input: calls, median tokens, findings of the accepted outputs" '{"correction":{"calls":3,"tokens":{"median":30,"of":3},"blocking_findings":1},"whole":{"calls":2,"tokens":{"median":700,"of":1},"blocking_findings":2}}' "$(jq -c '.period.second_cycle_inputs' "$W/s.out")"
is "  one of a former record is counted apart" 1 "$(jq '.period.second_cycles_without_input' "$W/s.out")"
ok "  for a person, one line each" 'grep -qxF "second cycles of the diff given the correction: 3 calls, median 30 tokens (over 3), 1 blocking findings" "$W/s.txt" && grep -qxF "second cycles of the diff given the whole: 2 calls, median 700 tokens (over 1), 2 blocking findings" "$W/s.txt" && grep -qE "^second cycles of the diff that do not say what they were given: 1" "$W/s.txt"'

# ---- fetch ----------------------------------------------------------------------------------------------------------------
P="$W/product"; git init -q "$P"; mkdir -p "$P/.claude" "$W/bin" "$W/gh"
printf '%s' '{"schema":"agent-profile/1","repository":"o/r","logins":{"agent":"bot","maintainer":"maint"},"decisions_index":"d.md","issues":{"convention":"c.md","classification":"labels","labels":[]},
 "protected_paths":[{"class":9,"patterns":["infra/**"]}],"verification":[{"paths":["**"],"commands":["true"]}],"run_bounds":{"attempts_per_issue":3,"main_moved_free_stops_per_issue":2,"minutes_per_run":180,"minutes_per_codex_review":15}}' > "$P/.claude/agent-profile.json"
cat > "$W/bin/gh" <<STUB
#!/usr/bin/env bash
echo "\$*" >> "$W/gh/calls"
[ ! -e "$W/gh/fail" ] || { echo "HTTP 502" >&2; exit 1; }
case "\$*" in
  *"repos/o/r/issues/comments?since=2026-12-15T00:00:00Z"*) jq '[map(select(.created_at >= "2026-12-15"))]' "$W/gh/comments" ;;
  *"repos/o/r/issues/comments?since=2026-12-14T22:00:00Z"*) jq '[.]' "$W/gh/comments" ;;
  *"repos/o/r/pulls/1050/commits?"*) echo '[[{"commit":{"message":"feat: a\n\nbody","committer":{"date":"2026-12-15T01:00:00Z"}},"parents":[{}]}]]' ;;
  *"repos/o/r/pulls/1050/files?"*) echo '[[{"filename":"infra/b.tf","previous_filename":"infra/a.tf"}],[{"filename":"c"}]]' ;;
  *"repos/o/r/pulls/1050") echo '{"number":1050,"title":"feat: a","draft":false,"body":null,"created_at":"2026-12-15T01:00:00Z","merged_by":{"login":"maint"}}' ;;
  *) echo "stub gh: unexpected \$*" >&2; exit 1 ;;
esac
STUB
chmod +x "$W/bin/gh"
c() { jq -cn --argjson id "$1" --arg l "$2" --arg at "$3" --arg b "$4" '{id: $id, user: {login: $l}, created_at: $at, issue_url: "https://api.github.com/repos/o/r/issues/50", body: $b}'; }
rec="$(printf 'Run record: x\n\n```json\n{"schema":"run-record/1","run_id":"a-1","issue":50,"started_at":"2026-12-14T22:00:00Z","ended_at":"2026-12-15T02:00:00Z","pull_request":1050,"outcome":"pr-opened"}\n```')"
{ c 1 bot 2026-12-14T23:00:00Z $'Run plan: continue\n\nx'; c 2 bot 2026-12-15T02:00:00Z "$rec"; c 3 stranger 2026-12-15T03:00:00Z "${rec//a-1/evil}"; c 4 stranger 2026-12-15T03:00:00Z "Run stopped: review"
  c 5 maint 2026-12-15T03:00:00Z "Thank you"; c 6 bot 2026-12-15T04:00:00Z $'Run stopped: failure\r\n\r\n- Value: -'; } | jq -s . > "$W/gh/comments"
get() { (cd "$P" && env -u CLAUDE_PROJECT_DIR -u AGENT_PROFILE PATH="$W/bin:$PATH" "$R" fetch "$@" 2>&1); }
get --since 2026-12-15 --out "$W/f.json" > "$W/f.out"; is "fetch: exit 0" 0 $?
is "only the logins of the profile, only the run's comments; the plan of a run that began before the period too" '[[1,"bot"],[2,"bot"],[6,"bot"]]' "$(jq -c '[.comments[] | [.id, .login]]' "$W/f.json")"
is "  the others are counted" 2 "$(jq .ignored "$W/f.json")"
is "the pull request: what the rules read, a file's former name included" '{"number":1050,"title":"feat: a","draft":false,"body":"","created_at":"2026-12-15T01:00:00Z","merged_by":"maint","commits":[{"date":"2026-12-15T01:00:00Z","subject":"feat: a","parents":1}],"files":["c","infra/a.tf","infra/b.tf"]}' "$(jq -c '.pulls[0]' "$W/f.json")"
is "the protected paths of the profile" '["^infra/.*$"]' "$(jq -c .protected "$W/f.json")"
ok "report reads that file alone" ': > "$W/gh/calls"; (cd / && PATH="$W/bin:$PATH" "$R" report "$W/f.json") > "$W/f.txt" && grep -qF "1 runs" "$W/f.txt" && [ ! -s "$W/gh/calls" ]'
get --since 2026-12-15 --until 2026-12-15 --out "$W/u.json" > /dev/null; is "a period that ends before a record: the record is out of it" 0 "$("$R" report --json "$W/u.json" | jq .period.runs)"
touch "$W/gh/fail"; before="$(cat "$W/f.json")"; get --since 2026-12-15 --out "$W/f.json" > "$W/f.out"; is "GitHub fails: exit 2, the file as it was" "2 same" "$? $([ "$(cat "$W/f.json")" = "$before" ] && echo same)"
ok "it writes nothing on GitHub" '! grep -nE "^[^#]*gh .*(-X|-f |-F |--method|comment|edit|create)" "$R"'

echo "== $pass passed, $fail failed"
[ "$fail" -eq 0 ]
