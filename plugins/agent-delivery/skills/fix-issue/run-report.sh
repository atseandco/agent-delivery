#!/usr/bin/env bash
#
# How well the runs of a repository follow the fix-issue skill (issue #14), from what they publish on its issues, without
# a model. It reads GitHub, and writes nothing there.
#
#   run-report.sh fetch --since <YYYY-MM-DD> [--until <YYYY-MM-DD>] --out <file>
#       saves the traces of the runs whose record was posted in the period, --until excluded, in <file>: the comments "Run
#       record:", "Run plan:" and "Run stopped:", back to the start of the first of these runs, and the pull requests that the
#       records name. Only the comments of the profile's two logins (logins.agent, logins.maintainer) are saved; the others
#       that begin alike are counted. Run it in the product's work tree: the profile gives the repository and the protected paths.
#   run-report.sh report [--json] <file>
#       reads that file alone, and says for each rule of SKILL.md that these traces can prove or refute how many runs
#       followed it, how many did not, and which ones; then the rules that no trace shows, with what it would take; and the
#       runs, outcomes, reasons, cycles, minutes, tokens and estimated cost of the period, and what each level of the calls to Codex
#       cost and gave. The same file gives the same report.
#
# A run is one record, with the plans and the stops posted on its issue while it lasted. For a rule, it is one of: "followed"; "not
# followed"; "not measured", when its record lacks what the rule needs, as one of an earlier version does; "not concerned".
# The rules are those of the version that reports: a run made with an earlier one is judged by them too, except where a record
# shows that its version did not have the rule yet. A pull request is read as it is when it is fetched, not as it was opened.
#
# --json: { schema: "run-report/1", repository, since, until, fetched_at,
#   period: { runs, unreadable, outcomes, stop_reasons, cycles: {<step>: {<cycles>: runs}}, minutes, codex_tokens, estimated_usd: {median, of},
#     levels: {critical, careful, routine: {calls, tokens: {total, of}, seconds: {total, of}, blocking_findings, reviews, second_cycles}}, calls_without_level,
#     second_cycle_inputs: {correction, whole: {calls, tokens: {median, of}, blocking_findings}}, second_cycles_without_input },
#   rules: [ {id, section, rule, followed, not: [{issue, run_id, why}], not_measured: [{issue, run_id}], not_concerned} ],
#   not_measurable: [ {section, rule, needed} ], ignored }
#
# Exit: 0 done; 2 usage, a file that is not one of fetch, or GitHub not read: <file> is then left as it was; 3 the profile.

set -euo pipefail

HERE="$(cd "$(dirname "$(realpath "$0")")" && pwd)"
die() { local code="$1"; shift; echo "run-report: $*" >&2; exit "$code"; }
usage() { die 2 "usage: run-report.sh fetch --since <YYYY-MM-DD> [--until <YYYY-MM-DD>] --out <file> | report [--json] <file>"; }
command -v jq > /dev/null || die 2 "jq is required"

cmd_report() {
  local form=person
  if [ "${1:-}" = --json ]; then form=program; shift; fi
  [ $# -eq 1 ] || usage
  [ -f "$1" ] || die 2 "no such file: $1"
  jq -e '.schema == "run-traces/1"' "$1" > /dev/null 2>&1 || die 2 "not a file of run-report.sh fetch: $1"
  if [ "$form" = program ]; then jq -L "$HERE" 'include "run-report"; report' "$1"
  else jq -r -L "$HERE" 'include "run-report"; report | page' "$1"; fi || die 2 "$1 cannot be read"
}

cmd_fetch() {
  local since="" until="" out=""
  while [ $# -gt 0 ]; do
    [ $# -ge 2 ] || usage
    case "$1" in --since) since="$2" ;; --until) until="$2" ;; --out) out="$2" ;; *) usage ;; esac
    shift 2
  done
  [ -n "$since" ] && [ -n "$out" ] || usage
  for d in "$since" ${until:+"$until"}; do [[ "$d" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}$ ]] || usage; done
  since="${since}T00:00:00Z"; [ -z "$until" ] || until="${until}T00:00:00Z"

  bash "$HERE/profile.sh" check > /dev/null || exit 3
  local repo logins pr begin; repo="$(bash "$HERE/profile.sh" get repository)"; logins="$(bash "$HERE/profile.sh" get logins)"
  T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
  bash "$HERE/profile.sh" patterns | while read -r _ glob; do bash "$HERE/profile.sh" regex "$glob"; done | jq -R . | jq -sc . > "$T/protected"
  list() { gh api --paginate --slurp "$1" > "$2.pages" && jq 'add // []' "$2.pages" > "$2"; }   # every page of a read, as one list
  comments() { list "repos/$repo/issues/comments?since=$1&per_page=100" "$T/comments" || die 2 "the comments of $repo were not read"
    jq -L "$HERE" --argjson l "$logins" 'include "run-report"; traces($l)' "$T/comments" > "$T/kept" || die 2 "the comments of $repo cannot be read"; }
  comments "$since"
  # A run that began before the period posted its plan there
  begin="$(jq -r -L "$HERE" --arg s "$since" 'include "run-report"; [ .comments[] | select(.created_at >= $s) | record | .started_at ] | min // $s' "$T/kept")"
  [[ "$begin" < "$since" ]] && comments "$begin"

  # A pull request takes three reads. Four are read side by side: GitHub bounds what is asked of it at the same time
  pull() { # <number>: its line of pulls, in a file of its own
    local d="$T/pr.$1" p ok=1; mkdir "$d"
    gh api "repos/$repo/pulls/$1" > "$d/pull" & local a=$!
    list "repos/$repo/pulls/$1/commits?per_page=100" "$d/commits" & local b=$!
    list "repos/$repo/pulls/$1/files?per_page=100" "$d/files" & local c=$!
    for p in "$a" "$b" "$c"; do wait "$p" || ok=0; done
    [ "$ok" = 1 ] && jq -c --slurpfile c "$d/commits" --slurpfile f "$d/files" '{number, title, draft, body: ((.body // "") | gsub("\r"; "")), created_at, merged_by: .merged_by.login,
      commits: [ $c[0][] | {date: .commit.committer.date, subject: (.commit.message | split("\n")[0]), parents: (.parents | length)} ],
      files: ([ $f[0][] | .filename, (.previous_filename // empty) ] | unique)}' "$d/pull" > "$d/line"
  }
  local -a numbers=() jobs=(); local i
  mapfile -t numbers < <(jq -r -L "$HERE" --arg s "$since" --arg u "$until" 'include "run-report"; [ .comments[] | posted($s; $u) | record | .pull_request | numbers ] | unique[]' "$T/kept")
  : > "$T/pulls"
  for ((i = 0; i < ${#numbers[@]}; i += 4)); do
    jobs=(); for pr in "${numbers[@]:i:4}"; do pull "$pr" & jobs+=("$!:$pr"); done
    for pr in "${jobs[@]}"; do wait "${pr%%:*}" || die 2 "the pull request #${pr#*:} was not read"; cat "$T/pr.${pr#*:}/line" >> "$T/pulls"; done
  done
  jq --slurpfile p "$T/pulls" --slurpfile protected "$T/protected" --arg repo "$repo" --arg s "$since" --arg u "$until" --argjson l "$logins" --arg at "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
    '{schema: "run-traces/1", repository: $repo, since: $s, until: (if $u == "" then null else $u end), fetched_at: $at, logins: $l, protected: $protected[0], ignored, comments, pulls: $p}' "$T/kept" > "$T/out"
  cp "$T/out" "$out.tmp" && mv -f "$out.tmp" "$out" || die 2 "cannot write $out"
  jq -r '"run-report: \(.comments | length) comments and \(.pulls | length) pull requests of \(.repository) saved, \(.ignored) of other logins left out"' "$out"
}

case "${1:-}" in
  fetch) shift; cmd_fetch "$@" ;;
  report) shift; cmd_report "$@" ;;
  *) usage ;;
esac
