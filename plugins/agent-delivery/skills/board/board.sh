#!/usr/bin/env bash
# The production board: the station of each open work item, the command that comes next, and what waits for
# the maintainer. It only reads: GitHub through `gh api`, GET alone, and the documents of the work tree. It starts, posts
# and changes nothing, and no model takes part (board.jq holds the rules).
#
#   board.sh [--json] [<checkout>...]          the board of each checkout, the current work tree by default
#   board.sh item [--json] <n> [<checkout>]    one issue or pull request, and why it is there
#   board.sh render [--json] <snapshot.json>   the board of a saved snapshot (tests)
#
# A checkout is a directory of a clone whose root holds .claude/agent-profile.json; its profile names the repository.
#
# Stations: 04 Design, 05 Planning, 06 Engineering, 07 Quality, 08 Delivery, 09 Validation. An open issue never stands
# at 00 to 03: the skill `board` places a text that has no issue.
# Groups: yours, waits for the maintainer; ready, can start now; moving, needs nobody; blocked, waits for an open issue;
# unknown, could not be read; container, an issue whose sub-issues carry the work (counted, listed by --json alone).
#
# The profile's optional key "board" says how the product marks its issues; each name is a label, an issue type or a
# value of a single-select field:
#   { feature: the mark of a feature, which a Business Process is designed from (needs business_process),
#     priorities: [marks, the most urgent first], by_hand: the mark of an issue that no agent can do,
#     headings: [what "## <heading>" a ready issue holds] }
# Without it, nothing is ranked, no feature is recognised and no issue is refused for its form.
#
# What it does not see: a run in progress, which is on nobody's GitHub before its pull request; whether the maintainer opened the
# protected paths (fix-issue checks that at its plan); whether a text under a heading is good.
#
# Exit: 0 done; 2 usage, or GitHub or git that cannot be read; 3 no profile or an invalid one; 4 no such open item.
set -euo pipefail

here="$(dirname "$(realpath "$0")")"
fix="$here/../fix-issue"
die() { local c="$1"; shift; echo "board: $*" >&2; exit "$c"; }
usage() { die 2 "usage: board.sh [--json] [<checkout>...] | item [--json] <n> [<checkout>] | render [--json] <snapshot.json>"; }
command -v jq > /dev/null || die 2 "jq is required"

tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
api() { gh api --method GET "$@"; }
pages() { api --paginate --slurp "$1" | jq 'add // []'; }

# The value of <key> in the front matter that opens a file read on stdin.
front() {
  awk -v k="$1" 'NR == 1 && $0 != "---" { exit } NR > 1 && $0 == "---" { exit }
                 NR > 1 && index($0, k ": ") == 1 { sub(/\r$/, ""); print substr($0, length(k) + 3); exit }'
}

# The Business Process documents of a commit, as [{bp, file, issue, status}].
documents() { # <checkout> <commit> <directory>
  local f id name list
  list="$(git -C "$1" ls-tree -r --name-only "$2" -- "$3/")" || return 1
  while IFS= read -r f; do
    [[ "$f" =~ /(BP-[0-9]{3})-[^/]*/((process|acceptance|contract)\.md)$ ]] || continue
    id="${BASH_REMATCH[1]}"; name="${BASH_REMATCH[2]}"
    git -C "$1" show "$2:$f" > "$tmp/doc" || return 1
    jq -n --arg bp "$id" --arg file "$name" --arg issue "$(front issue < "$tmp/doc")" --arg status "$(front status < "$tmp/doc")" \
      '{bp: $bp, file: $file, issue: ($issue | tonumber? // null), status: (if $status == "" then "without a status" else $status end)}'
  done <<< "$list" | jq -s .
}

snapshot() { # <checkout> -> the snapshot on stdout
  local top profile repo head default n sha dir docs='[]'
  top="$(git -C "$1" rev-parse --show-toplevel 2> /dev/null)" || die 2 "not a git work tree: $1"
  profile="$top/.claude/agent-profile.json"
  (cd "$top" && AGENT_PROFILE="$profile" "$fix/profile.sh" check > /dev/null) || exit 3
  repo="$(jq -r .repository "$profile")"
  default="$(api "repos/$repo" --jq .default_branch)" || die 2 "cannot read $repo"
  head="$(api "repos/$repo/commits/$default" --jq .sha)" || die 2 "cannot read $default of $repo"

  pages "repos/$repo/issues?state=open&per_page=100" > "$tmp/all.json" || die 2 "cannot read the issues of $repo"
  jq '[.[] | select(.pull_request == null)]' "$tmp/all.json" > "$tmp/issues.json"
  pages "repos/$repo/pulls?state=open&per_page=100" > "$tmp/pulls.raw" || die 2 "cannot read the pull requests of $repo"

  # Each pull request with the count of its checks; a rerun replaces the earlier run of the same name.
  : > "$tmp/pulls.nd"
  while read -r n sha; do
    [ -n "$n" ] || continue
    api --paginate --slurp "repos/$repo/commits/$sha/check-runs?per_page=100" | jq '[.[].check_runs[]]' > "$tmp/checks.json" \
      || die 2 "cannot read the checks of #$n"
    jq -c --argjson n "$n" --slurpfile c "$tmp/checks.json" '
      .[] | select(.number == $n) | {number, title, body, draft, labels, checks: ($c[0] | {
        pending: map(select(.status != "completed")) | length,
        failed: map(select(.status == "completed" and (.conclusion | IN("success", "neutral", "skipped") | not))) | length,
        passed: map(select(.conclusion == "success")) | length})}' "$tmp/pulls.raw" >> "$tmp/pulls.nd"
  done < <(jq -r '.[] | "\(.number) \(.head.sha)"' "$tmp/pulls.raw")
  jq -s . "$tmp/pulls.nd" > "$tmp/pulls.json"

  : > "$tmp/blockers.nd"
  while read -r n; do
    [ -n "$n" ] || continue
    pages "repos/$repo/issues/$n/dependencies/blocked_by?per_page=100" > "$tmp/blk.json" || die 2 "cannot read what blocks #$n"
    jq -c --arg n "$n" --arg repo "$repo" '{key: $n, value: [.[] | (.repository_url | sub("^.*/repos/"; "")) as $r
      | {ref: ((if $r == $repo then "" else $r end) + "#\(.number)"), state}]}' "$tmp/blk.json" >> "$tmp/blockers.nd"
  done < <(jq -r '.[] | select((.issue_dependencies_summary.blocked_by // 0) > 0) | .number' "$tmp/issues.json")
  jq -s from_entries "$tmp/blockers.nd" > "$tmp/blockers.json"

  dir="$(jq -r '.business_process.directory // empty' "$profile")"
  if [ -n "$dir" ]; then
    git -C "$top" cat-file -e "$head^{commit}" 2> /dev/null || git -C "$top" fetch -q origin "$default" \
      || die 2 "cannot fetch $default of $repo"
    docs="$(documents "$top" "$head" "$dir")" || die 2 "cannot read $dir at $head"
  fi

  api "repos/$repo/actions/runs?branch=$default&head_sha=$head&per_page=100" > "$tmp/runs.json" || die 2 "cannot read the runs of $default"
  jq '[.workflow_runs | group_by(.workflow_id)[] | max_by(.run_number) | select(.status == "completed" and (.conclusion | IN("success", "neutral", "skipped") | not))
       | {name, conclusion, url: .html_url}]' "$tmp/runs.json" > "$tmp/main.json"

  jq -n --arg repository "$repo" --arg head "$head" --slurpfile profile "$profile" --slurpfile issues "$tmp/issues.json" \
    --slurpfile pulls "$tmp/pulls.json" --slurpfile blockers "$tmp/blockers.json" --slurpfile main "$tmp/main.json" --argjson documents "$docs" \
    '{repository: $repository, head: $head, profile: $profile[0], issues: $issues[0], pulls: $pulls[0], blockers: $blockers[0],
      documents: $documents, main: $main[0], attempts: {}}' > "$tmp/snap.json"

  # The earlier attempts, only of the issues that nothing else holds back: two calls for each.
  : > "$tmp/attempts.nd"
  while read -r n; do
    [ -n "$n" ] || continue
    pages "repos/$repo/issues/$n/timeline?per_page=100" > "$tmp/timeline.json" || continue
    pages "repos/$repo/issues/$n/comments?per_page=100" > "$tmp/comments.json" || continue
    local line rc=0
    line="$(cd "$top" && ATTEMPTS_REPO="$repo" AGENT_PROFILE="$profile" CLAUDE_PROJECT_DIR="$top" "$fix/attempts.sh" --from "$tmp/timeline.json" "$tmp/comments.json" "$n")" || rc=$?
    [ "$rc" -eq 0 ] || [ "$rc" -eq 9 ] || continue
    [[ "$line" =~ ^attempts:\ ([0-9]+)\ on.*\;\ limit\ ([0-9]+)\  ]] || continue
    jq -c --arg n "$n" --argjson t "${BASH_REMATCH[1]}" --argjson l "${BASH_REMATCH[2]}" '
      {key: $n, value: {total: $t, limit: $l, last: ([.[] | (.body // "") | split("\n")[0] | sub("\r$"; "")
        | select(startswith("Run stopped: ")) | ltrimstr("Run stopped: ")] | last)}}' "$tmp/comments.json" >> "$tmp/attempts.nd"
  done < <(jq -f "$here/board.jq" "$tmp/snap.json" | jq -r '.rows[] | select(.group == "unknown") | .number')
  jq --slurpfile a <(jq -s from_entries "$tmp/attempts.nd") '.attempts = $a[0]' "$tmp/snap.json"
}

show() { # a board on stdin
  jq -r '
    def line: "  " + (if .number then "#\(.number)" else "main" end) + "  \(.station)  \(.title)\n      \(.why)\n      next: \(.next)";
    def part($g; $t): [.rows[] | select(.group == $g)] | if length == 0 then empty else "\n\($t) (\(length))", (.[] | line) end;
    "\(.repository) at \(.head[0:7])",
    part("yours"; "Waits for you"), ([.rows[] | select(.group == "ready")] | if length == 0 then empty else "\nCan start now (\(length)), the most urgent first",
      (.[] | "  \(.next)\(if .priority then "  [\(.priority)]" else "" end)  \(.title)\(if .why | contains("last run stopped") then "  (\(.why | sub("^no open blocker, "; "")))" else "" end)") end), part("moving"; "Moving on its own"), part("unknown"; "Could not be read"),
    ([.rows[] | select(.group == "blocked")] | if length == 0 then empty else "\nBlocked (\(length))", (.[] | "  #\(.number)  \(.why)  \(.title)") end),
    (if (.rows | length) == 0 then "\nNothing is open." else empty end)'
}

json=0; mode=board; args=()
case "${1:-}" in item|render) mode="$1"; shift ;; esac
for a in "$@"; do case "$a" in --json) json=1 ;; -*) usage ;; *) args+=("$a") ;; esac; done
print() { if [ "$json" -eq 1 ]; then cat; else show; fi; }

case "$mode" in
  render) [ "${#args[@]}" -eq 1 ] && [ -f "${args[0]}" ] || usage
    jq -f "$here/board.jq" "${args[0]}" | print ;;
  item) [ "${#args[@]}" -ge 1 ] && [ "${#args[@]}" -le 2 ] && [[ "${args[0]}" =~ ^[1-9][0-9]*$ ]] || usage
    snapshot "${args[1]:-.}" > "$tmp/out.json"
    jq -f "$here/board.jq" "$tmp/out.json" | jq --argjson n "${args[0]}" '.rows |= map(select(.number == $n))' > "$tmp/item.json"
    if jq -e '.rows == []' "$tmp/item.json" > /dev/null; then
      by="$(jq -r --argjson n "${args[0]}" '[.pulls[] | select((.body // "") | test("(?i)\\b(close[sd]?|fix(e[sd])?|resolve[sd]?) #\($n)\\b")) | "#\(.number)"] | join(", ")' "$tmp/out.json")"
      die 4 "#${args[0]} is not an open item${by:+ of its own: pull request $by closes it}"
    fi
    if [ "$json" -eq 1 ]; then cat "$tmp/item.json"; else
      jq -r '.repository as $r | .rows[] | "\($r)#\(.number)  \(.title)\nstation: \(.station)\ngroup: \(.group)\nwhy: \(.why)\nnext: \(.next)"' "$tmp/item.json"; fi ;;
  board) [ "${#args[@]}" -gt 0 ] || args=(.)
    first=1
    for d in "${args[@]}"; do
      [ "$first" -eq 1 ] || [ "$json" -eq 1 ] || echo
      first=0
      snapshot "$d" > "$tmp/out.json"
      jq -f "$here/board.jq" "$tmp/out.json" | print
    done ;;
esac
