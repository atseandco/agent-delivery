#!/usr/bin/env bash
# A GitHub of one file, for the tests of this skill and for a trial run that must not reach
# GitHub: put first on PATH under the name gh, it answers the gh commands the skill uses from
# $GH_STUB, a JSON document, and writes there what they would have posted. No network, no token.
#
#   { "me": "<login that posts>", "issues": { "<n>": {number, title, body, user: {login}} },
#     "comments": { "<n>": [ {id, html_url, user: {login}, body} ] },          issues and pull requests
#     "pulls": [ {number, html_url, state, merged_at, title, body, draft, user, head: {ref, repo: {full_name}}} ],
#     "reviews": { "<n>": [ {id, html_url, user, state, body} ] },
#     "lines": { "<n>": [ {id, html_url, user, path, line, body} ] },
#     "labels": [ "<name>" ], "refuse": [ "<METHOD path>", as this file spells it: each one fails ] }
#
# An issue that it opens has "id", which is not its number, and keeps labels, type, parent and blocked_by.
#
# GH_STUB_FAIL=1 makes every write fail. A command it does not know exits 1 and says so.
set -euo pipefail
db="${GH_STUB:?GH_STUB names the JSON document}"
die() { echo "gh-stub: $1" >&2; exit 1; }
write() { [ -z "${GH_STUB_FAIL:-}" ] || die "HTTP 502"; jq "$@" "$db" > "$db.tmp" && mv "$db.tmp" "$db"; }
next='([.comments[]?[]?.id, .pulls[]?.number, (.issues | keys[] | tonumber)] | max + 1)'

[ $# -ge 1 ] || die "no command"
all="$*"; group="$1"; shift
labels='[]'; id=""; type=""; path=""; filter=""; method=GET; body=""; title=""; head=""; draft=false; number=""; json=""
[ "$group" = api ] || { sub="${1:-}"; shift || true; }
while [ $# -gt 0 ]; do
  case "$1" in
    --jq|-q) filter="$2"; shift 2 ;;
    -X|--method) method="$2"; shift 2 ;;
    -F|-f|--field|--raw-field)
      case "$2" in body=@*) body="$(cat -- "${2#body=@}")" ;; body=*) body="${2#body=}" ;; title=*) title="${2#title=}" ;;
        'labels[]='*) labels="$(jq -c --arg l "${2#*=}" '. + [$l]' <<< "$labels")" ;; sub_issue_id=*|issue_id=*) id="${2#*=}" ;; type=*) type="${2#type=}" ;; *) die "field $2" ;; esac
      [ "$method" != GET ] || method=POST; shift 2 ;;
    --body-file) body="$(cat -- "$2")"; shift 2 ;;
    --body|-b) body="$2"; shift 2 ;;
    --title|-t) title="$2"; shift 2 ;;
    --head|-H) head="$2"; shift 2 ;;
    --base|-B|--repo|-R|--per-page|--limit|--state) shift 2 ;;
    --json) json="$2"; shift 2 ;;
    --draft) draft=true; shift ;;
    --paginate|--comments) shift ;;
    -*) die "option $1 of: gh $all" ;;
    *) if [ "$group" = api ]; then path="$1"; else number="$1"; fi; shift ;;
  esac
done
show() { if [ -n "$filter" ]; then jq -r "$filter"; else cat; fi; }

if [ "$group" = api ]; then
  p="${path#/}"; p="${p%%\?*}"; p="$(sed -E 's#^repos/([^/]+|\{owner\})/([^/]+|\{repo\})/##' <<< "$p")"
  if jq -e --arg c "$method $p" '.refuse // [] | index($c) != null' "$db" > /dev/null; then echo "gh: Validation Failed (HTTP 422)" >&2; exit 1; fi
  n="${p#issues/}"; n="${n%%/*}"
  case "$method $p" in
    "GET issues") c="$(sed -nE 's/.*[?&]creator=([^&]*).*/\1/p' <<< "$path")"
      jq --arg c "$c" '[.issues[] | select($c == "" or (.user.login | @uri) == $c)]' "$db" | show ;;
    "POST issues") write --arg b "$body" --arg t "$title" "$next"' as $n | .me as $me | .issues["\($n)"] = {id: ($n * 1000), number: $n, title: $t, body: $b, state: "open", html_url: "https://github.invalid/issues/\($n)", user: {login: $me}, labels: [], blocked_by: []} | .comments["\($n)"] = []'
      jq '[.issues[]] | max_by(.number)' "$db" | show ;;
    "GET labels") jq '[.labels // [] | .[] | {name: .}]' "$db" | show ;;
    "PATCH issues/comments/"*) write --argjson i "${p##*/}" --arg b "$body" '.comments |= map_values(map(if .id == $i then .body = $b else . end))' ;;
    "POST issues/"*"/labels") write --arg n "$n" --argjson l "$labels" '.issues[$n].labels = ((.issues[$n].labels // []) + $l | unique)' ;;
    "GET issues/"*"/parent") jq -e --arg n "$n" '.issues[$n].parent // empty | {number: .}' "$db" | show || die "HTTP 404" ;;
    "POST issues/"*"/sub_issues") write --argjson n "$n" --argjson i "$id" '.issues |= map_values(if .id == $i then .parent = $n else . end)' ;;
    "GET issues/"*"/dependencies/blocked_by") jq --arg n "$n" '. as $d | [.issues[$n].blocked_by // [] | .[] as $i | $d.issues[] | select(.id == $i)]' "$db" | show ;;
    "POST issues/"*"/dependencies/blocked_by") write --arg n "$n" --argjson i "$id" '.issues[$n].blocked_by = ((.issues[$n].blocked_by // []) + [$i])' ;;
    "PATCH issues/"*) write --arg n "$n" --arg t "$type" '.issues[$n].type = $t' ;;
    "GET issues/comments/"*) jq --argjson i "${p##*/}" '[.comments[][] | select(.id == $i)][0] // error("no comment")' "$db" | show ;;
    "GET issues/"*"/comments") n="${p#issues/}"; jq --arg n "${n%%/*}" '.comments[$n] // []' "$db" | show ;;
    "GET issues/"*) jq -e --arg n "${p#issues/}" '.issues[$n]' "$db" | show || die "HTTP 404" ;;
    "POST issues/"*"/comments") n="${p#issues/}"; n="${n%%/*}"
      write --arg n "$n" --arg b "$body" "$next"' as $id | .me as $me | .comments[$n] += [{id: $id, html_url: "https://github.invalid/issues/\($n)#issuecomment-\($id)", user: {login: $me}, body: $b}]'
      jq --arg n "$n" '.comments[$n][-1]' "$db" | show ;;
    "GET pulls") h="$(sed -nE 's/.*[?&]head=([^&]*).*/\1/p' <<< "$path")"
      jq --arg h "${h#*:}" '[.pulls[]? | select($h == "" or .head.ref == $h)]' "$db" | show ;;
    "GET pulls/"*"/reviews") n="${p#pulls/}"; jq --arg n "${n%%/*}" '.reviews[$n] // []' "$db" | show ;;
    "GET pulls/"*"/comments") n="${p#pulls/}"; jq --arg n "${n%%/*}" '.lines[$n] // []' "$db" | show ;;
    "GET pulls/"*) jq -e --argjson n "${p#pulls/}" '.pulls[] | select(.number == $n)' "$db" | show ;;
    "PATCH pulls/"*) write --argjson n "${p#pulls/}" --arg b "$body" --arg t "$title" '.pulls |= map(if .number == $n then (if $b != "" then .body = $b else . end) | (if $t != "" then .title = $t else . end) else . end)' ;;
    *) die "not simulated: gh $all" ;;
  esac
  exit
fi
case "$group $sub" in
  "issue view") if [ -n "$json" ]; then jq --arg n "$number" '.issues[$n]' "$db" | show
    else jq -r --arg n "$number" '.issues[$n] | "\(.title)\nauthor: \(.user.login)\n--\n\(.body)"' "$db"; fi ;;
  "issue list") jq '[.issues[] | select(.state != "closed" and (has("pull_request") | not))]' "$db" | show ;;
  "pr create") [ -n "$head" ] || head="$(git branch --show-current)"
    write --arg b "$body" --arg t "$title" --arg h "$head" --argjson d "$draft" "$next"' as $id | .me as $me | .repository as $r
      | .pulls += [{number: $id, html_url: "https://github.invalid/pull/\($id)", state: "open", merged_at: null, title: $t, body: $b, draft: $d, user: {login: $me}, head: {ref: $h, repo: {full_name: $r}}}]'
    jq -r '.pulls[-1].html_url' "$db" ;;
  "pr view") jq -r --arg n "$number" '.pulls[] | select((.number | tostring) == $n or .html_url == $n or .head.ref == $n)' "$db" | show ;;
  "pr list") jq '.pulls' "$db" | show ;;
  *) die "not simulated: gh $all" ;;
esac
