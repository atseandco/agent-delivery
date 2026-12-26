# The workflow runs of a commit, from the pages of "List workflow runs for a repository"
# (https://docs.github.com/en/rest/actions/workflow-runs). Used by board.sh for the default branch and by after-merge.sh for a merge.

def run_state: if .status != "completed" then "running" elif .conclusion | IN("success", "neutral", "skipped") then "passed" else "failed" end;
# The last run of each workflow: one that a later run repaired is not red. A run marked "doubt" (told_apart), which may be of another commit,
# repairs nothing: what has failed, or is not finished, since the last run without doubt is given with it.
def latest_runs: [[.[].workflow_runs[]] | group_by(.workflow_id)[] | sort_by(.run_number)
  | .[([to_entries[] | select(.value.doubt | not) | .key] | last // 0):] | (.[:-1][] | select(run_state != "passed")), .[-1]];

# The runs that GitHub lists under a commit, told apart: {own: [runs], aside: [runs, each with "for", the commit whose run started it]}.
#
# A run of the event `workflow_run` gets as its commit the "Last commit on default branch"
# (https://docs.github.com/en/actions/reference/workflows-and-actions/events-that-trigger-workflows#workflow_run), so that, of two merges a
# minute apart, the delivery of the first one is listed under the second; and nothing in its record names the run that started it. The
# times do: it is created within seconds of the end of that run. Time alone would drop a run of this commit that started late, so one is left
# aside only when all of these hold:
#   - a run of another commit ended just before it, and nothing of this commit began or ended then;
#   - this commit's own run of that same workflow has ended too, and another run of the same workflow as this one began then: the run that
#     this commit had to get from it is there already.
# In doubt it counts: when a run of this commit was run again, too, since only the times of the last attempt are kept.
# One that counts is marked "doubt" unless a run of this commit, and none of another, began or ended then.
# $others: the runs of the other commits, around that time.
def told_apart($others):
  def at: strings | fromdateiso8601;
  def around($t): . >= $t - 30 and . <= $t + 10;
  def ended: select(.status == "completed") | {at: (.updated_at | at), workflow_id, for: (.for // .head_sha)};
  . as $all
  | sort_by(.event == "workflow_run", .created_at // "")
  | reduce .[] as $r ({own: [], aside: []};
      if $r.event != "workflow_run" or $r.created_at == null then .own += [$r]
      else ($r.created_at | at) as $t | .own as $own
        | any($own[]; any((.created_at, .run_started_at, .updated_at) | at; around($t))) as $near
        | ($near or any($own[]; (.run_attempt // 1) > 1)) as $mine
        | any(($others[], .aside[]) | ended; .at | around($t)) as $elsewhere
        | [ ($others[], .aside[]) | ended | select(.at | around($t)) | . as $e
            | select(any($own[]; .workflow_id == $e.workflow_id and .status == "completed" and ((.updated_at | at) as $end
                | any($all[]; .workflow_id == $r.workflow_id and .id != $r.id and (.created_at | at | . as $began | $end | around($began)))))) ] as $by
        | if $mine or $by == [] then .own += [$r + {doubt: ($near and ($elsewhere | not) | not)}] else .aside += [$r + {for: ($by | min_by($t - .at | fabs) | .for)}] end end);
