#!/usr/bin/env bash
# Checks the business documents of a Business Process without a model (issue #12), and writes their
# trace.
#
#   check.sh <dir> <trace.json>       from the product's work tree
#
# <dir> holds view.json, which `bp.sh mode` writes: the process, its paths, the situations and the
# answers. The product's profile gives the directories, the decisions index, the maintainer and the
# forbidden terms (business_process). The documents are read from the work tree; what existed before,
# from origin/main as last fetched.
#
# What is checked in process.md, acceptance.md and each domain file named in the paths:
#   - the header: id, status validated, validated_by the maintainer, validated_on (today, until a
#     pull request is open), applies; title too in process.md;
#   - the identifiers, BPnnn-R<n> and BPnnn-D<n> in process.md, BPnnn-AC-<nn> in acceptance.md,
#     INV-<CONTEXT>-<nn> in a domain file: well formed, defined once, defined when they are cited,
#     and never one that an earlier version removed;
#   - Given, When and Then in every scenario;
#   - every reference of `applies` present and active: a row of the decisions index whose status
#     begins with "accepted" or "active", an invariant or a process defined here, or
#     <file>#<section>;
#   - no forbidden term, front matter excepted.
# <trace.json>:
#   { "rules": [ {id, sources: [...], scenarios: [id], not_covered: reason | null} ],
#     "answers": [ {id, rules: [id], scenarios: [id], why_none: reason | null} ],
#     "situations": [ {id, scenarios: [id], out: reason | null} ],
#     "scenarios": [ {id, adds: <the behaviour or the risk that no other one covers>} ] }
#   every rule of process.md, and every invariant the change adds or changes, with its sources and
#   its scenarios or why it has none; every answered question with what carries it; every situation
#   with its scenarios or why it is out; every scenario with what it adds; a proposed choice that the
#   maintainer changed is traced like an answer. A source is "Q<n>", answered; "P<n>", a proposed choice; "<path>#<heading or
#   identifier>", active on origin/main; "issue: \"<words>\"", words of the issue's body when the
#   maintainer wrote it, or of the issue that the split of a feature opened it from (issue #21), when he wrote
#   that one; or "comment: \"<words>\"", words of one comment of the maintainer on the
#   issue, after the first decision file, quoted lines excluded. A rule may be its own source only when its text has not changed.
#
# Prints "check: FAIL <path>:<line>: <reason>" per defect. When there is none, writes <dir>/trace.md,
# <dir>/check.log and <dir>/checked.json, the sha256 of each document checked.
# Exit: 0 clean, 8 a defect, 2 usage or something that cannot be read, 3 the profile.

set -euo pipefail

HERE="$(cd "$(dirname "$(realpath "$0")")" && pwd)"
PROFILE_SH="$HERE/../fix-issue/profile.sh"
die() { echo "check: $2" >&2; exit "$1"; }
[ $# -eq 2 ] || die 2 "usage: check.sh <dir> <trace.json>"
D="$(realpath -m -- "$1")"; T="$(realpath -m -- "$2")"; V="$D/view.json"
[ -f "$V" ] || die 2 "no view.json in $D: run bp.sh mode first"
jq -e 'type == "object" and all(.rules, .answers, .situations, .scenarios // []; type == "array")' "$T" > /dev/null 2>&1 || die 2 "$T is not a trace: rules, answers and situations are lists"
jq -e '.bp.id' "$V" > /dev/null || die 2 "no decision file is posted: there is nothing to check the documents against"
REPO="$(git rev-parse --show-toplevel 2> /dev/null)" || die 2 "not inside a git work tree"
cd "$REPO"
get() { "$PROFILE_SH" get "$1"; }
CONF="$(get business_process)" || die 3 "the profile has no business_process key"
INDEX="$(get decisions_index)"; MAINT="$(get logins.maintainer)"
DIR="$(jq -r '.directory | rtrimstr("/")' <<< "$CONF")"; DOMAIN="$(jq -r '.domain | rtrimstr("/")' <<< "$CONF")"
BASE=refs/remotes/origin/main
git rev-parse -q --verify "$BASE" > /dev/null || die 2 "no origin/main: fetch it first"
[ "$(git rev-parse --is-shallow-repository)" = false ] || die 2 "a shallow clone does not show which identifiers existed: run git fetch --unshallow"
TODAY="${BP_TODAY:-$(date +%F)}"   # BP_TODAY, for tests

rm -f -- "$D/checked.json" "$D/trace.md" "$D/check.log"
LOG="$(mktemp)"; TMP="$(mktemp -d)"; trap 'rm -rf "$LOG" "$TMP"' EXIT
fail() { echo "check: FAIL $1:$2: $3" >> "$LOG"; }   # <path> <line> <reason>
BP="$(jq -r .bp.id "$V")"; P="${BP//-/}"             # BP-003, BP003
mapfile -t PATHS < <(jq -r '.bp.paths[]' "$V")
PROC=""; ACC=""; DOMS=()
for f in "${PATHS[@]}"; do case "$f" in */process.md) PROC="$f" ;; */acceptance.md) ACC="$f" ;; *) DOMS+=("$f") ;; esac; done
for f in "${PATHS[@]}"; do [ -f "$f" ] || fail "$f" 1 "the decision file names it, and it does not exist"; done
if [ -s "$LOG" ]; then cat "$LOG"; exit 8; fi
shopt -s nullglob; folders=("$DIR/$BP"-*/); shopt -u nullglob
[ "${#folders[@]}" -eq 1 ] || fail "$PROC" 1 "$BP has ${#folders[@]} folders in $DIR, one is expected"

# ---- the headers -------------------------------------------------------------------------------
# front <file> <key>: "<line>\t<value>" of a key of the front matter
front() { awk -v k="$2" 'NR == 1 && $0 != "---" { exit } NR > 1 && $0 == "---" { exit }
  NR > 1 && index($0, k ":") == 1 { v = substr($0, length(k) + 2); gsub(/^[ \t]+|[ \t\r]+$/, "", v); print NR "\t" v; exit }' "$1"; }
header() { # <file> <expected id, or empty>
  local f="$1" k got n v
  for k in id status validated_by validated_on applies; do
    got="$(front "$f" "$k")"
    if [ -z "$got" ]; then fail "$f" 1 "the header has no $k"; continue; fi
    n="${got%%$'\t'*}"; v="${got#*$'\t'}"
    case "$k" in
      id) [ -z "$2" ] || [ "$v" = "$2" ] || fail "$f" "$n" "id is $v, expected $2" ;;
      status) [ "$v" = validated ] || fail "$f" "$n" "status is $v, expected validated: the merge is the validation" ;;
      validated_by) [ "$v" = "$MAINT" ] || fail "$f" "$n" "validated_by is $v, expected $MAINT, the maintainer" ;;
      validated_on)
        if ! [[ "$v" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}$ ]]; then fail "$f" "$n" "validated_on is not a date: $v"
        elif [ "$(jq -r '.pull.state // ""' "$V")" != open ] && [ "$v" != "$TODAY" ]; then fail "$f" "$n" "validated_on is $v, expected $TODAY, the day of the pull request"; fi ;;
      applies) [[ "$v" =~ ^\[.*\]$ ]] || fail "$f" "$n" "applies is not a list on one line: [A, B]" ;;
    esac
  done
}
header "$PROC" "$BP"; header "$ACC" "$BP-acceptance"
[ -n "$(front "$PROC" title)" ] || fail "$PROC" 1 "the header has no title"
for f in "${DOMS[@]}"; do header "$f" ""; done

# ---- the identifiers ---------------------------------------------------------------------------
# defs <kind>: "<line>\t<identifier>" for each one that stdin defines
RULE_RE='^[-*] \*\*(BP[0-9]{3}-[RD][1-9][0-9]*)( — [^*]+)?\*\*'
SCEN_RE='^\*\*(BP[0-9]{3}-AC-[0-9]{2,}) — .+\*\*[[:space:]]*$'
INV_RE='^[-*] \*\*(INV-[A-Z]+-[0-9]{2,})( — [^*]+)?\*\*'
defs() { local re="$1" l n=0
  while IFS= read -r l || [ -n "$l" ]; do n=$((n + 1)); [[ "$l" =~ $re ]] && printf '%s\t%s\n' "$n" "${BASH_REMATCH[1]}"; done; true; }
# The text a rule or an invariant holds, up to the next blank line or list item
text_of() { awk -v id="$1" '!on && index($0, "**" id) && $0 ~ ("^[-*] [*][*]" id "([*]| )") { on = 1; print; next }
  on && (/^[[:space:]]*$/ || /^[-*#|]/) { exit } on' ; }
at_base() { git show "$BASE:$1" 2> /dev/null || true; }

identifiers() { # <file> <regex> <prefix of its identifiers, or empty> <what one looks like>
  local f="$1" re="$2" prefix="$3" like="$4" n id now was gone c
  defs "$re" < "$f" > "$TMP/defs"
  while IFS=$'\t' read -r n id; do
    [ -z "$prefix" ] || [[ "$id" == "$prefix"* ]] || fail "$f" "$n" "$id does not belong to $BP"
  done < "$TMP/defs"
  while IFS=$'\t' read -r n id; do fail "$f" "$n" "$id is defined twice"; done < <(awk -F'\t' 'seen[$2]++' "$TMP/defs")
  while IFS=: read -r n _; do
    grep -q "^$n"$'\t' "$TMP/defs" || fail "$f" "$n" "malformed identifier, expected $like"
  done < <(grep -nE "$5" "$f" || true)
  # One that an earlier version of the file defined, and that origin/main no longer does, is not free.
  cut -f2 "$TMP/defs" | sort -u > "$TMP/now"; at_base "$f" | defs "$re" | cut -f2 | sort -u > "$TMP/was"
  comm -23 "$TMP/now" "$TMP/was" > "$TMP/new"
  if [ -s "$TMP/new" ]; then
    for c in $(git log --format=%H "$BASE" -- "$f"); do git show "$c:$f" 2> /dev/null | defs "$re" | cut -f2; done | sort -u > "$TMP/ever"
    while IFS= read -r id; do
      n="$(awk -F'\t' -v id="$id" '$2 == id { print $1; exit }' "$TMP/defs")"
      fail "$f" "$n" "$id is reused: an earlier version defined it, and an identifier is never used again"
    done < <(comm -12 "$TMP/new" "$TMP/ever")
  fi
}
identifiers "$PROC" "$RULE_RE" "$P-" "- **$P-R1** or - **$P-D1 — title**" '^[-*] \*\*BP'
defs "$RULE_RE" < "$PROC" > "$TMP/rules"
identifiers "$ACC" "$SCEN_RE" "$P-" "**$P-AC-01 — title**" '^(\*\*BP|#+ BP[0-9])'
defs "$SCEN_RE" < "$ACC" > "$TMP/scenarios"
: > "$TMP/invariants"   # those the change adds or changes: "<file>\t<line>\t<identifier>"
for f in "${DOMS[@]}"; do
  identifiers "$f" "$INV_RE" "" "- **INV-CONTEXT-01**" '^[-*] \*\*INV'
  while IFS=$'\t' read -r n id; do
    [ "$(text_of "$id" < "$f")" = "$(at_base "$f" | text_of "$id")" ] || printf '%s\t%s\t%s\n' "$f" "$n" "$id" >> "$TMP/invariants"
  done < <(defs "$INV_RE" < "$f")
done

# Every identifier cited is defined: this process's in its documents, another's in its own.
cited() { # <file>
  local f="$1" n id bp where
  while IFS=: read -r n id; do
    case "$id" in
      INV-*) grep -rqsF -- "**$id" "$DOMAIN" || fail "$f" "$n" "$id is cited, and no domain file defines it" ;;
      *) bp="${id%%-*}"
         if [ "$bp" = "$P" ]; then where="$PROC $ACC"
         else where="$(compgen -G "$DIR/BP-${bp#BP}-*/*.md" || true)"; [ -n "$where" ] || { fail "$f" "$n" "$id is cited, and BP-${bp#BP} has no document"; continue; }; fi
         # shellcheck disable=SC2086
         grep -qE -- "\*\*$id([^0-9]|$)" $where || fail "$f" "$n" "$id is cited, and is not defined" ;;
    esac
  done < <(grep -noE 'BP[0-9]{3}-([RD][0-9]+|AC-[0-9]+)|INV-[A-Z]+-[0-9]+' "$f" | sort -u -t: -k2,2 | sort -n || true)
}
for f in "${PATHS[@]}"; do cited "$f"; done

# ---- the scenarios -------------------------------------------------------------------------------
while IFS=$'\t' read -r n why; do fail "$ACC" "$n" "$why"; done < <(awk -v re='^[*][*]BP[0-9][0-9][0-9]-AC-[0-9]' '
  function close_() { if (at && !(g && w && t)) { m = ""; if (!g) m = "Given"; if (!w) m = m (m ? ", " : "") "When"; if (!t) m = m (m ? ", " : "") "Then"; print at "\t" id " has no " m }; at = 0 }
  /^```/ { code = !code } code { next }
  $0 ~ re { close_(); at = NR; id = $1; gsub(/[*]/, "", id); g = w = t = 0; next }
  /^#/ { close_(); next }
  /^[*][*].*[*][*][[:space:]]*$/ { close_(); bold = NR; next }
  /^[-*] ([*][*])?Given[^A-Za-z]/ { if (!at && bold) { print bold "\ta scenario without an identifier"; bold = 0 } else if (!at && !lost[NR - 1]) print NR "\ta scenario without an identifier"; g = 1 }
  /^[-*] ([*][*])?When[^A-Za-z]/ { w = 1 }
  /^[-*] ([*][*])?Then[^A-Za-z]/ { t = 1 }
  { if (!at && /^[-* ]/) lost[NR] = 1 }
  END { close_() }' "$ACC")
[ -s "$TMP/scenarios" ] || fail "$ACC" 1 "no scenario"

# ---- the references ------------------------------------------------------------------------------
# index_status <reference>: the last cell of its row in the decisions index, empty when it has none
index_status() { awk -F'|' -v ref="$1" '/^[|]/ { c = $2; gsub(/[`* \t]/, "", c); sub(/^\[/, "", c); sub(/\].*$/, "", c)
  if (c == ref) { v = $(NF - 1); gsub(/^[ \t*`]+|[ \t]+$/, "", v); print v; exit } }' "$INDEX"; }
active() { [[ "${1,,}" =~ ^(accepted|active)([^a-z]|$) ]]; }
slugs() { grep -E '^#{1,6} ' | sed -E 's/^#+ +//; s/[[:space:]]+$//' | tr '[:upper:]' '[:lower:]' | sed -E 's/[^[:alnum:] _-]//g; s/ /-/g'; }
# holds_section <section>: is it a heading of stdin, by its text or its anchor, or an identifier it defines?
holds_section() { local s="$1" text; text="$(cat)"
  grep -qxF -- "${s,,}" < <(slugs <<< "$text") || grep -E '^#{1,6} ' <<< "$text" | sed -E 's/^#+ +//; s/[[:space:]]+$//' | grep -qxF -- "$s" \
    || grep -qE -- "^([-*] )?(#+ )?\*\*$(sed 's/[][\.*^$()+?{|]/\\&/g' <<< "$s")([^0-9A-Za-z]|$)" <<< "$text"; }
reference() { # <file> <line> <reference>
  local f="$1" n="$2" r="$3" s file hits
  s="$(index_status "$r")"
  if [ -n "$s" ]; then active "$s" || fail "$f" "$n" "$r is not active in $INDEX: $s"; return; fi
  case "$r" in
    INV-*) grep -rqsE -- "^[-*] \*\*$r([^0-9]|$)" "$DOMAIN" || fail "$f" "$n" "$r is defined in no file of $DOMAIN" ;;
    BP-[0-9][0-9][0-9])
      [ "$r" = "$BP" ] || { file="$(compgen -G "$DIR/$r-*/process.md" | head -1 || true)"
        [ -n "$file" ] && [[ "$(front "$file" status)" == *$'\tvalidated' ]] || fail "$f" "$n" "$r has no validated process.md"; } ;;
    *.md\#*)
      file="${r%%#*}"
      mapfile -t hits < <(if [[ "$file" == */* ]]; then git ls-files -- "$file"; else git ls-files | grep -E "(^|/)${file//./\\.}$" || true; fi)
      if [ "${#hits[@]}" -ne 1 ]; then fail "$f" "$n" "$r: ${#hits[@]} files are named $file"
      else holds_section "${r#*#}" < "${hits[0]}" || fail "$f" "$n" "$r: no such section in ${hits[0]}"; fi ;;
    *) fail "$f" "$n" "$r is neither in $INDEX, nor an invariant, a process or a <file>.md#<section>" ;;
  esac
}
for f in "${PATHS[@]}"; do
  got="$(front "$f" applies)"; [ -n "$got" ] || continue
  while IFS= read -r r; do [ -z "$r" ] || reference "$f" "${got%%$'\t'*}" "$r"; done < <(sed 's/^[^[]*\[//; s/\][^]]*$//' <<< "${got#*$'\t'}" | tr ',' '\n' | sed 's/^[ "]*//; s/[ "]*$//')
done

# ---- the forbidden terms -------------------------------------------------------------------------
while IFS= read -r term; do
  [ -n "$term" ] || continue
  for f in "${PATHS[@]}"; do
    while IFS= read -r n; do fail "$f" "$n" "forbidden term: $term"; done < <(TERM_="$term" awk '
      BEGIN { t = tolower(ENVIRON["TERM_"]) } NR == 1 && $0 == "---" { fm = 1; next } fm { if ($0 == "---") fm = 0; next }
      { s = " " tolower($0) " "; from = 1
        while ((i = index(substr(s, from), t)) > 0) { i += from - 1
          if (substr(s, i - 1, 1) !~ /[a-z0-9_]/ && substr(s, i + length(t), 1) !~ /[a-z0-9_]/) { print NR; break }
          from = i + 1 } }' "$f")
  done
done < <(jq -r '.forbidden_terms[]' <<< "$CONF")

# ---- the trace -----------------------------------------------------------------------------------
t() { jq -r "$@" "$T"; }
answered() { jq -e --arg q "$1" '.answers[$q] | . != null and (has("reason") | not)' "$V" > /dev/null; }
line_of() { awk -F'\t' -v id="$1" '$2 == id { print $1; exit }' "$2"; }
source_ok() { # <file> <line> <identifier> <source>
  local f="$1" n="$2" id="$3" s="$4" path sec words status base r
  case "$s" in
    Q[0-9]*) answered "$s" || fail "$f" "$n" "$id: its source $s is not an answered question" ;;
    P[0-9]*) jq -e --arg p "$s" 'any(.proposed // [] | .[]; .id == $p and (.change.reason? | not))' "$V" > /dev/null || fail "$f" "$n" "$id: its source $s is not a proposed choice, or waits for the maintainer's answer" ;;
    issue:*)
      words="${s#issue:}"; words="$(sed -E 's/^[ "]+//; s/[ "]+$//' <<< "$words")"
      if ! jq -e '.issue.trusted or .parent.trusted?' "$V" > /dev/null; then fail "$f" "$n" "$id: the maintainer did not write the issue, so its words are not a source"
      elif [ -z "$words" ] || ! W_="$words" jq -e 'def one: gsub("[[:space:]]+"; " "); any((.issue, (.parent // {})) | select(.trusted) | .body; one | contains(env.W_ | one))' "$V" > /dev/null; then
        fail "$f" "$n" "$id: the maintainer's issue does not hold these words: $words"; fi ;;
    comment:*)
      words="${s#comment:}"; words="$(sed -E 's/^[ "]+//; s/[ "]+$//' <<< "$words")"
      if [ -z "$words" ] || ! W_="$words" jq -e 'def one: gsub("[[:space:]]+"; " "); any(.words // [] | .[]; .text | one | contains(env.W_ | one))' "$V" > /dev/null; then
        fail "$f" "$n" "$id: no comment of the maintainer on the issue, after the first decision file, holds these words: $words"; fi ;;
    *\#*)
      path="${s%%#*}"; sec="${s#*#}"; at_base "$path" > "$TMP/source"
      if ! git cat-file -e "$BASE:$path" 2> /dev/null; then fail "$f" "$n" "$id: its source $path does not exist on origin/main"; return; fi
      holds_section "$sec" < "$TMP/source" || { fail "$f" "$n" "$id: no such section or identifier: $s"; return; }
      status="$(front "$TMP/source" status)"; status="${status#*$'\t'}"
      [ -z "$status" ] || [ "$status" = validated ] || active "$status" || fail "$f" "$n" "$id: its source $path is not active: $status"
      base="$(basename "$path" .md)"
      # The file of a decision begins with its identifier. The longest that fits is its row: an index
      # also holds headers and prefixes, which begin the same name.
      r="$(awk -F'|' -v base="$base" '/^[|]/ { c = $2; gsub(/[`* \t]/, "", c); sub(/^\[/, "", c); sub(/\].*$/, "", c)
        if (c != "" && (base == c || index(base, c "-") == 1) && length(c) > length(best)) best = c } END { print best }' "$INDEX")"
      if [ -n "$r" ]; then status="$(index_status "$r")"; active "$status" || fail "$f" "$n" "$id: its source $r is not active: $status"; fi
      if [ "$path" = "$f" ] && [ "$sec" = "$id" ] && [ "$(text_of "$id" < "$f")" != "$(text_of "$id" < "$TMP/source")" ]; then
        fail "$f" "$n" "$id changed: its former text is not the source of the new one"; fi ;;
    *) fail "$f" "$n" "$id: \"$s\" is not a source: Q<n>, P<n>, <path>#<section>, issue: \"<words>\" or comment: \"<words>\"" ;;
  esac
}
scenarios_ok() { # <where> <line> <identifier> <jq list of scenarios>
  local s
  while IFS= read -r s; do [ -z "$s" ] || [ -n "$(line_of "$s" "$TMP/scenarios")" ] || fail "$1" "$2" "$3: no scenario $s"; done <<< "$4"
}
traced() { # <file> <line> <identifier>
  local f="$1" n="$2" id="$3" e s
  e="$(t -c --arg id "$id" '[.rules[] | select(.id == $id)] | if length == 1 then .[0] else empty end')"
  if [ -z "$e" ]; then fail "$f" "$n" "$id is not in the trace, once"; return; fi
  [ "$(jq '.sources // [] | length' <<< "$e")" -gt 0 ] || fail "$f" "$n" "$id has no source in the trace"
  while IFS= read -r s; do [ -z "$s" ] || source_ok "$f" "$n" "$id" "$s"; done < <(jq -r '.sources // [] | .[]' <<< "$e")
  jq -e '(.scenarios // [] | length) > 0 or (.not_covered // "" | test("[^[:space:]]"))' <<< "$e" > /dev/null \
    || fail "$f" "$n" "$id is covered by no scenario, and the trace does not say why"
  scenarios_ok "$f" "$n" "$id" "$(jq -r '.scenarios // [] | .[]' <<< "$e")"
}
while IFS=$'\t' read -r n id; do traced "$PROC" "$n" "$id"; done < "$TMP/rules"
while IFS=$'\t' read -r f n id; do traced "$f" "$n" "$id"; done < "$TMP/invariants"
all_rules="$( { cut -f2 "$TMP/rules"; cut -f3 "$TMP/invariants"; } | sort -u)"
while IFS= read -r id; do [ -z "$id" ] || grep -qxF -- "$id" <<< "$all_rules" || fail trace 1 "$id is traced, and the documents do not define it, or did not change it"; done < <(t '.rules[].id')

while IFS= read -r q; do
  [[ "$q" == P* ]] || answered "$q" || continue
  e="$(t -c --arg id "$q" '[.answers[] | select(.id == $id)] | if length == 1 then .[0] else empty end')"
  if [ -z "$e" ]; then fail trace 1 "$q was answered, and is not in the trace, once"; continue; fi
  jq -e '((.rules // []) + (.scenarios // []) | length) > 0 or (.why_none // "" | test("[^[:space:]]"))' <<< "$e" > /dev/null \
    || fail trace 1 "$q: no rule nor scenario carries the answer, and the trace does not say why"
  while IFS= read -r id; do [ -z "$id" ] || grep -qxF -- "$id" <<< "$all_rules" || fail trace 1 "$q: no rule $id"; done < <(jq -r '.rules // [] | .[]' <<< "$e")
  scenarios_ok trace 1 "$q" "$(jq -r '.scenarios // [] | .[]' <<< "$e")"
done < <(jq -r '.questions[].id, (.proposed // [] | .[] | select(.change.text?) | .id)' "$V")

while IFS=$'\t' read -r id title; do
  e="$(t -c --arg id "$id" '[.situations[] | select(.id == $id)] | if length == 1 then .[0] else empty end')"
  if [ -z "$e" ]; then fail trace 1 "$id ($title) is not in the trace, once"; continue; fi
  jq -e '(.scenarios // [] | length) > 0 or (.out // "" | test("[^[:space:]]"))' <<< "$e" > /dev/null \
    || fail trace 1 "$id ($title) has no scenario, and the trace does not say why it is out"
  scenarios_ok trace 1 "$id" "$(jq -r '.scenarios // [] | .[]' <<< "$e")"
done < <(jq -r '.situations[] | "\(.id)\t\(.title)"' "$V")

# What each scenario adds
while IFS=$'\t' read -r n id; do
  t -e --arg id "$id" '[.scenarios // [] | .[] | select(.id == $id)] | length == 1 and (.[0].adds // "" | test("[^[:space:]]"))' > /dev/null \
    || fail "$ACC" "$n" "$id does not say, once, in the trace's scenarios, what it adds that no other one covers"
done < "$TMP/scenarios"
scenarios_ok trace 1 scenarios "$(t '.scenarios // [] | .[].id')"
while IFS= read -r id; do [ -z "$id" ] || fail trace 1 "$id add the same thing: they are one scenario with its cases"; done < <(t '[.scenarios // [] | .[] | {id, a: (.adds // "" | ascii_downcase | gsub("[^\\p{L}\\p{N}]+"; " ") | sub("^ "; "") | sub(" $"; ""))} | select(.a != "")] | group_by(.a)[] | select(length > 1) | map(.id) | join(" and ")')

if [ -s "$LOG" ]; then
  cat "$LOG"; echo "check: $(grep -c . "$LOG") defect(s)"; exit 8
fi

# ---- what a clean check leaves -----------------------------------------------------------------
sha256sum -- "${PATHS[@]}" | jq -Rn '{files: ([inputs | capture("^(?<value>[0-9a-f]+)  (?<key>.*)$")] | from_entries)}' > "$D/checked.json"
jq -r --slurpfile v "$V" --slurpfile c "$D/checked.json" '
  def one: tostring | gsub("[[:space:]]+"; " ") | gsub("\\|"; "\\|");
  def list: if length == 0 then "" else join(", ") end;
  $v[0] as $v | "BP trace: \($v.bp.id)", "",
  "Where each rule comes from, and what carries each answer and each situation. It belongs to the documents whose sha256 end this comment.", "",
  "## Rules", "", "| Rule | Source | Scenarios |", "| --- | --- | --- |",
  (.rules[] | "| \(.id) | \([.sources[] | one] | list) | \(if (.scenarios | length) > 0 then .scenarios | list else "Not covered: \(.not_covered | one)" end) |"),
  "", "## Answers", "", "| Question | Answer | Rules | Scenarios |", "| --- | --- | --- | --- |",
  (.answers[] | .id as $q | $v.answers[$q] as $a
   | ([$v.proposed // [] | .[] | select(.id == $q)][0]) as $p
   | (if $p then {option: null, text: ($p.change.text? // "as proposed: \($p.choice)")} else $a end) as $a
   | "| \($q)\((([$v.questions[] | select(.id == $q)][0].title // $p.title) // "") | if . == "" then "" else ". \(one)" end) | \([$a.option, $a.text] | map(select(. != null) | one) | join(": ")) | \(.rules | list) | \(if ((.rules + .scenarios) | length) > 0 then .scenarios | list else "None: \(.why_none | one)" end) |"),
  "", "## Situations", "", "| Situation | Scenarios |", "| --- | --- |",
  (.situations[] | .id as $s | "| \($s). \(first($v.situations[] | select(.id == $s)) | .title | one) | \(if (.scenarios | length) > 0 then .scenarios | list else "Out: \(.out | one)" end) |"),
  "", "## What each scenario adds", "", "| Scenario | Adds |", "| --- | --- |", (.scenarios[] | "| \(.id) | \(.adds | one) |"),
  "", "## Documents", "", ($c[0].files | to_entries[] | "- `\(.key)`: sha256 `\(.value)`"),
  "", "<!-- design-bp: \($c[0] | tojson | gsub(">"; "\\u003e")) -->"' "$T" > "$D/trace.md"
{ echo "check: clean, ${#PATHS[@]} document(s), $(grep -c . "$TMP/rules") rule(s), $(grep -c . "$TMP/scenarios") scenario(s), $(jq '.situations | length' "$V") situation(s)"
  for f in "${PATHS[@]}"; do echo "check: $f"; done; } | tee "$D/check.log"
