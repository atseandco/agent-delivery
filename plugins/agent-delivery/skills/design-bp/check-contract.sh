#!/usr/bin/env bash
# Checks the software contract of a Business Process without a model (issue #19), and writes its trace.
#
#   check-contract.sh <dir> <trace.json>   from the product's work tree, during a run
#   check-contract.sh --read BP-nnn        a contract as it stands, outside a run: writes nothing, and leaves
#                                          out what needs a trace
#
# <dir> holds view.json, which `bp.sh mode` writes: the contract's paths and the technical questions. The
# functions shared with check.sh are in check-common.sh. What existed before is read from origin/main.
#
# What is checked in contract.md:
#   - the header: id BP-nnn-contract, status validated, validated_by, validated_on (today for a new
#     contract, until its pull request is open), applies, written "applies: [A, B]"; every reference of
#     applies present and active; every invariant that process.md or acceptance.md applies is in it;
#   - every scenario of acceptance.md, and every invariant of applies, is alone in the first cell of one
#     table row, once, with a guarantor in the second cell and a proof in the last;
#   - every identifier cited exists: rule, decision and scenario of a process, "AC-nn" for one of this
#     process, invariant, and record of the decisions index, active or not;
#   - numbered sections, "## 1. Title", from 1 without a gap; none that origin/main has is gone, since issues
#     cite them by number; the marks of a client's part are written as a delivery reads them, "Client (word)";
#   - every path of this repository, in backquotes, exists, or the trace says that it is new;
#   - no path of a machine, no task list;
#   - every other file that the request names is there.
# <trace.json>:
#   { "questions": [ {id: "T1", section: "§3" | "§3.1", words: "<exact words of that section>", open: true|absent} ],
#     "new": [ "<path that the contract names and that does not exist yet>" ] }
#   every technical question, once, with the words that answer it, or that name it as an open point.
#
# Not checked, because one product decides it and neither its profile nor this script can read it: the
# titles of the sections, the names of the proof levels and of the clients, whom validated_by names,
# identifiers of the product's own such as those of a process's tasks, and the sections of a file or of a
# decision cited in the text. The reviewers read those.
#
# Prints "check: FAIL <path>:<line>: <reason>" per defect. When there is none, writes <dir>/contract-trace.md,
# <dir>/contract-check.log and <dir>/contract-checked.json, the sha256 of each file checked.
# Exit: 0 clean, 8 a defect, 2 usage or something that cannot be read, 3 the profile.

set -euo pipefail

HERE="$(cd "$(dirname "$(realpath "$0")")" && pwd)"
. "$HERE/check-common.sh"
[ $# -eq 2 ] || die 2 "usage: check-contract.sh <dir> <trace.json> | --read BP-nnn"
READ=""
if [ "$1" = --read ]; then
  READ=1; BP="$2"; [[ "$BP" =~ ^BP-[0-9]{3}$ ]] || die 2 "not a process: $BP"
  check_setup
  shopt -s nullglob; folders=("$DIR/$BP"-*/contract.md); shopt -u nullglob
  [ "${#folders[@]}" -eq 1 ] || die 2 "$BP has ${#folders[@]} contract.md in $DIR, one is expected"
  F="${folders[0]}"; PATHS=("$F")
else
  D="$(realpath -m -- "$1")"; T="$(realpath -m -- "$2")"; V="$D/view.json"
  [ -f "$V" ] || die 2 "no view.json in $D: run bp.sh mode first"
  jq -e 'type == "object" and (.questions | type) == "array" and ((.new // []) | type) == "array"' "$T" > /dev/null 2>&1 || die 2 "$T is not a contract's trace: questions and new are lists"
  jq -e '.contract.id' "$V" > /dev/null || die 2 "no contract is due: bp.sh mode says what is"
  check_setup
  BP="$(jq -r .contract.id "$V")"; F="$(jq -r .contract.path "$V")"
  mapfile -t PATHS < <(jq -r '.contract.paths[]' "$V")
  rm -f -- "$D/contract-checked.json" "$D/contract-trace.md" "$D/contract-check.log"
fi
P="${BP//-/}"; PROC="$(dirname "$F")/process.md"; ACC="$(dirname "$F")/acceptance.md"
for f in "$PROC" "$ACC"; do [ -f "$f" ] || die 2 "no $f"; done
for f in "${PATHS[@]}"; do [ -f "$f" ] || fail "$f" 1 "the request names it, and it does not exist"; done
if [ -s "$LOG" ]; then cat "$LOG"; exit 8; fi
at_base "$F" > "$TMP/base"

# ---- the header ----------------------------------------------------------------------------------
for k in id status validated_by validated_on applies; do
  got="$(front "$F" "$k")"
  if [ -z "$got" ]; then fail "$F" 1 "the header has no $k"; continue; fi
  n="${got%%$'\t'*}"; v="${got#*$'\t'}"
  case "$k" in
    id) [ "$v" = "$BP-contract" ] || fail "$F" "$n" "id is $v, expected $BP-contract" ;;
    status) [ "$v" = validated ] || fail "$F" "$n" "status is $v, expected validated" ;;
    validated_by) [ -n "$v" ] || fail "$F" "$n" "validated_by names nobody" ;;
    validated_on)
      if ! [[ "$v" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}$ ]]; then fail "$F" "$n" "validated_on is not a date: $v"
      elif [ -z "$READ" ] && [ ! -s "$TMP/base" ] && [ "$(jq -r '.contract.pull.state // ""' "$V")" != open ] && [ "$v" != "$TODAY" ]; then fail "$F" "$n" "validated_on is $v, expected $TODAY, the day of the pull request"; fi ;;
    applies) sed -n "${n}p" "$F" | grep -qE '^applies: \[.*\][[:space:]]*$' || fail "$F" "$n" "applies is not written \"applies: [A, B]\" on one line" ;;
  esac
done
applied "$F"
applies_of "$F" | grep -E '^INV-' | sort -u > "$TMP/invariants" || true
n="$(front "$F" applies | cut -f1)"
while IFS= read -r id; do fail "$F" "${n:-1}" "$id is applied by the business documents, and not by the contract"
done < <( { applies_of "$PROC"; applies_of "$ACC"; } | grep -E '^INV-' | sort -u | comm -23 - "$TMP/invariants" || true)

# ---- the guarantors --------------------------------------------------------------------------------
defs "$SCEN_RE" < "$ACC" | cut -f2 > "$TMP/scenarios"
[ -s "$TMP/scenarios" ] || fail "$ACC" 1 "no scenario"
# "<line>\t<cells>\t<first>\t<second>\t<last>" of each table row; "\|" is not a cell's end
awk '/^\|/ { row = $0; gsub(/\\\|/, "\001", row); gsub(/\t/, " ", row); sub(/\|[ \r]*$/, "", row); n = split(substr(row, 2), c, "|")
  for (i = 1; i <= n; i++) gsub(/^[ ]+|[ ]+$/, "", c[i]); print NR "\t" n "\t" c[1] "\t" c[2] "\t" (n > 2 ? c[n] : "") }' "$F" > "$TMP/rows"
hollow() { grep -qixE '[-–—?.[:space:]]*|tbd|todo|to be (defined|confirmed|decided)' <<< "$1"; }
while IFS= read -r id; do
  rows="$(ID="$id" awk -F'\t' '$3 == ENVIRON["ID"]' "$TMP/rows")"
  if [ -z "$rows" ]; then
    n="$(ID="$id" awk -F'\t' '{ i = index($3, ENVIRON["ID"]) } i && substr($3, i + length(ENVIRON["ID"]), 1) !~ /[0-9]/ { print $1; exit }' "$TMP/rows")"
    if [ -n "$n" ]; then fail "$F" "$n" "$id is not alone in its cell: a delivery does not read this row"
    else fail "$F" 1 "$id has no guarantor: no table row begins with it"; fi
    continue
  fi
  first=1
  while IFS=$'\t' read -r n cells _ who proof; do
    [ -n "$first" ] || { fail "$F" "$n" "$id has a guarantor already: one row each"; continue; }
    first=""
    ! hollow "$who" || fail "$F" "$n" "$id has no guarantor in its row"
    ! hollow "$proof" || fail "$F" "$n" "$id has no proof in its row"
  done < <(sed 's/\t\t/\t \t/g; s/\t$/\t /' <<< "$rows")
done < <(cat "$TMP/scenarios" "$TMP/invariants")
while IFS=: read -r n _; do fail "$F" "$n" "a client's mark that a delivery does not read: write \"Client (name)\""
done < <(grep -nE '^\|' "$F" | grep -E '\b[Cc]lient ?\(' | sed -E 's/Client \([a-z]+\)//g' | grep -E '\b[Cc]lient ?\(' || true)

# ---- what it cites -----------------------------------------------------------------------------------
cited "$F"
while IFS=: read -r n id; do
  grep -qxF -- "$P-$id" "$TMP/scenarios" || fail "$F" "$n" "$id is cited, and $P-$id is no scenario"
done < <(grep -noE '(^|[^A-Za-z0-9_-])AC-[0-9]+' "$F" | sed -E 's/^([0-9]+):[^A]*AC-/\1:AC-/' | sort -u || true)
# The records that the index lists, and every citation that begins as one of them does
awk -F'|' '/^[|]/ { c = $2; gsub(/[`* \t]/, "", c); sub(/^\[/, "", c); sub(/\].*$/, "", c); if (c ~ /^[A-Z]+(-[A-Z]+)*-[0-9]+$/) print c }' "$INDEX" | sort -u > "$TMP/records"
families="$(sed 's/-.*//' "$TMP/records" | sort -u | paste -sd'|' -)"
if [ -n "$families" ]; then
  while IFS=: read -r n id; do grep -qxF -- "$id" "$TMP/records" || fail "$F" "$n" "$id is cited, and $INDEX has no such record"
  done < <(grep -noE "(^|[^A-Za-z0-9_-])($families)(-[A-Z]+)*-[0-9]+" "$F" | sed -E 's/^([0-9]+):[^A-Z]*/\1:/' | sort -u || true)
fi

# ---- the sections -----------------------------------------------------------------------------------
grep -nE '^## [0-9]+\.' "$F" > "$TMP/numbered" || true
[ -s "$TMP/numbered" ] || fail "$F" 1 "no numbered section, \"## 1. Title\""
want=1
while IFS=: read -r n h; do
  h="${h#\#\# }"; h="${h%%.*}"
  [ "$h" -eq "$want" ] || fail "$F" "$n" "section $h, expected $want: they are numbered from 1, once each, without a gap"
  want=$((h + 1))
done < "$TMP/numbered"
while IFS=: read -r n _; do fail "$F" "$n" "a numbered section that deliver-bp does not read: write \"## 4. Title\""; done < <(grep -nE '^##[[:space:]]*§?[0-9]' "$F" | grep -vE '^[0-9]+:## [0-9]+\. ' || true)
while IFS= read -r h; do grep -qE "^[0-9]+:## $h\." "$TMP/numbered" || fail "$F" 1 "§$h of the contract on origin/main is gone: issues cite its sections by number"
done < <(grep -oE '^## [0-9]+\.' "$TMP/base" | grep -oE '[0-9]+' || true)

# ---- the paths ----------------------------------------------------------------------------------------
new() { [ -z "$READ" ] && jq -e --arg p "${1%/}" 'any(.new // [] | .[]; rtrimstr("/") == $p)' "$T" > /dev/null; }
while IFS=: read -r n p; do
  p="${p//\`/}"; [ -e "${p%%/*}" ] || continue   # not a path from the root of the repository
  [ -e "$p" ] || new "$p" || fail "$F" "$n" "$p does not exist$([ -n "$READ" ] || echo ", and the trace does not say that it is new")"
done < <(grep -noE '`[A-Za-z0-9._-]+(/[A-Za-z0-9._-]+)+/?`' "$F" | sort -u || true)
while IFS=: read -r n _; do fail "$F" "$n" "a path of a machine"; done < <(R="$REPO" awk '
  index($0, ENVIRON["R"]) || /(^|[^A-Za-z0-9_.~\/-])\/(home|Users|root|tmp|mnt\/[a-z])\// || /(^|[^A-Za-z])[A-Z]:\\/ { print NR ":" }' "$F")
while IFS=: read -r n _; do fail "$F" "$n" "a task list: a contract holds no plan"; done < <(grep -nE '^[[:space:]]*[-*+] \[[ xX]\] ' "$F" || true)

# ---- the technical questions ---------------------------------------------------------------------------
t() { jq -r "$@" "$T"; }
squeeze() { tr -s '[:space:]' ' ' | sed 's/^ //; s/ $//'; }
section_text() { # <§n or §n.m>: its lines, up to the next heading of its level or above; 1 when there is none
  S_="${1#§}" awk 'BEGIN { s = ENVIRON["S_"]; level = s ~ /[.]/ ? 3 : 2; h = level == 3 ? "### " s " " : "## " s ". " }
    /^```/ { code = !code } !code && index($0, h) == 1 { on = 1; found = 1; print; next }
    !code && on && /^#+ / { match($0, /^#+/); if (RLENGTH <= level) on = 0 } on { print } END { exit !found }' "$F"; }
if [ -z "$READ" ]; then
  while IFS=$'\t' read -r id text; do
    e="$(t -c --arg id "$id" '[.questions[] | select(.id == $id)] | if length == 1 then .[0] else empty end')"
    if [ -z "$e" ]; then fail trace 1 "$id ($text) is not in the trace, once: it has its answer in the contract, or is an open point there"; continue; fi
    s="$(jq -r '.section // ""' <<< "$e")"; words="$(jq -r '.words // ""' <<< "$e" | squeeze)"
    if ! [[ "$s" =~ ^§[0-9]+(\.[0-9]+)?$ ]] || ! section_text "$s" > "$TMP/section"; then fail trace 1 "$id: the contract has no section $s"; continue; fi
    [ -n "$words" ] || { fail trace 1 "$id: the trace does not give the words of $s that settle it"; continue; }
    squeeze < "$TMP/section" | grep -qF -- "$words" || fail trace 1 "$id: $s does not hold these words: $words"
  done < <(jq -r '.contract.technical[] | "\(.id)\t\(.text | gsub("[[:space:]]+"; " "))"' "$V")
  while IFS= read -r id; do fail trace 1 "$id is in the trace, and is no technical question of this contract"
  done < <(t --slurpfile v "$V" '([.questions[].id] | unique) - [$v[0].contract.technical[].id] | .[]')
  while IFS= read -r p; do
    ! git cat-file -e "$BASE:${p%/}" 2> /dev/null || fail trace 1 "$p is said to be new, and origin/main has it"
    grep -qF -- "$p" "$F" || fail trace 1 "$p is said to be new, and the contract does not name it"
  done < <(t '.new // [] | .[]')
fi

if [ -s "$LOG" ]; then cat "$LOG"; echo "check: $(grep -c . "$LOG") defect(s)"; fi
if [ -n "$READ" ]; then
  [ -s "$LOG" ] || echo "check: clean, $F"
  echo "check: read as it stands: the technical questions, and what it says to be new, need a run's trace, and are left out"
  [ ! -s "$LOG" ] || exit 8
  exit 0
fi
[ ! -s "$LOG" ] || exit 8

# ---- what a clean check leaves -----------------------------------------------------------------
sha256sum -- "${PATHS[@]}" | jq -Rn '{files: ([inputs | capture("^(?<value>[0-9a-f]+)  (?<key>.*)$")] | from_entries)}' > "$D/contract-checked.json"
jq -r --slurpfile v "$V" --slurpfile c "$D/contract-checked.json" '
  def one: tostring | gsub("[[:space:]]+"; " ") | gsub("\\|"; "\\|");
  $v[0].contract as $k | "BP contract trace: \($k.id)", "",
  "Where the contract settles each technical question. It belongs to the files whose sha256 end this comment.", "",
  "| Question | Where | In these words |", "| --- | --- | --- |",
  (if ($k.technical | length) == 0 then "| None | | |" else empty end),
  (.questions[] | .id as $q | "| \($q). \(first($k.technical[] | select(.id == $q)) | .text | one) | \(.section)\(if .open then ", an open point" else "" end) | \(.words | one) |"),
  "", "New, not in the repository yet: \(.new // [] | if length == 0 then "nothing" else map("`\(.)`") | join(", ") end).",
  "", "## Files", "", ($c[0].files | to_entries[] | "- `\(.key)`: sha256 `\(.value)`"),
  "", "<!-- design-bp: \($c[0] | tojson | gsub(">"; "\\u003e")) -->"' "$T" > "$D/contract-trace.md"
{ echo "check: clean, $F: $(grep -c . "$TMP/scenarios") scenario(s) and $(grep -c . "$TMP/invariants" || true) invariant(s) with a guarantor and a proof, $(grep -c . "$TMP/numbered") numbered section(s), $(jq '.contract.technical | length' "$V") technical question(s)"
  for f in "${PATHS[@]}"; do echo "check: $f"; done
  echo "check: not checked, for the reviewers: titles of the sections, names of the proof levels and of the clients, whom validated_by names, the product's own task identifiers, the sections cited in the text"; } | tee "$D/contract-check.log"
