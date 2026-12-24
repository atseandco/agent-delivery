#!/usr/bin/env bash
# What the two checks without a model share: check.sh, of the business documents (issue #12), and
# check-contract.sh, of the software contract (issue #19). Sourced, never run: each function reads what
# check_setup and the caller set, and gives a defect to fail.
#
# The caller sets HERE and D (its directory, which may hold view.json), then calls check_setup from the
# product's work tree; before cited and reference it sets BP (BP-003), P (BP003), PROC and ACC.

PROFILE_SH="$HERE/../fix-issue/profile.sh"
die() { echo "check: $2" >&2; exit "$1"; }
get() { "$PROFILE_SH" get "$1"; }
check_setup() { # -> CONF, INDEX, MAINT, DIR, DOMAIN, BASE, TODAY, LOG, TMP
  REPO="$(git rev-parse --show-toplevel 2> /dev/null)" || die 2 "not inside a git work tree"
  cd "$REPO"
  CONF="$(get business_process)" || die 3 "the profile has no business_process key"
  INDEX="$(get decisions_index)"; MAINT="$(get logins.maintainer)"
  DIR="$(jq -r '.directory | rtrimstr("/")' <<< "$CONF")"; DOMAIN="$(jq -r '.domain | rtrimstr("/")' <<< "$CONF")"
  BASE=refs/remotes/origin/main
  git rev-parse -q --verify "$BASE" > /dev/null || die 2 "no origin/main: fetch it first"
  [ "$(git rev-parse --is-shallow-repository)" = false ] || die 2 "a shallow clone does not show which identifiers existed: run git fetch --unshallow"
  TODAY="${BP_TODAY:-$(date +%F)}"   # BP_TODAY, for tests
  LOG="$(mktemp)"; TMP="$(mktemp -d)"; trap 'rm -rf "$LOG" "$TMP"' EXIT
}
fail() { echo "check: FAIL $1:$2: $3" >> "$LOG"; }   # <path> <line> <reason>

# ---- the headers
# front <file> <key>: "<line>\t<value>" of a key of the front matter
front() { awk -v k="$2" 'NR == 1 && $0 != "---" { exit } NR > 1 && $0 == "---" { exit }
  NR > 1 && index($0, k ":") == 1 { v = substr($0, length(k) + 2); gsub(/^[ \t]+|[ \t\r]+$/, "", v); print NR "\t" v; exit }' "$1"; }

# ---- the identifiers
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

# ---- the references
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
applied() { # <file>: each reference of its applies, checked
  local f="$1" got r
  got="$(front "$f" applies)"; [ -n "$got" ] || return 0
  while IFS= read -r r; do [ -z "$r" ] || reference "$f" "${got%%$'\t'*}" "$r"; done < <(sed 's/^[^[]*\[//; s/\][^]]*$//' <<< "${got#*$'\t'}" | tr ',' '\n' | sed 's/^[ "]*//; s/[ "]*$//')
}
applies_of() { # <file>: the references of its applies, one per line
  local got; got="$(front "$1" applies)"; sed 's/^[^[]*\[//; s/\][^]]*$//' <<< "${got#*$'\t'}" | tr ',' '\n' | sed 's/^[ "]*//; s/[ "]*$//'; }
line_of() { awk -F'\t' -v id="$1" '$2 == id { print $1; exit }' "$2"; }
