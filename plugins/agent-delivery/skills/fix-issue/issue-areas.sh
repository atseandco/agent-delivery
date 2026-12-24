#!/usr/bin/env bash
#
# The code areas that an issue touches and the resources it shares with other issues (issue #19), read and checked
# without a model. It reads files, writes nothing, never reaches GitHub, and picks no order.
#
#   issue-areas.sh check <source>...               each issue names its areas and its resources, in the right form
#   issue-areas.sh conflicts [--json] <source>...  each pair that overlaps, unless one waits for the other
#
# <source> is a breakdown directory of a product's deliver-bp (manifest.json, one body per issue, and graph.json when it
# extends issues that exist), one at most; or a JSON file of issues that exist: the graph that deliver-bp reads, or
#   gh issue list --state open --limit 1000 --json number,title,state,body,blockedBy
# An issue that two sources hold is read from the first. Run it from the product's work tree: its tracked files and
# its profile are read there.
#
# The form: two lines of the section "## Scope" of the body, each once, each on one line:
#   - Code areas (forecast): `src/orders/create.cs`, `src/billing/**`, `src/returns/**` (new)
#   - Shared resources (forecast): migration-number, staging
#   An area is a path from the root, a directory being all it holds, or a glob as profile.sh reads it; "(new)" follows one
#   that does not exist yet, a new directory being written `src/returns/`. A resource is a name of the profile's shared_resources. "none" is written, never left out.
#   It is a forecast, not a permission: it opens no protected path and closes no other file.
#
# check refuses, on a line "check: FAIL <issue>: <reason>": a line that is missing, twice, outside Scope or in another form;
# a path that does not exist, or that exists and is said to be new; an area that covers more than half of the tracked files; a
# resource that the profile does not declare; one that it declares, whose paths an area covers, and that is not named. Without
# shared_resources in the profile, only the form and the areas are checked, and it says so. An issue that exists and has
# neither line was written before them: "unknown", never refused. In an extension, no issue that exists is refused, since a
# breakdown does not edit them.
#
# conflicts names each pair of open issues whose areas can hold a same path, with the number of tracked files in both, or which
# name a same resource. A pair is left out when one waits for the other, directly or through others, as blocked_by says between
# issues. A feature that waits for another holds no pair back: their sub-issues have been started together all the same. A closed
# blocker holds nothing back. An issue whose lines are missing or cannot be read is "unknown", never without conflict. --json:
#   { schema: "issue-areas/1", issues: [ {id, title, areas: [{path, new}], resources: [name]} ],
#     overlaps: [ {a, b, areas: [{a, b, files}], resources: [name]} ], unknown: [ {id, title, reason} ],
#     closed: [id], blockers_not_given: [id] }
#   id is "#<number>", "<owner>/<name>#<number>" for another repository, or the key of an issue not created yet.
#
# Exit: 0 done, an overlap included; 2 usage, or a source that cannot be read; 3 the profile; 8 check refuses.

set -euo pipefail

HERE="$(cd "$(dirname "$(realpath "$0")")" && pwd)"
die() { local code="$1"; shift; echo "issue-areas: $*" >&2; exit "$code"; }
usage() { die 2 "usage: issue-areas.sh check <breakdown | issues.json>... | conflicts [--json] <breakdown | issues.json>..."; }
command -v jq > /dev/null || die 2 "jq is required"

CMD="${1:-}"; JSON=false
case "$CMD" in check) shift ;; conflicts) shift; if [ "${1:-}" = --json ]; then JSON=true; shift; fi ;; *) usage ;; esac
[ $# -gt 0 ] || usage
SOURCES=(); for s in "$@"; do [ -e "$s" ] || die 2 "no such source: $s"; SOURCES+=("$(realpath -- "$s")"); done

TOP="$(git rev-parse --show-toplevel 2> /dev/null)" || die 2 "not inside a git work tree"
cd "$TOP"
bash "$HERE/profile.sh" check > /dev/null || exit 3
PROFILE="${AGENT_PROFILE:-$TOP/.claude/agent-profile.json}"
TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
git -c core.quotePath=false ls-files > "$TMP/tracked"
q() { jq -L "$HERE" "$@" || die 2 "the issues cannot be read"; }

# ---- the issues: one object a line, {id, title, exists, open, body, waits: [id] | null, extended} ----------------------
repo="$(jq -r .repository "$PROFILE")"
IDS='def id: if type == "string" then . elif type == "number" then "#\(.)"
       else ((.repository // (.url // "" | capture("github.com/(?<r>[^/]+/[^/]+)/").r) // $repo) as $r | if $r == $repo then "#\(.number)" else "\($r)#\(.number)" end) end;
     def is_open: (.state // "open" | ascii_downcase) == "open";
     def blockers: [(if type == "object" and has("nodes") then .nodes else . end)[] | select(type != "object" or is_open) | id];
     def given: if has("blocked_by") then .blocked_by else .blockedBy end;
     def existing: {id: id, title, exists: true, open: is_open, body, waits: (given | if . == null then null else blockers end)};'
from_file() { # <file>: issues that exist
  jq -c --arg repo "$repo" "$IDS"'
    (if type == "object" and (.sub_issues | type) == "array" then . elif type == "array" then {sub_issues: .} else error("no issue") end)
    | if all(.sub_issues[]; type == "object" and (.number | type) == "number" and has("body")) then . else error("not an issue") end
    | .sub_issues[] | existing' "$1" 2> /dev/null || die 2 "$1 holds no list of issues, each with its number and its body"
}
from_breakdown() { # <directory>
  local d="$1" m="$1/manifest.json" i n b
  jq -e '(.sub_issues | type) == "array" and all(.sub_issues[]; (.key | type) == "string" and (.body | type) == "string")' "$m" > /dev/null 2>&1 \
    || die 2 "$d is not a breakdown: no manifest.json with its sub-issues, each with a key and a body"
  n="$(jq '.sub_issues | length' "$m")"
  for ((i = 0; i < n; i++)); do
    b="$(jq -r ".sub_issues[$i].body" "$m")"
    case "/$b/" in */../*|//*) die 2 "$b is not a file of the breakdown" ;; esac
    { if [ -f "$d/$b" ]; then jq -Rsc . "$d/$b"; else echo null; fi; } > "$TMP/body"
    jq -c --arg repo "$repo" --argjson i "$i" --slurpfile body "$TMP/body" "$IDS"'
      .sub_issues[$i] | {id: .key, title, exists: false, open: true, body: $body[0], file: .body, waits: (.blocked_by // [] | blockers)}' "$m"
  done
  if jq -e 'has("existing")' "$m" > /dev/null; then
    [ -f "$d/graph.json" ] || die 2 "$d extends issues that exist, and has no graph.json"
    # The extension adds blockers to an issue that exists
    from_file "$d/graph.json" > "$TMP/graph" || exit $?
    jq -c --arg repo "$repo" --slurpfile m "$m" "$IDS"'
      .id as $id | (first($m[0].existing[] | select((.number | id) == $id)) // {}) as $e
        | .extended = true | .waits = ((.waits // []) + ($e.blocked_by // [] | blockers))' "$TMP/graph"
  fi
}
dirs=0
for s in "${SOURCES[@]}"; do
  if [ -d "$s" ]; then dirs=$((dirs + 1)); [ "$dirs" -eq 1 ] || die 2 "one breakdown at most: two may use a same key"; from_breakdown "$s" >> "$TMP/read"
  else from_file "$s" >> "$TMP/read"; fi
done
q -sc 'include "issue-areas"; {issues: (reduce .[] as $x ({seen: {}, out: []}; if .seen[$x.id] then . else .seen[$x.id] = true | .out += [$x] end) | .out
              | map(. + (.body | parsed) + (if .body == null and .file != null then {problems: ["its body \(.file) is not there"]} else {} end) | del(.body)))}' "$TMP/read" > "$TMP/issues"

# ---- the tracked files of each pattern: {<pattern>: {<line of the file>: 1}} --------------------------------------------
jq -r '[.issues[] | select(.problems == []) | .areas[].path] | unique[]' "$TMP/issues" > "$TMP/patterns"
mapfile -t PATTERNS < "$TMP/patterns"
if [ "${#PATTERNS[@]}" -gt 0 ]; then
  mapfile -t REGEXES < <(bash "$HERE/profile.sh" regex "${PATTERNS[@]}")
  for i in "${!PATTERNS[@]}"; do
    re="${REGEXES[$i]}"
    case "${PATTERNS[$i]}" in *\**) ;; *) re="${re%\$}(/.*)?\$" ;; esac
    { printf '%s\t' "${PATTERNS[$i]}"; { grep -nE -- "$re" "$TMP/tracked" || true; } | cut -d: -f1 | paste -sd' ' -; } >> "$TMP/matched"
  done
fi
touch "$TMP/matched"
jq -Rn '[inputs | split("\t") | {key: .[0], value: (.[1] // "" | split(" ") | map({key: ., value: 1}) | from_entries)}] | from_entries' "$TMP/matched" > "$TMP/files"

# The areas that are a directory: {<path>: 1}. One that is not there yet is a file when its last segment has a point
sed -n 's#/[^/]*$##p' "$TMP/tracked" | sort -u | awk '{ p = $0; do { print p } while (sub(/\/[^\/]*$/, "", p)) }' | sort -u > "$TMP/directories"
{ grep -v '\*' "$TMP/patterns" || true; } | while IFS= read -r p; do
  if grep -qxF -- "$p" "$TMP/directories" || { [[ "${p##*/}" != *.* ]] && ! grep -qxF -- "$p" "$TMP/tracked"; }; then printf '%s\n' "$p"; fi
done | jq -Rn '[inputs | {key: ., value: 1}] | from_entries' > "$TMP/dirs"

if [ "$CMD" = check ]; then
  q -r --slurpfile files "$TMP/files" --slurpfile dirs "$TMP/dirs" --slurpfile profile "$PROFILE" --argjson total "$(grep -c . "$TMP/tracked" || true)" '
    include "issue-areas";
    $files[0] as $files | ($profile[0].shared_resources) as $declared
    | def wrong: # the problems of an issue whose form is right
        (.areas[] | (.path as $p | $files[$p] | length) as $n
          | if .new and $n > 0 then "`\(.path)` is said to be new, and exists already"
            elif (.new | not) and $n == 0 then "`\(.path)` does not exist: write \"(new)\" after an area that this work creates"
            elif $n > 1 and $n * 2 > $total then "`\(.path)` covers most of the repository, \($n) of \($total) files: it says nothing"
            else empty end),
        (if $declared == null then empty else . as $i
          | (.resources[] | . as $r | select(any($declared[]; .name == $r) | not) | "\($r) is not a resource that the profile declares: \([$declared[].name] | join(", "))"),
            ($declared[] | . as $d | select(($i.resources | index($d.name)) == null)
              | first($i.areas[].path as $a | ($d.paths // [])[] | select(covers($a; .; $dirs[0])) | "`\($a)` covers a path of the resource \($d.name), `\(.)`, and the issue does not name it")) end);
      (if $declared == null then "check: the profile declares no shared resource (shared_resources): only the form and the areas are checked" else empty end),
      (.issues[] | . as $i
        | if .exists and (.stated | not) then "check: unknown \(.id): it has no line for its areas and its resources"
          else (.problems | if length > 0 then . else [$i | wrong] end) as $w
            | if ($w | length) == 0 then "check: \(.id): \(.areas | length) area(s), \([.areas[].path as $p | $files[$p] | keys_unsorted[]] | unique | length) of \($total) files today, \(.resources | length) resource(s)"
              elif .extended then "check: unknown \(.id): \($w | join("; "))"
              else $w[] | "check: FAIL \($i.id): \(.)" end
          end)' "$TMP/issues" > "$TMP/report"
  cat "$TMP/report"
  if grep -q '^check: FAIL ' "$TMP/report"; then exit 8; fi
  exit 0
fi

q --slurpfile files "$TMP/files" --slurpfile dirs "$TMP/dirs" '
  include "issue-areas";
  $files[0] as $files | [.issues[] | select(.open | not) | .id] as $closed
  | [.issues[] | select(.open)] as $open
  | (reduce $open[] as $i ({}; .[$i.id] = (($i.waits // []) - $closed))) as $waits
  | [$open[] | select(.problems == [])] as $known
  | (reduce $known[] as $i ({}; .[$i.id] = (awaited($waits; $i.id) | map({key: ., value: 1}) | from_entries))) as $awaited
  | { schema: "issue-areas/1",
      issues: [$known[] | {id, title, areas, resources}],
      overlaps: [range(0; $known | length) as $x | range($x + 1; $known | length) as $y | $known[$x] as $a | $known[$y] as $b
        | select($awaited[$a.id][$b.id] or $awaited[$b.id][$a.id] | not)
        | { a: $a.id, b: $b.id,
            areas: [$a.areas[].path as $p | $b.areas[].path as $q | select(meet($p; $q; $dirs[0]))
                    | {a: $p, b: $q, files: ([$files[$p] | keys_unsorted[] | select($files[$q][.])] | length)}],
            resources: ($a.resources - ($a.resources - $b.resources)) }
        | select((.areas | length) + (.resources | length) > 0)],
      unknown: [$open[] | select(.problems != []) | {id, title, reason: (if .exists and (.stated | not) then "it has no line for its areas and its resources" else .problems | join("; ") end)}],
      closed: $closed,
      blockers_not_given: [$open[] | select(.waits == null) | .id] }' "$TMP/issues" > "$TMP/result"
if $JSON; then cat "$TMP/result"; exit 0; fi
jq -r '
  (.overlaps[] | "overlap: \(.a) and \(.b)",
    (.areas[] | "  area: `\(.a)`\(if .a == .b then "" else " and `\(.b)`" end), \(if .files == 0 then "no file yet" elif .files == 1 then "1 file" else "\(.files) files" end)"),
    (.resources[] | "  resource: \(.)")),
  (.unknown[] | "unknown \(.id): \(.reason)"),
  (if (.closed | length) > 0 then "closed, left out: \(.closed | join(", "))" else empty end),
  (if (.blockers_not_given | length) > 0 then "blockers not given: \(.blockers_not_given | join(", ")): one of their pairs may wait in truth" else empty end),
  "conflicts: \(.issues | length) issue(s) compared, \(.overlaps | length) pair(s) overlap\(
    if (.unknown | length) > 0 then "; \(.unknown | length) unknown: nothing is said of their pairs" elif (.overlaps | length) == 0 then ": no overlap" else "" end)"' "$TMP/result"
