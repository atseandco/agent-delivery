# The proof of a merge, from what after-merge.sh read. Each line of the issue's "Done when" gets the evidence that the pull request
# gives for it, and nothing is deduced: a line without evidence is "not shown by this command".
#
# The pull request gives it in the table "| Done when | Evidence |" of the part "### Done when" of "## Verification" (fix-issue's
# steps/8-deliver.md, step 9). A row names its line by its text, after its number or not: the number alone says nothing, since the issue may
# have changed since. A table elsewhere, in a comment or in a code block counts for nothing.
include "run-report";
include "runs";

def trim: gsub("^\\s+|\\s+$"; "");
def flat: gsub("\\s+"; " ") | trim;
def plain: gsub("\r"; "") | gsub("<!--[\\s\\S]*?(?:-->|$)"; "");
def bar: gsub("\\\\\\|"; "|") | gsub("\\|"; "\\|");   # inside a cell

# The lines of "Done when": one per item of the list, its continuation with it; the section ends at a rule too
def done_when:
  ({pr: {body: ((. // "") | plain)}} | section("Done when") // []) as $l
  | ([ $l | to_entries[] | select(.value | test("^\\s*([-*_])(\\s*\\1){2,}\\s*$")) | .key ] | first // ($l | length)) as $end
  | reduce $l[:$end][] as $x ({items: [], blank: true};
      if $x | test("\\S") | not then .blank = true
      elif $x | test("^ ?([-*+]|[0-9]+[.)])\\s") then .blank = false | .items += [$x | sub("^ ?([-*+]|[0-9]+[.)])\\s+(\\[[ xX]\\]\\s+)?"; "") | flat]
      elif (.items | length) > 0 and ((.blank | not) or ($x | test("^\\s"))) then .items[-1] += " " + ($x | flat)
      else .blank = false | .items += [$x | flat] end)
  | .items;

def cells: gsub("\\\\\\|"; "\u0001") | trim | ltrimstr("|") | rtrimstr("|") | split("|") | map(gsub("\u0001"; "|") | flat);
def evidence_rows:
  ((. // "") | plain | split("\n")) as $l
  | reduce $l[] as $x ({code: false, part: "", in: false, rows: []};
      if $x | test("^ {0,3}(```|~~~)") then .code = (.code | not) | .in = false
      elif .code then .
      elif $x | test("^#{1,2} ") then .in = false | .part = (if $x | test("^## Verification\\s*$") then "verification" else "" end)
      elif $x | test("^### ") then .in = false | .part = (if .part == "" then "" elif $x | test("^### Done when\\s*$") then "evidence" else "verification" end)
      elif .part != "evidence" then .
      elif $x | test("^\\s*\\|") | not then .in = false
      else ($x | cells) as $c
        | if ($c[0] // "" | gsub("[*_]"; "") | ascii_downcase) == "done when" then .in = ($c[1:] | map(gsub("[*_]"; "") | ascii_downcase) == ["evidence"])
          elif .in and all($c[]; test("^:?-+:?$")) then .
          elif .in then .rows += [{name: $c[0], text: ($c[1:] | map(select(. != "")) | join(", "))}] else . end end)
  | [ .rows[] | select(.text | ascii_downcase | sub("\\.$"; "") | IN("", "-", "–", "—", "none", "n/a", "todo", "tbd") | not) ];
def evidence($rows): # of a line of Done when
  . as $line | [ $rows[] | select(.name == $line or (.name | sub("^#?[0-9]+[.):]\\s+"; "")) == $line) | .text ]
  | if length == 0 then "not shown by this command" else join("; ") end;

# ---- the runs and the deployments --------------------------------------------------------------------------------------
# In: {merged_at, now, quiet, runs: [pages] | null, aside: [the runs left aside, runs.jq], deployments: [{environment, list: [{state}] | null}]}
# Out: {runs: [words], aside: [words], deployments: [words], stops: [why the proof is not to be posted]}
def verdict:
  . as $in | (if .runs then .runs | latest_runs | sort_by(.name) else null end) as $runs
  | ([ .merged_at, ($runs // [])[].updated_at ] | map(strings | fromdateiso8601) | max) as $last
  | {runs: (if $runs == null then null else [ $runs[] | "[\(.name)](\(.html_url)): \(.conclusion // .status)" ] end),
     aside: [ .aside[] | "[\(.name)](\(.html_url)): \(.conclusion // .status), started by a run of `\(.for[:7])`" ],
     deployments: [ .deployments[] | .environment as $e | .list | if . == null then "\($e): not read" elif . == [] then "\($e): none of this commit"
       else "\($e): \(.[-1].state)" + (if length > 1 then " (the last of \(length))" else "" end) end ],
     stops: ([ (if $runs == null then "the workflow runs could not be read" else empty end),
       (($runs // [])[] | select(run_state == "failed") | "failed: \(.name) (\(.conclusion))"),
       (($runs // [])[] | select(run_state == "running") | "not finished: \(.name) (\(.status))"),
       (.deployments[] | .environment as $e | .list | if . == null then "the deployments to \($e) could not be read" elif . == [] then empty
         else .[-1].state as $s | ($s | IN("failure", "error")) as $bad | if $s == "success" then empty else "\(if $bad then "failed" else "not finished" end): the deployment to \($e) (\($s))" end end) ]
       | if . == [] and $in.now - $last < $in.quiet then ["not finished: something ended \($in.now - $last) seconds ago, and another run may follow"] else . end)};

# In: {pull, issue, verdict, read_at}
def proof:
  .pull as $p | .verdict as $v | (.issue.body | done_when) as $lines | ($p.body | evidence_rows) as $rows
  | "Proof, read on `\($p.base.ref)` \($p.merge_commit_sha[:7]) (#\($p.number)) on \(.read_at), by a command, without a model.\n\n"
    + "**Merge**: by \($p.merged_by.login // "an unknown login") on \($p.merged_at | sub("T"; " ") | sub(":[0-9]+Z$"; " UTC")); `\($p.base.ref)` holds it.\n"
    + "**Runs** of this commit: \($v.runs | if . == null then "not read" elif . == [] then "none" else join("; ") end).\n"
    + (if $v.aside == [] then "" else "Listed by GitHub under this commit, but not a run of it: \($v.aside | join("; ")).\n" end)
    + (if $v.deployments == [] then "" else "**Deployments** of this commit: \($v.deployments | join("; ")).\n" end)
    + (if $lines == [] then "\nThe issue has no line under \"Done when\": nothing to compare."
       else "\n| Done when | Evidence that #\($p.number) gives |\n|---|---|\n"
         + ([ $lines | to_entries[] | "| \(.key + 1). \(.value | bar) | \(.value | evidence($rows) | bar) |" ] | join("\n"))
         + "\n\nThe evidence is what the pull request says, written before the merge; this command did not check it again. A line \"not shown by this command\" is still to be looked at." end)
    + "\n\n<!-- after-merge: proof \($p.merge_commit_sha) -->";

# The comment that already gives the proof: this command's, or one written by hand, from a login of the profile
def posted_proof($sha; $logins): [ .[] | select(.user.login | IN($logins.agent, $logins.maintainer)) | (.body // "") as $b
  | select(($b | contains("<!-- after-merge: proof \($sha) -->")) or (($b | split("\n")[0] | test("^Proof\\b")) and ($b | contains($sha[:7])))) | .html_url ] | first // empty;
def posted_mark($mark; $logins): [ .[] | select(.user.login | IN($logins.agent, $logins.maintainer)) | select((.body // "") | contains($mark)) | .html_url ] | first // empty;

# The kinds of the product's convention: the table that follows the form of the comment, up to the next heading
def kinds: gsub("\r"; "") | split("\n") as $l | ($l | index("Maintainer time: <minutes> min, <kind>")) as $i
  | if $i == null then empty else $l[$i + 1:] | (([ to_entries[] | select(.value | test("^#")) | .key ] | first) // length) as $e
    | .[:$e][] | select(test("^\\s*\\|")) | cells | .[] | capture("^`(?<k>[a-z-]+)`$").k end;
