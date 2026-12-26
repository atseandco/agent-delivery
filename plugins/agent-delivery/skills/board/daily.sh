#!/usr/bin/env bash
# What is ready to merge, once a day (issue #47): the board of each product, then one sheet for each of its open pull requests that wait
# for the maintainer. It only reads, starts and posts nothing, and no model takes part.
#
#   daily.sh [<checkout>...]     the current work tree by default; a checkout is a clone of a product, whose profile names the repository
#
# A sheet: the issue that it closes (board.jq); the class of the paths, renames counted on both sides (protected-paths.sh classes), and the first that is in a sensitive or a
# critical area, by the profile that the default branch holds; the checks of the last commit, and those that the base branch requires, by a ruleset or by a branch protection
# (pr-checks.sh --now); what the record of the run says of both reviews (run-report.sh fetch), and
# whether the commit was replaced since, which GitHub tells; what is under "To weigh before merging";
# then whether the maintainer may merge on the sheet, or reads the diff, and why. daily.jq holds the conditions, which are those of
# ADR-ORG-020: what cannot be read counts against the sheet. The words of the sheet come from the pull request: they are not a judgement.
#
# Between the two, what the dispatcher of this computer set aside (../../identity/dispatch.sh): the open issues that it started, or could not start, and that
# need the maintainer. It is known on the computer where the dispatcher runs, and nowhere else.
#
# Pull requests whose checks are running, or that wait for a revision, are on the board alone.
#
# Exit: 0 done; 2 usage, or a board that cannot be read; 3 no profile or an invalid one.
set -euo pipefail

here="$(dirname "$(realpath "$0")")"; fix="$here/../fix-issue"
die() { local c="$1"; shift; echo "daily: $*" >&2; exit "$c"; }
for a in "$@"; do case "$a" in -*) die 2 "usage: daily.sh [<checkout>...]" ;; esac; done
[ $# -gt 0 ] || set -- .
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT

api() { (cd "$top" && gh api --method GET "$@"); }
in_product() { (cd "$top" && AGENT_PROFILE="$BOUNDS" CLAUDE_PROJECT_DIR="$top" "$@"); }
HERE="$fix"; . "$fix/codex-level.sh"   # read_areas and first_in, which read HERE, REPO and BOUNDS

sheet() { # <number>; the pull request is in $tmp/pull.<number>
  local n="$1" pull="$tmp/pull.$1" base files=null classes=null area="" moved=false required=true sha replaced=null policy="$unread"; local -a paths=() names=()
  base="$(jq -r .base.ref "$pull")"; sha="$(jq -r .head.sha "$pull")"
  if api --paginate --slurp "repos/$repo/pulls/$n/files?per_page=100" > "$tmp/files" 2> /dev/null \
    && jq -e --slurpfile p "$pull" 'add // [] | length > 0 and length == $p[0].changed_files and all(.[]; [.filename, .previous_filename // ""] | all(contains("\n") | not))' "$tmp/files" > /dev/null; then
    files="$(jq -c 'add | [.[] | .filename, (.previous_filename // empty)] | unique' "$tmp/files")"
    mapfile -t paths < <(jq -r '.[]' <<< "$files")
    classes="$(jq -r '.[]' <<< "$files" | in_product bash "$fix/protected-paths.sh" classes | jq -R 'capture("^(?<class>[0-9?]+) (?<path>.*)$")' | jq -sc .)" || classes=null
    if read_areas; then area="$(first_in critical "${paths[@]}")" || area="$(first_in sensitive "${paths[@]}")" || area=""; else files=null; fi
  fi
  [ "$base" = "$default" ] || policy="it goes into $base, whose profile was not read"
  if api --paginate --slurp "repos/$repo/issues/$n/timeline?per_page=100" > "$tmp/timeline" 2> /dev/null; then
    replaced="$(jq 'add // [] | any(.[]; .event | IN("head_ref_force_pushed", "head_ref_deleted", "head_ref_restored", "base_ref_changed", "base_ref_force_pushed"))' "$tmp/timeline")" || replaced=null
  fi
  # The names that GitHub requires on the base branch, from its rulesets and from its protection, each with the App that must report it, if any
  if api --paginate --slurp "repos/$repo/rules/branches/$base?per_page=100" > "$tmp/rules" 2> /dev/null && api "repos/$repo/branches/$base" > "$tmp/branch" 2> /dev/null; then
    mapfile -t names < <(jq -rn --slurpfile r "$tmp/rules" --slurpfile b "$tmp/branch" '[($r[0] | add // [] | .[] | select(.type == "required_status_checks") | .parameters.required_status_checks[] | {context, app: .integration_id}),
      ($b[0].protection.required_status_checks | (.checks // [] | map({context, app: .app_id})) as $c | $c[], (.contexts // [] | .[] | select(IN($c[].context) | not) | {context: .}))]
      | map(if (.app // 0) > 0 then "@\(.app):\(.context)" else .context end) | unique[]')
  else required=false; fi
  in_product bash "$fix/pr-checks.sh" --now "$n" ${names[@]+"${names[@]}"} > "$tmp/checks" 2> /dev/null || true
  [ "$(api "repos/$repo/pulls/$n" --jq '.head.sha + " " + .base.ref' 2> /dev/null)" = "$sha $base" ] || moved=true
  jq -rn -L "$fix" -L "$here" --slurpfile p "$pull" --argjson f "$files" --argjson c "$classes" --arg a "$area" --argjson m "$moved" --argjson r "$required" --rawfile k "$tmp/checks" --slurpfile t "$tmp/traces" --slurpfile b "$tmp/board" --argjson e "$replaced" --arg o "$policy" \
    'include "daily"; {pull: $p[0], replaced: $e, policy: (if $o == "" then null else $o end), issues: [$b[0].closing | to_entries[] | select(.value | index($p[0].number)) | .key], moved: $m, files: $f, classes: $c, area: (if $a == "" then null else $a end), required: $r, checks: ($k | split("\n") | map(select(. != ""))), traces: $t[0]} | sheet'
}

. "$here/../../identity/sessions.sh"   # records_of, at_work

aside() { # of the issues that the board lists as such: one that a pull request closes is no longer there
  records_of "$repo" | jq -rs --slurpfile b "$tmp/board" --argjson busy "$(at_work "$repo")" '
    def said: gsub("[\\x00-\\x1f\\x7f]+"; " ");
    ([$b[0].rows[] | select(.kind == "issue")] | INDEX(.number)) as $rows
    | [group_by(.issue)[] | last | select(.cleared == null and (.state != "started" or (.session | IN($busy[]) | not))) | $rows[.issue | tostring] as $r | select($r != null and (.state != "held" or $r.group == "ready"))
        | {back: (if .state != "ended" or .back == null then "no" elif .blocked == null then "yes" else "later" end), line: "  #\(.issue)  \($r.title | said): \(.why | said)\(if .back != null and .blocked != null then ". It could not come back: \(.blocked | said)" else "" end)\n      \(if .state == "held" then "seen" else "in \(.workspace | sub("^.*/"; "")), started" end) on \(.at)"}]
    | (map(select(.back == "yes").line) | if . == [] then empty else "\nComes back by itself (\(length)), while the dispatcher runs: nothing to do", .[] end),
      (map(select(.back == "later").line) | if . == [] then empty else "\nCould not come back yet (\(length)): tried again while the dispatcher runs", .[] end),
      (map(select(.back == "no").line) | if . == [] then empty else "\nSet aside by the dispatcher (\(length)): it does not start them again by itself", .[], "  Once settled: claude-agent dispatch --clear <name> <issue>, or claude-agent next <name> --issue <issue>" end)'
}

first=1
for d in "$@"; do
  [ "$first" -eq 1 ] || echo; first=0
  BOARD_COMMAND=daily "$here/board.sh" --json "$d" > "$tmp/board" || exit $?
  "$here/board.sh" show "$tmp/board"
  top="$(git -C "$d" rev-parse --show-toplevel)"; BOUNDS="$top/.claude/agent-profile.json"; REPO="$top"; repo="$(jq -r .repository "$tmp/board")"
  aside
  mapfile -t numbers < <(jq -r '.rows[] | select(.kind == "pull" and (.group | IN("yours", "unknown"))) | .number' "$tmp/board")
  [ "${#numbers[@]}" -gt 0 ] || { printf '\nNo pull request waits for you.\n'; continue; }
  # The classes and the areas are those of the default branch: the clone may be behind, or on another one
  default="$(api "repos/$repo" --jq .default_branch 2> /dev/null)" || default=""; unread=""
  if [ -n "$default" ] && api "repos/$repo/contents/.claude/agent-profile.json?ref=$default" > "$tmp/contents" 2> /dev/null && jq -r .content "$tmp/contents" | base64 -d > "$tmp/profile.json" 2> /dev/null && jq -e 'type == "object"' "$tmp/profile.json" > /dev/null 2>&1; then BOUNDS="$tmp/profile.json"
  else unread="the profile of ${default:-the default branch} could not be read"; fi
  # Each pull request before the records, so that a commit pushed since is seen as one
  since=""; ready=()
  for n in "${numbers[@]}"; do
    if api "repos/$repo/pulls/$n" > "$tmp/pull.$n" 2> /dev/null; then ready+=("$n"); at="$(jq -r '.created_at[:10]' "$tmp/pull.$n")"; if [ -z "$since" ] || [[ "$at" < "$since" ]]; then since="$at"; fi
    else printf '\n#%s could not be read: read it on GitHub.\n' "$n"; fi
  done
  [ "${#ready[@]}" -gt 0 ] || continue
  rm -f "$tmp/traces"; in_product bash "$fix/run-report.sh" fetch --since "$since" --out "$tmp/traces" > /dev/null 2>&1 || echo null > "$tmp/traces"
  for n in "${ready[@]}"; do sheet "$n"; done
done
