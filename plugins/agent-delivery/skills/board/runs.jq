# The workflow runs of a commit, from the pages of "List workflow runs for a repository"
# (https://docs.github.com/en/rest/actions/workflow-runs). Used by board.sh for the default branch and by after-merge.sh for a merge.

# The last run of each workflow: one that a later run repaired is not red.
def latest_runs: [[.[].workflow_runs[]] | group_by(.workflow_id)[] | max_by(.run_number)];
def run_state: if .status != "completed" then "running" elif .conclusion | IN("success", "neutral", "skipped") then "passed" else "failed" end;

# The runs that GitHub lists under a commit, told apart: {own: [runs], aside: [runs, each with "for", the commit whose run started it]}.
#
# A run of the event `workflow_run` gets as its commit the "Last commit on default branch"
# (https://docs.github.com/en/actions/reference/workflows-and-actions/events-that-trigger-workflows#workflow_run), so that, of two merges a
# minute apart, the delivery of the first one is listed under the second; and nothing in its record names the run that started it. The
# times do: it is created within seconds of the end of that run. One is left aside only when a run of another commit ended then
# and nothing of this commit began or ended then. In doubt it counts: when a run of this commit was run again, too, since only the times of the
# last attempt are kept.
# $others: the runs of the other commits, around that time.
def told_apart($others):
  def at: strings | fromdateiso8601;
  def around($t): . >= $t - 30 and . <= $t + 10;
  sort_by(.event == "workflow_run", .created_at // "")
  | reduce .[] as $r ({own: [], aside: []};
      if $r.event != "workflow_run" or $r.created_at == null then .own += [$r]
      else ($r.created_at | at) as $t
        | any(.own[]; (.run_attempt // 1) > 1 or any((.created_at, .run_started_at, .updated_at) | at; around($t))) as $mine
        | ([ ($others[] | select(.status == "completed") | {at: (.updated_at | at), for: .head_sha}), (.aside[] | select(.status == "completed") | {at: (.updated_at | at), for}) ]
            | map(select(.at | around($t))) | min_by($t - .at | fabs)) as $by
        | if $mine or $by == null then .own += [$r] else .aside += [$r + {for: $by.for}] end end);
