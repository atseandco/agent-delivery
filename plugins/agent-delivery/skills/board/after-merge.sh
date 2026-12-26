#!/usr/bin/env bash
# What follows a merge, from one command and without a model (issue #47): checks the merge, posts the proof on each issue that it
# closes, notes the maintainer's minutes, and cleans the workspace. It merges, approves, closes and creates nothing.
#
#   after-merge.sh [--post] [--time <value>]... [--issue <n>] <pull request> [<checkout>]
#
# Without --post, nothing is written, neither on GitHub nor in the checkout: what would be is shown. A second run posts nothing twice.
# The checkout, the current work tree by default, is a clone of the product; its profile names the repository.
#
# The merge: the pull request is merged into the default branch, which holds its commit; otherwise it stops there (4).
# The runs: those that GitHub lists under that commit, but for one that another workflow started (`workflow_run`) for another commit: GitHub gives
#   such a run the last commit of the default branch, whatever started it, and its record does not name it. runs.jq tells it by the times
#   and by the run of the same workflow that this commit got; the proof names it, with its result.
# The proof: the runs of that commit, the last one of each workflow; the last deployment of that commit to each environment of the
#   profile's `deployments`; and each line of the issue's "Done when" with the evidence that the pull request gives for it, or "not shown
#   by this command" (after-merge.jq). It is not posted while a run or a deployment has failed, is not finished or cannot be read, as with
#   an App's token on a private repository (../../identity/README.md), nor within AFTER_MERGE_QUIET seconds, 180 by default, of the merge
#   or of the last end of a run, since a workflow may start another. A proof that a login of the profile wrote by hand counts as posted.
# The time, one comment per --time, in the form "Maintainer time: <minutes> min, <kind>" of the product's convention (issues.convention),
#   which names the kinds. <value> is "<minutes> <kind>[: <what>]"; "~<minutes> ..." when the minutes were deduced; "<HH:MM>-<HH:MM>
#   ..." to have them deduced. Both of these are marked "Estimated.". --issue says on which issue, when the merge closes several.
# The clean-up: back to an up-to-date default branch, the merged branch deleted, in this checkout alone. Refused, with nothing changed,
#   when the work tree is not clean, when HEAD, the merged branch or the default branch holds a commit that is neither in the pull
#   request nor in the default branch, or when a Claude Code session is open there, this command's own included: run it from a terminal.
#
# Exit: 0 done, or shown and nothing refused; 1 the proof, a comment or the clean-up was refused, as said; 2 usage, or GitHub that cannot be
# read; 3 no profile or an invalid one; 4 not merged into the default branch.
set -euo pipefail

here="$(dirname "$(realpath "$0")")"; fix="$here/../fix-issue"
QUIET="${AFTER_MERGE_QUIET:-180}"
die() { local c="$1"; shift; echo "after-merge: $*" >&2; exit "$c"; }
usage() { die 2 "usage: after-merge.sh [--post] [--time \"<minutes | ~minutes | HH:MM-HH:MM> <kind>[: <what>]\"]... [--issue <n>] <pull request> [<checkout>]"; }
command -v jq > /dev/null || die 2 "jq is required"

typed=(); post=0; chosen=""; times=(); args=()
while [ $# -gt 0 ]; do case "$1" in
  --post) typed+=("$1"); post=1; shift ;;
  --time) [ $# -ge 2 ] || usage; typed+=("$1" "$2"); times+=("$2"); shift 2 ;;
  --issue) [[ "${2:-}" =~ ^[1-9][0-9]*$ ]] || usage; typed+=("$1" "$2"); chosen="$2"; shift 2 ;;
  -*) usage ;;
  *) [ "${#args[@]}" -gt 0 ] || typed+=("$1"); args+=("$1"); shift ;;   # typed: all but the checkout
esac; done
[ "${#args[@]}" -ge 1 ] && [ "${#args[@]}" -le 2 ] && [[ "${args[0]}" =~ ^[1-9][0-9]*$ ]] || usage
pr="${args[0]}"
top="$(git -C "${args[1]:-.}" rev-parse --show-toplevel 2> /dev/null)" || die 2 "not a git work tree: ${args[1]:-.}"
profile="$top/.claude/agent-profile.json"; export AGENT_PROFILE="$profile" CLAUDE_PROJECT_DIR="$top"
(cd "$top" && "$fix/profile.sh" check > /dev/null) || exit 3
repo="$(jq -r .repository "$profile")"; logins="$(jq -c .logins "$profile")"

tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
rc=0; refuse() { echo "$*"; rc=1; }
api() { (cd "$top" && gh api --method GET "$@"); }   # from the checkout, whose identity may be that repository's alone
pages() { api --paginate --slurp "$1" > "$tmp/pages" && jq 'add // []' "$tmp/pages"; }
q() { jq -L "$here" -L "$fix" "$@"; }

# ---- the merge ---------------------------------------------------------------------------------------------------------
. "$here/../../identity/no-identity.sh"
api "repos/$repo/pulls/$pr" > "$tmp/pull.json" 2> "$tmp/err" || {
  # gh exits 4 when it has no login (`gh help exit-codes`)
  [ $? -ne 4 ] || die 2 "no GitHub identity here. Type: $(identity_command after-merge "$top" "${typed[@]}")"
  cat "$tmp/err" >&2; die 2 "cannot read the pull request #$pr of $repo"; }
default="$(api "repos/$repo" --jq .default_branch)" || die 2 "cannot read $repo"
[ "$(jq -r .merged "$tmp/pull.json")" = true ] || die 4 "#$pr is not merged"
base="$(jq -r .base.ref "$tmp/pull.json")"; [ "$base" = "$default" ] || die 4 "#$pr was merged into $base, not into $default"
sha="$(jq -r .merge_commit_sha "$tmp/pull.json")"; [[ "$sha" =~ ^[0-9a-f]{40}$ ]] || die 2 "#$pr has no merge commit"
in_default() { local s; s="$(api "repos/$repo/compare/$1...$default" --jq .status 2> /dev/null)" && { [ "$s" = ahead ] || [ "$s" = identical ]; }; }
in_default "$sha" || die 4 "$default does not hold the merge commit ${sha:0:7} of #$pr, or it cannot be told"
echo "merge: #$pr, \`$default\` ${sha:0:7}"

QUERY='query($owner: String!, $name: String!, $n: Int!) { repository(owner: $owner, name: $name) { pullRequest(number: $n) {
  closingIssuesReferences(first: 100) { pageInfo { hasNextPage } nodes { number repository { nameWithOwner } } } } } }'
(cd "$top" && gh api graphql -f query="$QUERY" -F owner="${repo%%/*}" -F name="${repo#*/}" -F n="$pr") > "$tmp/closing.json" \
  && jq -e '.data.repository.pullRequest.closingIssuesReferences | .pageInfo.hasNextPage == false and (.nodes | type == "array")' "$tmp/closing.json" > /dev/null \
  || die 2 "cannot read the issues that #$pr closes"
mapfile -t issues < <(jq -r --arg r "$repo" '[.data.repository.pullRequest.closingIssuesReferences.nodes[] | select((.repository.nameWithOwner | ascii_downcase) == ($r | ascii_downcase)) | .number] | unique[]' "$tmp/closing.json")
jq -r --arg r "$repo" '.data.repository.pullRequest.closingIssuesReferences.nodes[] | select((.repository.nameWithOwner | ascii_downcase) != ($r | ascii_downcase)) | "issue: \(.repository.nameWithOwner)#\(.number) is in another repository: nothing is posted there"' "$tmp/closing.json"

# ---- the maintainer's minutes: read first, so that a wrong value stops all -----------------------------------------------
if [ "${#times[@]}" -gt 0 ]; then
  [ -n "$chosen" ] || [ "${#issues[@]}" -ne 1 ] || chosen="${issues[0]}"
  [ -n "$chosen" ] || die 2 "#$pr closes ${#issues[@]} issues: say with --issue <n> which one takes the minutes"
  [[ " ${issues[*]-} " == *" $chosen "* ]] || die 2 "#$pr does not close #$chosen"
  convention="$(jq -r .issues.convention "$profile")"
  api "repos/$repo/contents/$convention?ref=$sha" --jq .content | base64 -d > "$tmp/convention" 2> /dev/null || die 2 "cannot read $convention at ${sha:0:7}"
  mapfile -t kinds < <(q -Rsr 'include "after-merge"; kinds' "$tmp/convention")
  [ "${#kinds[@]}" -gt 0 ] || die 2 "$convention has no form \"Maintainer time: <minutes> min, <kind>\" with its kinds: no time is noted"
  i=0
  for v in "${times[@]}"; do
    [[ "$v" != *$'\n'* ]] && [[ "$v" =~ ^(~?[1-9][0-9]*|([01][0-9]|2[0-3]):([0-5][0-9])-([01][0-9]|2[0-3]):([0-5][0-9]))\ ([a-z-]+)(:\ *(.*))?$ ]] || usage
    n="${BASH_REMATCH[1]}"; kind="${BASH_REMATCH[6]}"; what="${BASH_REMATCH[8]}"; note=""
    if [[ "$n" == *-* ]]; then
      note="${n/-/ to }. "; from=$((10#${BASH_REMATCH[2]} * 60 + 10#${BASH_REMATCH[3]})); to=$((10#${BASH_REMATCH[4]} * 60 + 10#${BASH_REMATCH[5]}))
      n=$(((to - from + 1440) % 1440)); [ "$n" -gt 0 ] || die 2 "no minute between the two times: $v"
    fi
    [[ " ${kinds[*]} " == *" $kind "* ]] || die 2 "$convention names no kind \"$kind\": ${kinds[*]}"
    what="${what%.}"; note="$note${what:+$what. }"
    if [[ "$n" == "~"* ]] || [[ "$v" == [0-9][0-9]:* ]]; then note="${note}Estimated."; fi
    note="${note% }"; line="Maintainer time: ${n#\~} min, $kind"
    mark="<!-- after-merge: time $sha $(printf '%s\n%s' "$line" "$note" | sha256sum | cut -c1-16) -->"
    ! grep -qxF -- "$mark" "$tmp/marks" 2> /dev/null || die 2 "given twice: $v"
    echo "$mark" >> "$tmp/marks"
    printf '%s\n%s\n%s\n' "$line" "${note:+$'\n'$note$'\n'}" "$mark" > "$tmp/time.$i"; i=$((i + 1))
  done
fi

# ---- the runs and the deployments --------------------------------------------------------------------------------------
why() { head -n 1 "$tmp/err" | tr -d '[:cntrl:]' | cut -c 1-200; }
api --paginate --slurp "repos/$repo/actions/runs?head_sha=$sha&per_page=100" > "$tmp/runs.json" 2> "$tmp/err" && jq -e 'type == "array"' "$tmp/runs.json" > /dev/null 2>&1 \
  || { echo "runs: not read: $(why)"; echo null > "$tmp/runs.json"; }
# The runs of the other commits, only when a run was started by another one: without them, or in doubt, each run counts
echo null > "$tmp/others"
window="$(jq -r '[(. // [])[].workflow_runs[] | select(.event == "workflow_run") | .created_at | strings] | if . == [] then empty else "\(min | fromdateiso8601 - 21600 | todate)..\(max)" end' "$tmp/runs.json")"
if [ -n "$window" ]; then
  api --paginate --slurp "repos/$repo/actions/runs?created=$window&per_page=100" > "$tmp/others" 2> "$tmp/err" && jq -e 'type == "array"' "$tmp/others" > /dev/null 2>&1 \
    || { echo "runs of the other commits: not read, so that each run listed counts as one of this merge: $(why)"; echo null > "$tmp/others"; }
fi
q -n --slurpfile r "$tmp/runs.json" --slurpfile o "$tmp/others" --arg s "$sha" 'include "runs"; $r[0] | if . == null then {runs: null, aside: []}
  else [.[].workflow_runs[]] | told_apart([($o[0] // [])[].workflow_runs[] | select(.head_sha != $s)]) | {runs: [{workflow_runs: .own}], aside} end' > "$tmp/told" || die 2 "the runs of ${sha:0:7} cannot be read"
jq .runs "$tmp/told" > "$tmp/runs.json"; jq .aside "$tmp/told" > "$tmp/aside.json"
jq -r '.[] | "runs: \(.name) \(.html_url) is left aside (\(.conclusion // .status)): a run of \(.for[:7]) started it, not one of this merge"' "$tmp/aside.json"
: > "$tmp/deployments.nd"
deployed() { # <environment>: each deployment of the commit there with its last state, the oldest first. "inactive" says that a later one took its place
  local id states
  pages "repos/$repo/deployments?sha=$sha&environment=$(jq -rn --arg e "$1" '$e | @uri')&per_page=100" > "$tmp/list" || return 1
  : > "$tmp/states"
  while read -r id; do
    [ -n "$id" ] || continue
    states="$(pages "repos/$repo/deployments/$id/statuses?per_page=100")" || return 1
    # One that a run left aside has made is not of this merge either: its statuses name the run
    ! jq -e --slurpfile a "$tmp/aside.json" '[.[].log_url | strings] | any(.[]; . as $u | any($a[0][].id; . as $i | $u | test("/actions/runs/\($i)(?:[/?#]|$)")))' <<< "$states" > /dev/null || continue
    jq -c 'sort_by(.id) | map(.state) | (map(select(. != "inactive")) | last) // last // "no status" | {state: .}' <<< "$states" >> "$tmp/states"
  done < <(jq -r 'sort_by(.created_at, .id)[].id' "$tmp/list")
  jq -s . "$tmp/states"
}
while IFS= read -r env; do
  [ -n "$env" ] || continue
  list="$(deployed "$env" 2> "$tmp/err")" || { echo "deployments to $env: not read: $(why)"; list=null; }
  jq -nc --arg e "$env" --argjson l "$list" '{environment: $e, list: $l}' >> "$tmp/deployments.nd"
done < <(jq -r '.deployments // [] | .[]' "$profile")
q -n --slurpfile p "$tmp/pull.json" --slurpfile r "$tmp/runs.json" --slurpfile a "$tmp/aside.json" --slurpfile d <(jq -s . "$tmp/deployments.nd") --argjson now "$(date +%s)" --argjson quiet "$QUIET" \
  'include "after-merge"; {merged_at: $p[0].merged_at, now: $now, quiet: $quiet, runs: $r[0], aside: $a[0], deployments: $d[0]} | verdict' > "$tmp/verdict.json" || die 2 "the runs of ${sha:0:7} cannot be read"

# ---- the comments ------------------------------------------------------------------------------------------------------
comment() { # <issue> <file> <name>: posts it once its text is known to be public, or shows it
  local url
  (cd "$top" && bash "$fix/review.sh" scan "$2" && bash "$fix/withheld.sh" check "$2") > "$tmp/check" 2>&1 || { sed 's/^/  /' "$tmp/check"; refuse "$3 on #$1: not posted, its text may not be public as it is"; return 0; }
  [ "$(wc -m < "$2")" -le 65536 ] || { refuse "$3 on #$1: not posted, longer than a comment of GitHub"; return 0; }
  if [ "$post" -eq 0 ]; then echo "$3 on #$1, to be posted with --post:"; sed 's/^/  | /' "$2"; return 0; fi
  if url="$(cd "$top" && gh api "repos/$repo/issues/$1/comments" -F body=@"$2" --jq .html_url)"; then echo "$3 on #$1: posted $url"
  else refuse "$3 on #$1: could not be posted"; fi
}
[ "${#issues[@]}" -gt 0 ] || echo "proof: #$pr closes no issue here: there is nothing to prove"
for n in ${issues[@]+"${issues[@]}"}; do
  api "repos/$repo/issues/$n" > "$tmp/issue.json" && pages "repos/$repo/issues/$n/comments?per_page=100" > "$tmp/comments.$n" \
    || { rm -f "$tmp/comments.$n"; refuse "proof on #$n: not posted, the issue or its comments could not be read"; continue; }
  [ "$(jq -r .state "$tmp/issue.json")" = closed ] || echo "issue: #$n is open, though #$pr is merged"
  done_="$(q -r --arg s "$sha" --argjson l "$logins" 'include "after-merge"; posted_proof($s; $l)' "$tmp/comments.$n")"
  [ -z "$done_" ] || { echo "proof on #$n: already posted: $done_"; continue; }
  q -nr --slurpfile p "$tmp/pull.json" --slurpfile i "$tmp/issue.json" --slurpfile v "$tmp/verdict.json" --arg at "$(date -u '+%Y-%m-%d at %H:%M UTC')" \
    'include "after-merge"; {pull: $p[0], issue: $i[0], verdict: $v[0], read_at: $at} | proof' > "$tmp/proof" || die 2 "the proof of #$n cannot be written"
  if jq -e '.stops != []' "$tmp/verdict.json" > /dev/null; then
    refuse "proof on #$n: not posted:"; jq -r '.stops[] | "  \(.)"' "$tmp/verdict.json"
    if [ "$post" -eq 0 ]; then echo "it would read, as things stand:"; sed 's/^/  | /' "$tmp/proof"; fi
  else comment "$n" "$tmp/proof" proof; fi
done
for ((i = 0; i < ${#times[@]}; i++)); do
  [ -f "$tmp/comments.$chosen" ] || { refuse "time on #$chosen: not posted, its comments could not be read"; break; }
  done_="$(q -r --arg m "$(tail -n 1 "$tmp/time.$i")" --argjson l "$logins" 'include "after-merge"; posted_mark($m; $l)' "$tmp/comments.$chosen")"
  if [ -n "$done_" ]; then echo "time on #$chosen: already posted: $done_"; else comment "$chosen" "$tmp/time.$i" time; fi
done

# ---- the workspace -----------------------------------------------------------------------------------------------------
g() { git -C "$top" "$@"; }
. "$here/../../identity/sessions.sh"
. "$here/../../identity/clone.sh"
clean() {
  local branch tip name c changes at; branch="$(jq -r .head.ref "$tmp/pull.json")"
  open_sessions "$top" || { refuse "clean-up: refused, whether a session is open cannot be told: $ERR"; return 0; }
  [ -z "$SESSIONS" ] || { refuse "clean-up: refused, a Claude Code session is open in it (process $SESSIONS)"; return 0; }
  changes="$(g status --porcelain --untracked-files=normal)" || { refuse "clean-up: refused, git status failed"; return 0; }
  [ -z "$changes" ] || { refuse "clean-up: refused, the work tree is not clean: $(cut -c 4- <<< "$changes" | head -n 8 | paste -sd ' ' -)"; return 0; }
  pages "repos/$repo/pulls/$pr/commits?per_page=100" | jq -r '.[].sha' > "$tmp/commits" || { refuse "clean-up: refused, the commits of #$pr could not be read"; return 0; }
  jq -r .head.sha "$tmp/pull.json" >> "$tmp/commits"
  at="$(g symbolic-ref -q --short HEAD)" || at=HEAD
  for name in "$at" "$branch" "$default"; do
    if [ "$name" = HEAD ]; then c="$(g rev-parse HEAD)"; else c="$(g rev-parse -q --verify "refs/heads/$name")" || continue; fi
    grep -qxF "$c" "$tmp/commits" || in_default "$c" || { refuse "clean-up: refused, $name holds a commit that is neither in #$pr nor in $default, or it cannot be told: ${c:0:7}"; return 0; }
  done
  tip="$(g rev-parse -q --verify "refs/heads/$branch")" || tip=""; [ "$branch" != "$default" ] || tip=""
  if [ "$post" -eq 0 ]; then echo "clean-up, to be done with --post: bring $default up to date${tip:+, delete $branch (${tip:0:7})}"; return 0; fi
  to_default "$top" "$default" "$tmp" || { refuse "clean-up: $ERR"; return 0; }
  if [ -n "$tip" ]; then
    [ "$(g rev-parse -q --verify "refs/heads/$branch")" = "$tip" ] && g branch -q -D "$branch" 2> "$tmp/err" || { refuse "clean-up: $branch could not be deleted: $(why)"; return 0; }
  fi
  echo "clean-up: on $default at $(g rev-parse --short=7 HEAD)${tip:+, $branch deleted (it was ${tip:0:7})}"
}
clean
exit "$rc"
