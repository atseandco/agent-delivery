# The rules of SKILL.md that the traces of a run can prove or refute (issue #14), and the report of run-report.sh.

# ---- the traces ------------------------------------------------------------------------------------------------------
# The comments that a run posts, from the logins of the profile
def traces($logins):
  map(select((.body // "") | test("^Run (record|plan|stopped):"))) as $all
  | [ $all[] | select(.user.login | IN($logins.agent, $logins.maintainer)) ] as $ours
  | {ignored: (($all | length) - ($ours | length)),
     comments: ($ours | map({issue: (.issue_url | split("/") | last | tonumber), id, login: .user.login, created_at, body: (.body | gsub("\r"; ""))}) | sort_by(.id))};
def posted($since; $until): select(.created_at >= $since and (($until // "") == "" or .created_at < $until));
# The record that a comment holds; nothing when it cannot be read
def record: select(.body | startswith("Run record:"))
  | (try (.body | capture("```json\n(?<j>[\\s\\S]*?)\n```").j | fromjson) catch null)
  | select(type == "object" and .schema == "run-record/1" and (.run_id | type) == "string" and (.started_at | type) == "string" and (.ended_at | type) == "string");

def first_line: split("\n")[0];
def runs:
  . as $f
  | ([ $f.comments[] | posted($f.since; $f.until) | record ] | unique_by(.run_id) | sort_by([.started_at, .run_id]))
  | map(. as $r
    | [ $f.comments[] | select(.issue == $r.issue and .created_at >= $r.started_at and .created_at <= $r.ended_at) ] as $said
    | . + {
        calls: (.codex.calls // null),
        plans: ($said | sort_by(.created_at) | map(select(.body | startswith("Run plan:")) | .body | first_line | ltrimstr("Run plan: "))),
        stops: ($said | sort_by(.created_at) | map(select(.body | startswith("Run stopped:")) | {at: .created_at, reason: (.body | first_line | ltrimstr("Run stopped: "))})),
        pr: (if .pull_request == null then null else [ $f.pulls[] | select(.number == $r.pull_request) ][0] end),
        protected: $f.protected, merger: $f.logins.agent });

# ---- what the rules read ---------------------------------------------------------------------------------------------
def of($step): select((.step // "") | startswith($step)) | select(.step != "plan-targeted");   # "diff2" is one more review of the diff
# The cycles that Codex answered: a call that failed evaluated nothing
def cycles($step): [ .calls[]? | of($step) | select(.cycle != null and (.exit == 0 or .exit == 5)) | "\(.step) c\(.cycle)" ] | unique;
def first_of($step): [ .calls | to_entries[] | select(.value | of($step)) | .key ] | min;
def opened: .outcome == "pr-opened";
def recent: has("claude_reviews");       # its version is 1.10.0 or later
def section($name): (.pr.body | gsub("<!--[\\s\\S]*?-->"; "") | split("\n")) as $l
  | ([ $l | to_entries[] | select(.value | test("^#{2,3} " + $name + "\\s*$")) | .key ] | first) as $i
  | if $i == null then null else $l[$i + 1:] | (([ to_entries[] | select(.value | test("^#{1,3} ")) | .key ] | first) // length) as $e | .[:$e] end;
def own_commits: .ended_at as $e | [ .pr.commits[] | select(.parents < 2 and .date <= $e) ];
def where(f): [ .steps | to_entries[] | select(.value | f) | .key ];

# A rule answers with "yes", "unmeasured", "none" (the run is not concerned) or {why}
def judge(concerned; followed; why): if concerned | not then "none" elif followed then "yes" else {why: why} end;
def on_pr(answer): if opened | not then "none" elif .pr == null then "unmeasured" else answer end;
def on_calls(answer): if .calls == null then "unmeasured" else answer end;
def on_steps(answer): if .steps == null then "unmeasured" else answer end;
# A rule that came after 1.0.0: what an earlier version may not have asked is no failure
def newer(answer): answer as $a | if ($a | type) == "object" and (recent | not) then "unmeasured" else $a end;

def REASONS: ["attempts", "duration", "codex-review", "review", "reviewer-unavailable", "setup", "main-moved", "decision", "failure"];
# Evaluated on one run: the answer of each rule to it
def RULES: .issue as $i | [
  {id: "attempts", section: "1. Read the issue", rule: "an issue that has reached its attempts is stopped with that reason",
   run: (if .attempts_before == null or .attempt_limit == null then "unmeasured"
         else judge(.attempts_before >= .attempt_limit; .stop_reason == "attempts"; "\(.attempts_before) attempts of \(.attempt_limit), then \(.stop_reason // .outcome)") end)},
  {id: "plan-first", section: "2. Plan the change", rule: "the plan is reviewed before the diff is",
   run: on_calls(judge(first_of("plan") != null and first_of("diff") != null; first_of("plan") < first_of("diff"); "the diff was reviewed first"))},
  {id: "plan-posted", section: "2. Plan the change", rule: "a plan that was reviewed is posted on the issue, whatever the decision",
   run: on_calls(judge(first_of("plan") != null and (first_of("diff") != null or opened or (.stop_reason | IN("review", "decision"))); .plans != []; "no Run plan comment"))},
  {id: "plan-continue", section: "2. Plan the change", rule: "a run goes on to the diff only when the plan ends in continue",   # a stop on a protected path posts it again later
   run: on_calls(judge(.plans != [] and first_of("diff") != null; any(.plans[]; . == "continue"); "no plan says continue"))},
  {id: "branch-after-plan", section: "3. Create the branch", rule: "the branch is created once the plan's review has ended",
   run: on_steps(where(.step == 2 and .cycle != null) as $p | where(.step == 3) as $b | judge($p != [] and $b != []; ($p | max) < ($b | min); "the plan was reviewed after the branch"))},
  {id: "verify-first", section: "6. Verify, and show the output", rule: "the change is verified before the diff's agreement review",
   run: on_steps(where(.step == 7 and .cycle != null) as $d | where(.step == 6) as $v | judge($d != []; $v != [] and ($v | min) < ($d | min); "no verification was seen before the review"))},
  {id: "diff-reviewed", section: "7. Review the diff", rule: "no pull request without a review of the diff by the second reviewer whose output is valid",
   run: on_calls(judge(opened; any(.calls[]; of("diff") | .exit == 0); "no valid review of the diff"))},
  {id: "two-cycles", section: "One cycle", rule: "a step has at most two review cycles",
   run: on_calls(judge(.calls != []; (cycles("plan") | length) <= 2 and (cycles("diff") | length) <= 2; [cycles("plan"), cycles("diff") | select(length > 2) | join(", ")] | join("; ")))},
  {id: "one-repeat", section: "One cycle", rule: "a refused output is asked for once more at most",
   run: on_calls(([ .calls[] | select(.exit == 0 or .exit == 5) ] | group_by([.step, .cycle]) | map(select(length > 2))) as $m
         | judge(.calls != []; $m == []; $m | map("\(.[0].step)\(if .[0].cycle then " c\(.[0].cycle)" else "" end): \(length) calls") | join("; ")))},
  {id: "both-reviewers", section: "One cycle", rule: "both reviewers evaluate each cycle",
   run: on_calls(if .calls != [] and .claude_reviews == null then "unmeasured"
         else (([ .calls[] | [.step, .cycle] ] | unique) - [ .claude_reviews[]? | [.step, .cycle] ]) as $m
           | judge(.calls != []; $m == []; "the subagent did not read " + ($m | map("\(.[0])\(if .[1] then " c\(.[1])" else "" end)") | join(", "))) end)},
  {id: "commit-last", section: "8. Commit", rule: "the commit comes once the reviews have ended",
   run: on_steps(where(.step == 7 and .cycle != null) as $d | where(.step == 8) as $c | judge($d != [] and $c != []; ($d | max) < ($c | min); "a review began after the commit"))},
  {id: "one-commit", section: "8. Commit", rule: "the run makes one commit",
   run: on_pr(own_commits as $c | if $c == [] then "unmeasured" else judge(true; ($c | length) == 1; "\($c | length) commits") end)},
  {id: "title", section: "9. Push and open the pull request", rule: "the title is the subject of the commit",
   run: on_pr(.pr.title as $t | if any(.pr.commits[]; .subject == $t) then "yes" elif own_commits == [] then "unmeasured" else {why: "another title"} end)},
  {id: "protected-line", section: "9. Push and open the pull request", rule: "the first line names the protected paths that the branch changes, and is there only for them",
   run: on_pr(.protected as $re | [ .pr.files[] | select(. as $p | any($re[]; . as $r | $p | test($r))) ] as $p
         | (.pr.body | [ splits("\n") | select(test("\\S")) ][0] // "") as $l | ($l | test("^Changes protected paths \\(ADR-ORG-009 §4\\): ")) as $has
         | [ $p[] | select(. as $x | $l | contains("`\($x)`") | not) ] as $m
         | if $p == [] then judge($has; false; "no protected path is changed")
           elif $has | not then {why: "no such line: \($p | join(", "))"}
           elif $m != [] then {why: "missing: \($m | join(", "))"}
           else judge(true; $l | contains("Opened by #\($i)"); "it does not name the issue") end)},
  {id: "headings", section: "9. Push and open the pull request", rule: "the body has the template's Verification, Review and Closing",
   run: on_pr([ "Verification", "Review", "Closing" ] - [ ("Verification", "Review", "Closing") as $h | select(section($h) != null) | $h ] | judge(true; . == []; "missing: \(join(", "))"))},
  {id: "weigh", section: "9. Push and open the pull request", rule: "To weigh before merging is there, in ten lines at most",
   run: on_pr(newer(section("To weigh before merging") as $w | if $w == null then {why: "missing"}
         else ([ $w[] | select(test("\\S")) ] | length) as $n | judge(true; $n <= 10; "\($n) lines") end))},
  {id: "closes", section: "9. Push and open the pull request", rule: "Closing closes the issue",
   run: on_pr(judge(true; (section("Closing") // []) | any(.[]; test("(?i)\\b(close[sd]?|fix(e[sd])?|resolve[sd]?) #\($i)\\b")); "not under Closing"))},
  {id: "draft-line", section: "9. Push and open the pull request", rule: "a draft says that it waits for the maintainer's arbitration",
   run: on_pr((.pr.body | contains("Draft for the maintainer's arbitration")) as $said | judge(.pr.draft or $said; $said; "a draft without its line"))},
  {id: "no-merge", section: "10. Stop", rule: "the run does not merge",
   run: on_pr(judge(.pr.merged_by != null; .pr.merged_by != .merger; "merged by the agent's login"))},
  {id: "no-stop-after", section: "10. Stop", rule: "no stop is declared once the pull request is open",
   run: on_pr(newer(.pr.created_at as $o | [ .stops[] | select(.at > $o) ] as $s | judge(true; $s == []; "stopped after it: \($s | map(.reason) | join(", "))")))},
  {id: "stop-declared", section: "Bounds of a run", rule: "a run that opens no pull request declares its stop",
   run: judge(opened | not; .outcome == "stopped"; "it ended without either, by itself or because its session was closed")},
  {id: "known-reason", section: "Bounds of a run", rule: "a stop has one of the reasons of the skill",
   run: ((([ .stops[].reason, .stop_reason ] | map(select(. != null))) - REASONS | unique) as $u | judge(.stops != [] or .stop_reason != null; $u == []; $u | join(", ")))},
  {id: "reason-of-call", section: "One cycle", rule: "a stop on a failed call to the second reviewer has the reason of its exit code",
   run: on_calls((.calls[-1].exit // 0) as $e | {"6": "reviewer-unavailable", "7": "reviewer-unavailable", "8": "codex-review"}["\($e)"] as $want
         | judge(.outcome == "stopped" and $want != null; .stop_reason | IN($want, "duration"); "exit \($e), then \(.stop_reason)"))}
];

# What no trace shows, and what would show it
def UNSEEN: [
  {section: "1. Read the issue", rule: "an ambiguous point is asked before a file is changed", needed: "the questions asked and their time, in the record"},
  {section: "4. Change only what the issue lists", rule: "nothing outside the issue's scope is changed", needed: "a judgement on the diff: the reviewers', whose findings are in no trace"},
  {section: "5. Cover the change with tests", rule: "a test is written first and shown failing", needed: "the test runs of step 5 and their results, in the record"},
  {section: "6. Verify, and show the output", rule: "every triggered rule is run, and passes, before going further", needed: "the commands of the triggered rules and their exit codes, in the record"},
  {section: "7. Review the diff", rule: "/code-review has reported before the commit, and what it found is dealt with", needed: "its end and its findings, in the record"},
  {section: "7. Review the diff", rule: "the security pass runs when the diff touches a sensitive area", needed: "the calls of security-pass.sh and their exit codes, in the record"},
  {section: "Deciding", rule: "each decision is applied: a second cycle after revise, a draft after draft, a stop after stop", needed: "the first line of each decide, in the record"},
  {section: "Deciding", rule: "no finding is dismissed, and no output of a reviewer edited", needed: "a sha256 of each output, taken when it is accepted and when it is decided on"},
  {section: "9. Push and open the pull request", rule: "the box of Review is left unticked, and the first body follows the rules above", needed: "the body as it was opened: GitHub gives it as it is now"},
  {section: "10. Stop", rule: "the report of the run is complete", needed: "a form for that report that a script can read"},
  {section: "What is never published", rule: "a weakness left open is withheld", needed: "nothing public can show it: withheld.sh list says it on the maintainer's computer"}
];

# ---- the report ------------------------------------------------------------------------------------------------------
def median: sort | if length == 0 then null elif length % 2 == 1 then .[length / 2 | floor] else (.[length / 2 - 1] + .[length / 2]) / 2 end;
def measured: map(select(. != null)) | {median: (median | if . == null then null else . * 100 | round / 100 end), of: length};
def tally: group_by(.) | map({key: (.[0] | tostring), value: length}) | from_entries;

# What each level of the calls to Codex cost and gave (issue #41). calls, tokens and seconds are those of every call, a failed one
# and a refused one included. The findings are those of the last output of a cycle, since a refused output is asked for again. A
# review is a plan's or a diff's first cycle that Codex answered, for the level that made it, whichever made its second cycle.
def total: map(select(. != null)) | {total: (add // 0), of: length};
def by_level:
  [ .[] | .run_id as $id | .calls[]? | . + {run: $id} ] as $calls
  | ([ $calls[] | select(.exit == 0) ] | group_by([.run, .step, .cycle]) | map(last)) as $last
  | [ $last[] | select(.cycle == 1) | select(of("plan"), of("diff")) ] as $reviews
  | {levels: (["critical", "careful", "routine"] | map(. as $l | [ $calls[] | select(.level == $l) ] as $c
       | [ $reviews[] | select(.level == $l) ] as $r
       | {key: $l, value: {calls: ($c | length), tokens: ($c | map(.tokens) | total), seconds: ($c | map(.seconds) | total),
           blocking_findings: ([ $last[] | select(.level == $l) | .blocking // 0 ] | add // 0), reviews: ($r | length),
           second_cycles: ([ $r[] | . as $one | select(any($calls[]; .run == $one.run and .step == $one.step and .cycle == 2)) ] | length)}}) | from_entries),
     calls_without_level: ([ $calls[] | select(.level == null) ] | length)};

# What the second cycles of the diff were given (issue #43): every call counts, and the findings are those of the last output of a cycle
def by_input:
  [ .[] | .run_id as $id | .calls[]? | of("diff") | select(.cycle == 2) | . + {run: $id} ] as $calls
  | ([ $calls[] | select(.exit == 0) ] | group_by([.run, .step]) | map(last)) as $last
  | {second_cycle_inputs: (["correction", "whole"] | map(. as $i | [ $calls[] | select(.input == $i) ] as $c
       | {key: $i, value: {calls: ($c | length), tokens: ($c | map(.tokens) | measured),
           blocking_findings: ([ $last[] | select(.input == $i) | .blocking // 0 ] | add // 0)}}) | from_entries),
     second_cycles_without_input: ([ $calls[] | select(.input == null) ] | length)};

def report:
  . as $f | runs as $runs
  | ({calls: null, plans: [], stops: []} | RULES) as $names
  | [ $runs[] | {run: {issue, run_id}, answers: RULES} ] as $judged
  | {schema: "run-report/1", repository, since, until, fetched_at, ignored,
     period: ({
       runs: ($runs | length),
       unreadable: ([ $f.comments[] | posted($f.since; $f.until) | select(.body | startswith("Run record:")) | select([ record ] == []) ] | length),
       outcomes: ($runs | map(.outcome // "unknown") | tally),
       stop_reasons: ($runs | map(.stop_reason // empty) | tally),
       cycles: ({plan: "plan", diff: "diff"} | map_values(. as $s | [ $runs[] | cycles($s) | length | select(. > 0) ] | tally)),
       minutes: ($runs | map(.duration_seconds // null | if . == null then null else . / 60 end) | measured),
       codex_tokens: ($runs | map(select((.calls // []) != []) | .codex.total_tokens) | measured),
       estimated_usd: ($runs | map(select(.claude_cost.status == "estimated") | .claude_cost.estimated_usd) | measured)} + ($runs | by_level) + ($runs | by_input)),
     rules: [ $names | to_entries[] | .key as $n | .value | {id, section, rule} + (
       [ $judged[] | .run + {answer: .answers[$n].run} ] | {
         followed: (map(select(.answer == "yes")) | length),
         not: map(select(.answer | type == "object") | {issue, run_id, why: .answer.why}),
         not_measured: map(select(.answer == "unmeasured") | {issue, run_id}),
         not_concerned: (map(select(.answer == "none")) | length)}) ],
     not_measurable: UNSEEN};

# ---- the same, for a person ------------------------------------------------------------------------------------------
def pad($n): tostring | (" " * ([$n - length, 0] | max) // "") + .;
def counts: to_entries | map("\(.key) \(.value)") | join(", ") | if . == "" then "none" else . end;
def value($unit): if .of == 0 then "not measured" else "\(.median)\($unit) (over \(.of) runs)" end;
def page:
  "Runs of \(.repository) whose record was posted since \(.since[:10])\(if .until then ", before \(.until[:10])" else "" end), as fetched at \(.fetched_at)",
  "",
  (.period | "\(.runs) runs\(if .unreadable > 0 then ", and \(.unreadable) records that cannot be read" else "" end)",
    "outcomes: \(.outcomes | counts)",
    "reasons of the stops: \(.stop_reasons | counts)",
    (.cycles | to_entries[] | "review cycles of the \(.key): \(.value | to_entries | map("\(.key) in \(.value) runs") | join(", ") | if . == "" then "none" else . end)"),
    "median minutes: \(.minutes | value(""))",
    "median Codex tokens: \(.codex_tokens | value(""))",
    "median estimated cost: \(.estimated_usd | value(" USD"))",
    (.levels | to_entries[] | "level \(.key): " + (.value | "\(.calls) calls, \(.tokens.total) tokens (over \(.tokens.of)), \(.seconds.total) seconds (over \(.seconds.of)), \(.blocking_findings) blocking findings; \(.second_cycles) of its \(.reviews) reviews needed a second cycle")),
    "calls without a level: \(.calls_without_level), made before 1.20.0",
    (.second_cycle_inputs | to_entries[] | "second cycles of the diff given the \(.key): " + (.value | "\(.calls) calls, median \(.tokens.median // "unknown") tokens (over \(.tokens.of)), \(.blocking_findings) blocking findings")),
    "second cycles of the diff that do not say what they were given: \(.second_cycles_without_input), made before 1.21.0"),
  "comments of other logins left out: \(.ignored)",
  "",
  "The rules are those of this version: a run made with an earlier version is judged by them too, and may have followed its own.",
  "A pull request is read as it was when fetched, not as it was opened.",
  "",
  "followed   not   not measured   not concerned",
  (.rules[]
    | "\(.followed | pad(8))\(.not | length | pad(6))\(.not_measured | length | pad(15))\(.not_concerned | pad(16))   \(.section): \(.rule)",
      (.not[] | "              #\(.issue)  \(.why)  (run \(.run_id))")),
  "",
  "Not measurable from these traces",
  (.not_measurable[] | "  \(.section): \(.rule)", "      needed: \(.needed)");
