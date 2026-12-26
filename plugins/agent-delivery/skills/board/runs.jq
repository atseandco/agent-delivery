# The workflow runs of a commit, from the pages of "List workflow runs for a repository"
# (https://docs.github.com/en/rest/actions/workflow-runs). Used by board.sh for the default branch and by after-merge.sh for a merge.

# The last run of each workflow: one that a later run repaired is not red.
def latest_runs: [[.[].workflow_runs[]] | group_by(.workflow_id)[] | max_by(.run_number)];
def run_state: if .status != "completed" then "running" elif .conclusion | IN("success", "neutral", "skipped") then "passed" else "failed" end;
