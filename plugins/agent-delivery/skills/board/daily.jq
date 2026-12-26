# The sheet of a pull request, from what daily.sh read, and whether it is enough to merge. The conditions are those of ADR-ORG-020
# (michaelatsey/saas-btp#548): what cannot be read counts against the sheet.
include "run-report";

# What the run that opened the pull request says of its reviews: {text, against: [why]}. The record holds what the second reviewer left
# open. It does not hold it for the first one: a run opens a pull request that is no draft, without a stop, only once both approve.
def reviews($n; $replaced):
  if . == null then {text: "the run records could not be read", against: ["the run records could not be read"]}
  else ([ runs[] | select(.pull_request == $n) ] | last) as $r
    | if $r == null then {text: "no run record names it (its session may still be open)", against: ["no run record names it: what the reviewers left open is not known"]}
      else [ $r.calls[]? | of("diff") ] as $calls | ([ $calls[] | select(.exit == 0) ] | last) as $c
        | ([ $r.claude_reviews[]? | select($c != null and .step == $c.step and .cycle != null and .cycle >= $c.cycle and .seconds != null) ] | length > 0) as $read
        | {text: (if $c == null then "no review of the diff by the second reviewer" else "\($c.step) cycle \($c.cycle), the second reviewer left \($c.blocking // "an unknown number of") finding(s) open; what the first left open is not in the record, and is deduced from a run that opened no draft and declared no stop" end),
           against: [
             (if $c == null then "the second reviewer did not read the diff" elif $calls[-1].exit != 0 then "the last call to the second reviewer did not end" else empty end),
             (if $c == null then empty elif $c.blocking == null then "what the second reviewer left open is not in the record" elif $c.blocking > 0 then "the second reviewer left \($c.blocking) finding(s) open" else empty end),
             (if $c == null or $read then empty else "the first reviewer's review of \($c.step) cycle \($c.cycle) is not in the record" end),
             (if $r.stops == [] then empty else "its run declared a stop (\($r.stops | map(.reason) | join(", ")))" end),
             (if $r.pr != null and ($r.pr.commits | length) == 1 and ($r | own_commits | length) == 1 then empty else "it holds a commit that no reviewer is known to have read" end),
             (if $replaced == null then "whether its commit was replaced could not be read" elif $replaced then "its commit was replaced since it was opened, or its base branch" else empty end)]} end end;

def body: (.body // "") | gsub("\r"; "");
def to_weigh: {pr: {body: body}} | section("To weigh before merging") // [] | map(select(test("\\S")));
def nothing: length == 1 and (.[0] | test("^\\s*([-*]\\s+)?[*_]*nothing\\.?[*_]*\\s*$"; "i"));

# In: {pull, replaced: whether its commit or its base changed since it was opened | null, policy: why the profile of its base was not read | null, issues: [number that it closes], moved, files: [path] | null, classes: [{class, path}] | null, area: path | null, checks: [line], required: whether the names of
# the required checks were read, traces: the file of run-report.sh fetch | null}
def sheet:
  . as $in | .pull as $p | $p.head.sha[:7] as $sha | ($p | to_weigh) as $w | (.traces | reviews($p.number; $in.replaced)) as $rv
  | ([ .classes[]? | select(.class == "?") ][0]) as $unknown | ([ .classes[]? | select(.class != "?") ] | max_by(.class | tonumber)) as $top
  | [ (if $p.draft == false then empty else "it is a draft" end),
      (if .moved then "it changed while it was read: run this again" else empty end),
      (.policy // empty),
      (if .files == null or .classes == null then "its files could not all be read" else empty end),
      (if $top != null and ($top.class | tonumber) > 3 then "class \($top.class) (\($top.path))" else empty end),
      (if $unknown then "the class of \($unknown.path) is not known: the profile has no risk_classes" else empty end),
      (if .area then "\(.area) is in a sensitive or critical area" else empty end),
      (if .checks[0] // "" | test("^checks: \\S+ at \($sha): [1-9][0-9]* check runs: [0-9]+ passed, 0 failed, 0 still running$") then empty
        else "not every check has passed, or they could not be read" end),
      (if .required then empty else "which checks are required could not be read" end),
      (.checks[] | capture("^required: (?<n>.*), (?<s>not passed|not seen)$") | "required check \(.n): \(.s)"),
      $rv.against[],
      (if $p | body | test("Draft for the maintainer's arbitration|Disagreement carried \\(|A point of this run waits for the maintainer") then "its body says that a point is left open" else empty end),
      (if $w == [] then "\"To weigh before merging\" is missing or empty" elif $w | nothing then empty else "something is written under \"To weigh before merging\"" end) ] as $against
  | "", "#\($p.number)  \($p.title)", "  \($p.html_url), at \($sha), by \($p.user.login)",
    "  issue: \(if .issues == [] then "none that it closes" else .issues | map("#\(.)") | join(", ") end)",
    "  risk: " + (if $unknown then "class not known: \($unknown.path)" elif $top then "class \($top.class): \($top.path)" else "not read" end)
      + (if .files then ", the highest of \(.files | length) path(s)" else "" end) + (if .area then "; sensitive or critical: \(.area)" else "" end),
    (.checks[] | "  \(.)"),
    "  reviews: \($rv.text)",
    (if $w | nothing then "  to weigh: nothing" elif $w == [] then "  to weigh: no such section, or an empty one" else "  to weigh:", ($w[] | "    \(.)") end),
    (if $against == [] then "  => You may merge on this sheet, at \($sha)." else "  => Read the diff: \($against | join("; "))." end);
