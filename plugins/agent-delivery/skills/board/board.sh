#!/usr/bin/env bash
# The production board: the station of each open work item, the command that comes next, and what waits for
# the maintainer. It only reads: GitHub through `gh api`, GET alone, and the default branch, fetched into a temporary repository, so
# that no checkout changes, not even its FETCH_HEAD. It starts and posts nothing, and no model takes part (board.jq holds the rules;
# where a design stands is what design-bp's own script says, `bp.sh mode`).
#
#   board.sh [--json] [<checkout>...]          the board of each checkout, the current work tree by default
#   board.sh item [--json] <n> [<checkout>]    one issue or pull request, and why it is there
#   board.sh render [--json] <snapshot.json>   the board of a saved snapshot (tests)
#   board.sh show <board.json>                 the text of a board saved with --json (daily.sh)
#
# A checkout is a directory of a clone whose root holds .claude/agent-profile.json; its profile names the repository.
#
# Stations: 04 Design, 05 Planning, 06 Engineering, 07 Quality, 08 Delivery, 09 Validation. An open issue never stands
# at 00 to 03: the skill `board` places a text that has no issue.
# Groups: yours, waits for the maintainer; ready, can start now; moving, needs nobody; blocked, waits for an open issue;
# unknown, could not be read, as the checks and the workflows of a private repository with an App's token (../../identity/README.md); container, an issue whose sub-issues carry the work (counted, listed by --json alone).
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
usage() { die 2 "usage: board.sh [--json] [<checkout>...] | item [--json] <n> [<checkout>] | render [--json] <snapshot.json> | show <board.json>"; }
command -v jq > /dev/null || die 2 "jq is required"

tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
# From the checkout: the identity that `gh` takes there may be that repository's alone.
. "$here/../../identity/no-identity.sh"
# <exit code of gh> <what could not be read>: gh exits 4 when it has no login (`gh help exit-codes`); its words are then left out
unread() {
  [ "$1" -ne 4 ] || die 2 "no GitHub identity here. Type: $(identity_command "${BOARD_COMMAND:-board}" "$top" ${typed[@]+"${typed[@]}"})"
  cat "$tmp/err" >&2; die 2 "$2"
}
api() { (cd "$top" && gh api --method GET "$@"); }
pages() { api --paginate --slurp "$1" | jq 'add // []'; }
# The issues at a station that wait for a second reading, and the blocked features, whose blocker may be a foundation, those that a pull request closes included; of a list of numbers, or of all with null.
rows() { jq --arg s "$1" 'if $s == "04 Design" then .pulls = [] else . end' "$tmp/snap.json" | jq -f "$here/board.jq" | jq -r --arg s "$1" --argjson o "$2" '.rows[] | select($o == null or (.number | IN($o[]))) | select(.kind == "issue" and
    (.next == "run the board again" and .station == $s or $s == "04 Design" and .group == "blocked" and (.station | IN("04 Design", "05 Planning")))) | .number'; }

# The value of <key> in the front matter that opens a file read on stdin.
front() {
  awk -v k="$1" 'NR == 1 && $0 != "---" { exit } NR > 1 && $0 == "---" { exit }
                 NR > 1 && index($0, k ":") == 1 { sub(/^[^:]*:[ \t]*/, ""); sub(/[ \t\r]+$/, ""); print; exit }'
}

# A repository of its own, with the checkout's remote and credentials, and its objects when it has them all.
mirror() { # <default branch>
  local common; common="$(cd "$top" && realpath "$(git rev-parse --git-common-dir)")" || return 1
  git init -q "$tmp/git" && git -C "$tmp/git" config include.path "$common/config" || return 1
  [ "$(git -C "$top" rev-parse --is-shallow-repository)" = true ] || echo "$common/objects" > "$tmp/git/.git/objects/info/alternates"
  git -C "$tmp/git" fetch -q --no-tags origin "+refs/heads/$1:refs/remotes/origin/$1"
}

# The Business Process documents of <commit>, as [{bp, file, issue, status}], and the processes that changed after their contract.
documents() { # <commit> <directory>
  local f id name list last of
  list="$(git -C "$tmp/git" ls-tree -r --name-only "$1" -- "${2%/}/")" || return 1
  : > "$tmp/docs.nd"; : > "$tmp/stale"
  while IFS= read -r f; do
    [[ "$f" =~ /(BP-[0-9]{3})-[^/]*/((process|acceptance|contract)\.md)$ ]] || continue
    id="${BASH_REMATCH[1]}"; name="${BASH_REMATCH[2]}"
    git -C "$tmp/git" show "$1:$f" > "$tmp/doc" || return 1
    jq -n --arg bp "$id" --arg file "$name" --arg issue "$(front issue < "$tmp/doc")" --arg status "$(front status < "$tmp/doc")" \
      '{bp: $bp, file: $file, issue: ($issue | tonumber? // null), status: (if $status == "" then "without a status" else $status end)}' >> "$tmp/docs.nd"
    if [ "$name" = contract.md ]; then
      of="$(git -C "$tmp/git" log -1 --format=%H "$1" -- "$f")"
      last="$(git -C "$tmp/git" log -1 --format=%H "$1" -- "${f%/*}/process.md" "${f%/*}/acceptance.md")"
      [ -z "$last" ] || git -C "$tmp/git" merge-base --is-ancestor "$last" "$of" || echo "$id" >> "$tmp/stale"
    fi
  done <<< "$list"
  jq -s . "$tmp/docs.nd" > "$tmp/docs.json"; jq -Rn '[inputs]' "$tmp/stale" > "$tmp/stale.json"
}

blockers() { # <repository> <issue>: [{ref, state}], each reference named from the board's repository
  pages "repos/$1/issues/$2/dependencies/blocked_by?per_page=100" | jq --arg repo "$repo" '[.[] | (.repository_url | sub("^.*/repos/"; "")) as $r
    | {ref: ((if ($r | ascii_downcase) == ($repo | ascii_downcase) then "" else $r end) + "#\(.number)"), state}]'
}

# The checks of pull request <n>, or null. A suite may be running with no check run left open: a job that waits for another has none
# yet (as in fix-issue's pr-checks.sh). An identity without the permission leaves them null.
checks() { # <n>
  local sha; sha="$(jq -r --argjson n "$1" '.[] | select(.number == $n) | .head.sha' "$tmp/pulls.raw")"
  [ -n "$sha" ] || return 0
  echo null > "$tmp/checks.json"
  if api --paginate --slurp "repos/$repo/commits/$sha/check-runs?per_page=100" > "$tmp/runs.raw" 2> /dev/null \
    && api --paginate --slurp "repos/$repo/commits/$sha/check-suites?per_page=100" > "$tmp/suites.raw" 2> /dev/null; then
    jq -n --slurpfile r "$tmp/runs.raw" --slurpfile s "$tmp/suites.raw" '[$r[0][].check_runs[]] as $runs
      | {total: ($runs | length),
         open: ([$runs[], ($s[0][].check_suites[] | select((.latest_check_runs_count // 0) > 0)) | select(.status != "completed")] | length),
         failed: ([$runs[] | select(.status == "completed" and (.conclusion | IN("success", "neutral", "skipped") | not))] | length)}' > "$tmp/checks.json"
  fi
  jq -c --arg n "$1" '{key: $n, value: .}' "$tmp/checks.json" >> "$tmp/checks.nd"
}

snapshot() { # <checkout> [<n>] -> $tmp/out.json; with <n>, what only the other issues need is not read, and their rows mean nothing
  local only="${2:-0}" profile repo head default n sha dir key line rc list one=null near=null
  rm -rf "${tmp:?}"/*
  top="$(git -C "$1" rev-parse --show-toplevel 2> /dev/null)" || die 2 "not a git work tree: $1"
  profile="$top/.claude/agent-profile.json"
  (cd "$top" && AGENT_PROFILE="$profile" "$fix/profile.sh" check > /dev/null) || exit 3
  repo="$(jq -r .repository "$profile")"
  default="$(api "repos/$repo" --jq .default_branch 2> "$tmp/err")" || unread $? "cannot read $repo"
  head="$(api "repos/$repo/commits/$default" --jq .sha)" || die 2 "cannot read $default of $repo"

  pages "repos/$repo/issues?state=open&per_page=100" > "$tmp/all.json" || die 2 "cannot read the issues of $repo"
  jq '[.[] | select(.pull_request == null)]' "$tmp/all.json" > "$tmp/issues.json"
  pages "repos/$repo/pulls?state=open&per_page=100" > "$tmp/pulls.raw" || die 2 "cannot read the pull requests of $repo"

  # The issues whose blockers count: all, or the one asked for and its parent here.
  jq --argjson o "$only" --arg repo "$repo" 'if $o == 0 then . else
      ([.[] | select(.number == $o) | .parent_issue_url // "" | capture("/repos/(?<r>[^/]+/[^/]+)/issues/(?<n>[0-9]+)$")
        | select((.r | ascii_downcase) == ($repo | ascii_downcase)) | .n | tonumber]) as $p | map(select(.number == $o or (.number | IN($p[])))) end' \
    "$tmp/issues.json" > "$tmp/near.json"

  jq 'map({number, title, body, draft, labels, base: .base.ref, checks: null})' "$tmp/pulls.raw" > "$tmp/pulls.json"
  # For one item: itself, and, for a pull request, the issues that it names, whose design it may carry.
  if [ "$only" -ne 0 ]; then
    one="[$only]"
    near="$(jq -c --argjson o "$only" '[$o, (.[] | select(.number == $o) | .body // "" | scan("#([0-9]+)\\b")[0] | tonumber)] | unique' "$tmp/pulls.raw")"
  fi

  : > "$tmp/blockers.nd"
  while read -r n; do
    [ -n "$n" ] || continue
    list="$(blockers "$repo" "$n")" || die 2 "cannot read what blocks #$n"
    jq -nc --arg n "$n" --argjson l "$list" '{key: $n, value: $l}' >> "$tmp/blockers.nd"
  done < <(jq -r '.[] | select((.issue_dependencies_summary.blocked_by // 0) > 0) | .number' "$tmp/near.json")
  # A parent in another repository is read there, or said to be unread.
  while read -r key; do
    [ -n "$key" ] || continue
    list="$(blockers "${key%#*}" "${key#*#}" 2> /dev/null)" || list=null
    jq -nc --arg k "$key" --argjson l "$list" '{key: $k, value: $l}' >> "$tmp/blockers.nd"
  done < <(jq -r --arg repo "$repo" --argjson o "$only" '[.[] | select($o == 0 or .number == $o) | .parent_issue_url // "" | capture("/repos/(?<r>[^/]+/[^/]+)/issues/(?<n>[0-9]+)$")
    | select((.r | ascii_downcase) != ($repo | ascii_downcase)) | "\(.r)#\(.n)"] | unique[]' "$tmp/near.json")
  jq -s from_entries "$tmp/blockers.nd" > "$tmp/blockers.json"

  echo '[]' > "$tmp/docs.json"; echo '[]' > "$tmp/stale.json"
  dir="$(jq -r '.business_process.directory // empty' "$profile")"
  if [ -n "$dir" ]; then
    mirror "$default" || die 2 "cannot fetch $default of $repo"
    head="$(git -C "$tmp/git" rev-parse "refs/remotes/origin/$default")"
    documents "$head" "$dir" || die 2 "cannot read $dir at $head"
  fi

  echo null > "$tmp/main.json"
  if api --paginate --slurp "repos/$repo/actions/runs?branch=$default&head_sha=$head&per_page=100" > "$tmp/runs.raw" 2> /dev/null; then
    jq -L "$here" 'include "runs"; [latest_runs[] | select(run_state == "failed") | {name, conclusion, url: .html_url}]' "$tmp/runs.raw" > "$tmp/main.json"
  fi

  jq -n --arg repository "$repo" --arg default "$default" --arg head "$head" --slurpfile profile "$profile" --slurpfile issues "$tmp/issues.json" \
    --slurpfile pulls "$tmp/pulls.json" --slurpfile blockers "$tmp/blockers.json" --slurpfile main "$tmp/main.json" \
    --slurpfile documents "$tmp/docs.json" --slurpfile stale "$tmp/stale.json" \
    '{repository: $repository, default: $default, head: $head, profile: $profile[0], issues: $issues[0], pulls: $pulls[0], blockers: $blockers[0],
      documents: $documents[0], stale: $stale[0], main: $main[0], designs: {}, attempts: {}}' > "$tmp/snap.json"

  # Where the design of each feature stands, from the script that design-bp itself obeys, run in the temporary repository.
  : > "$tmp/designs.nd"
  while read -r n; do
    [ -n "$n" ] || continue
    (cd "$tmp/git" && AGENT_PROFILE="$profile" CLAUDE_PROJECT_DIR="$tmp/git" "$here/../design-bp/bp.sh" mode "$n" "$tmp/bp-$n" > /dev/null 2>&1) || continue
    jq -c --arg n "$n" 'def urls: [.unanswered[]?.url]; def open_pull: if .pull.state? == "open" then (.pull | {number, url}) else null end;
      {key: $n, value: {mode, processes: (.processes // []), unanswered: urls, pull: open_pull,
        missing: (if .approved then [] else .protected - (.approval | if .yes? then .paths else [] end) end),
        stuck: (if .bp == null and .parent.contested? != null then {why: "the split of #\(.parent.number), which it comes from, is contested", next: "/agent-delivery:design-bp \(.parent.number)"}
          elif .bp == null and .orphan != null then {why: "the last split of #\(.orphan.number) does not name it", next: "/agent-delivery:design-bp \(.orphan.number), or close this one if it is dropped"}
          elif .mode != "done" and .open != null and (.open.settled | not) then {why: "a question of its design stays open", next: "answer: \(.open.url)"} else null end),
        foundation: (.foundations | if . != null and (.waits | length) > 0 then {url, waits} else null end),
        contract: (.contract | if type != "object" or .state == null then null else {state, id, unanswered: urls, missing: (.missing // []),
          blocked: (if .blocked != null and .blocked.settled == null then .blocked.url else null end), pull: open_pull} end)}}' "$tmp/bp-$n/view.json" >> "$tmp/designs.nd"
  done < <(rows "04 Design" "$near")

  # The earlier attempts, only of the issues that nothing else holds back: two calls for each.
  : > "$tmp/attempts.nd"
  while read -r n; do
    [ -n "$n" ] || continue
    pages "repos/$repo/issues/$n/timeline?per_page=100" > "$tmp/timeline.json" || continue
    pages "repos/$repo/issues/$n/comments?per_page=100" > "$tmp/comments.json" || continue
    rc=0
    line="$(cd "$top" && ATTEMPTS_REPO="$repo" AGENT_PROFILE="$profile" CLAUDE_PROJECT_DIR="$top" "$fix/attempts.sh" --from "$tmp/timeline.json" "$tmp/comments.json" "$n")" || rc=$?
    [ "$rc" -eq 0 ] || [ "$rc" -eq 9 ] || continue
    [[ "$line" =~ ^attempts:\ ([0-9]+)\ on.*\;\ limit\ ([0-9]+)\  ]] || continue
    # The reason is told in the words of a login that the profile trusts, never of a passer-by.
    jq -c --arg n "$n" --argjson t "${BASH_REMATCH[1]}" --argjson l "${BASH_REMATCH[2]}" --slurpfile p "$profile" '
      {key: $n, value: {total: $t, limit: $l, last: ([.[] | select(.user.login | IN($p[0].logins.agent, $p[0].logins.maintainer)) | (.body // "") | split("\n")[0] | sub("\r$"; "")
        | select(startswith("Run stopped: ")) | ltrimstr("Run stopped: ")] | last)}}' "$tmp/comments.json" >> "$tmp/attempts.nd"
  done < <(rows "06 Engineering" "$one")

  : > "$tmp/checks.nd"
  while read -r n; do [ -z "$n" ] || checks "$n"; done < <(jq -r --argjson o "$one" --slurpfile d "$tmp/designs.nd" '
    ([$d[].value | .pull.number?, .contract.pull.number?] | map(numbers)) as $p | .[].number | select($o == null or IN($o[], $p[]))' "$tmp/pulls.raw")
  jq --slurpfile c <(jq -s from_entries "$tmp/checks.nd") --slurpfile a <(jq -s from_entries "$tmp/attempts.nd") --slurpfile d <(jq -s from_entries "$tmp/designs.nd") \
    '.attempts = $a[0] | .designs = $d[0] | .pulls |= map(.checks = $c[0][.number | tostring])' "$tmp/snap.json" > "$tmp/out.json"
}

show() { # a board on stdin
  jq -r '
    def line: "  " + (if .number then "#\(.number)" else "main branch" end) + "  \(.station)  \(.title)\n      \(.why)\n      next: \(.next)";
    def part($g; $t): [.rows[] | select(.group == $g)] | if length == 0 then empty else "\n\($t) (\(length))", (.[] | line) end;
    "\(.repository) at \(.head[0:7])",
    part("yours"; "Waits for you"), ([.rows[] | select(.group == "ready")] | if length == 0 then empty else "\nCan start now (\(length)), the most urgent first",
      (.[] | "  \(.next)\(if .priority then "  [\(.priority)]" else "" end)  \(.title)\(if .why | contains("last run stopped") then "  (\(.why | sub("^no open blocker, "; "")))" else "" end)") end), part("moving"; "Moving on its own"), part("unknown"; "Could not be read"),
    ([.rows[] | select(.group == "blocked")] | if length == 0 then empty else "\nBlocked (\(length))", (.[] | "  #\(.number)  \(.why)  \(.title)") end),
    (if (.rows | length) == 0 then "\nNothing is open." else empty end)'
}

json=0; mode=board; args=(); typed=()
case "${1:-}" in item|render|show) mode="$1"; shift ;; esac
for a in "$@"; do case "$a" in --json) json=1 ;; -*) usage ;; *) args+=("$a") ;; esac; done
# What to type again after the workspace's name: all but the checkouts
[ "$mode" != item ] || typed+=(item)
[ "$json" -eq 0 ] || typed+=(--json)
[ "$mode" != item ] || typed+=(${args[@]+"${args[0]}"})
[ -z "${BOARD_COMMAND:-}" ] || typed=()   # daily.sh has no such option
print() { if [ "$json" -eq 1 ]; then cat; else show; fi; }

case "$mode" in
  render) [ "${#args[@]}" -eq 1 ] && [ -f "${args[0]}" ] || usage
    jq -f "$here/board.jq" "${args[0]}" | print ;;
  show) [ "${#args[@]}" -eq 1 ] && [ "$json" -eq 0 ] && [ -f "${args[0]}" ] || usage
    show < "${args[0]}" ;;
  item) [ "${#args[@]}" -ge 1 ] && [ "${#args[@]}" -le 2 ] && [[ "${args[0]}" =~ ^[1-9][0-9]*$ ]] || usage
    snapshot "${args[1]:-.}" "${args[0]}"
    jq -f "$here/board.jq" "$tmp/out.json" | jq --argjson n "${args[0]}" '.rows |= map(select(.number == $n)) | .totals = (reduce .rows[] as $r ({}; .[$r.group] += 1))' > "$tmp/item.json"
    if jq -e '.rows == []' "$tmp/item.json" > /dev/null; then
      by="$(jq -r --arg n "${args[0]}" '[.closing[$n][]? | "#\(.)"] | join(", ")' "$tmp/item.json")"
      die 4 "#${args[0]} is not an open item${by:+ of its own: pull request $by closes it}"
    fi
    if [ "$json" -eq 1 ]; then cat "$tmp/item.json"; else
      jq -r '.repository as $r | .rows[] | "\($r)#\(.number)  \(.title)\nstation: \(.station)\ngroup: \(.group)\nwhy: \(.why)\nnext: \(.next)"' "$tmp/item.json"; fi ;;
  board) [ "${#args[@]}" -gt 0 ] || args=(.)
    first=1
    for d in "${args[@]}"; do
      [ "$first" -eq 1 ] || [ "$json" -eq 1 ] || echo
      first=0
      snapshot "$d"
      jq -f "$here/board.jq" "$tmp/out.json" | print
    done ;;
esac
