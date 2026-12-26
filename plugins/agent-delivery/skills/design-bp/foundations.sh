#!/usr/bin/env bash
# Whether what the product has is enough to carry a feature, before anything is designed (atseandco/agent-delivery#52). Sourced by
# bp.sh, never run: bp.sh's header gives the commands. No model takes part here: the session answers, this checks the answer's form.
#
# foundations.json, for bp.sh foundations:
#   { answer: "enough" | "missing",
#     stands_on:  [{kind, need, use: "reuse" | "extend", paths: [...], why}]   why: for "extend", why reuse does not do; else null
#     not_needed: [{kind, why}],
#     missing:    [{kind, what, paths: [...], why, issue, decision}] }
# kind is one of FOUNDATIONS, below, and each is in one of the lists. paths are files or directories that main holds: of what
# exists, or, for what is missing, of what comes nearest, why saying why that does not do. A missing line names the one thing that
# it needs: issue, the number of an open issue or the title of one to open; or decision, what is to be decided. The other is null.
#
# "enough" posts nothing. "missing" posts "BP foundations: ..." on the issue, which GitHub then marks as blocked by each issue named.
# Each line of the record waits until the issue whose number it names is closed. A comment of the maintainer with a line that begins with
# "Foundations:" and their own words settles all of it, and nothing else settles a line without a number. The next run then looks again.

FOUNDATIONS=(provider storage security cost quota "shared component")

foundations_view() { # <view>: with .foundations.waits, the lines still awaited, and the mode or the contract's state that follows
  local v="$1" n state closed='[]'
  if jq -e '.foundations != null and .foundations.settled == null and .contract.state? != "validated"' <<< "$v" > /dev/null; then
    while IFS= read -r n; do
      state="$(gh api "repos/$REPOSITORY/issues/$n" --jq .state)" || die 2 "cannot read issue #$n, which the foundations name"
      [ "$state" = open ] || closed="$(jq -c --argjson n "$n" '. + [$n]' <<< "$closed")"
    done < <(jq -r '[.foundations.missing[].issue | numbers] | unique[]' <<< "$v")
  fi
  jq --argjson closed "$closed" 'if .foundations == null then . else
    .foundations.waits = (if .foundations.settled != null or .contract.state? == "validated" then []
      else [.foundations.missing[] | select(.issue as $i | ($closed | index($i)) == null)] end)
    | if (.foundations.waits | length) == 0 then .
      elif .mode != "done" then .mode = "waiting" | .work.mode = "waiting"
      elif .contract.state? then .contract.state = "waiting" | .work.mode = "waiting" else . end end' <<< "$v"
}
NEEDS='def needs: if (.issue | type) == "number" then "#\(.issue)" elif .issue != null then "an issue to open: \(.issue | one)" else "a decision: \(.decision | one)" end;'
foundations_lines() { # what `mode` prints of it
  v "$ONE $NEEDS"' .foundations | if . == null then empty
    elif (.waits | length) > 0 then .url as $u | .waits[] | "foundation: \(.kind), \(.what | one): waits for \(needs) (\($u))"
    else empty end'
  v 'if .foundations != null and (.foundations.waits | length) == 0 and (.mode | IN("explore", "write", "revise")) or (.foundations != null and (.contract.state? | . != null and IN("write", "revise")))
    then "foundations: to look at again, \(if .foundations.settled then "the maintainer answered \(.foundations.settled)" else "each issue that the record names is closed" end) (\(.foundations.url))" else empty end'
}
foundable() { # may this step run now?
  followed
  if [ "$(v .mode)" = done ]; then in_state write revise; else in_mode explore write revise; fi
}
founded() { # <issue>: this directory holds the answer that what exists is enough
  [ "$(jq -r '.for' "$D/foundations.json" 2> /dev/null)" = "$1" ] || die 12 "the foundations come first: bp.sh foundations, in this directory, says whether what exists is enough"
}

cmd_foundations() { # <issue> <dir> <foundations.json>
  local problems p n
  number "$1"; setup; outside "$2"; mkdir -p "$D"; look "$1"; foundable
  rm -f "$D/foundations.json" "$D/foundations.md" "$D/foundations.md.sha256"
  problems="$(jq -r --argjson self "$1" --argjson kinds "$(printf '%s\n' "${FOUNDATIONS[@]}" | jq -Rn '[inputs]')" "$ONE"'
    def pathless: (.paths | type) != "array" or (.paths | length) == 0 or any(.paths[]; type != "string" or blank or test("^[./]*$") or test("[\u0000-\u001f]"));
    def kind($at): if .kind | IN($kinds[]) then empty else "\($at): \(.kind) is not a kind: \($kinds | join(", "))" end;
    if type != "object" or ([.stands_on, .not_needed, .missing] | any(type != "array")) then "stands_on, not_needed and missing are three lists" else
      (if .answer | IN("enough", "missing") | not then "answer is \"enough\" or \"missing\""
       elif .answer == "enough" and (.missing | length) > 0 then "enough, and yet something is missing"
       elif .answer == "enough" and (.stands_on | length) == 0 then "stands_on: enough, and nothing shows it"
       elif .answer == "missing" and (.missing | length) == 0 then "missing: no line says what" else empty end),
      ([.stands_on[].kind, .missing[].kind] as $used | [.not_needed[].kind] as $not | $kinds[]
        | (if IN($used[], $not[]) | not then "\(.): not looked at" else empty end), (if IN($used[]) and IN($not[]) then "\(.): needed, and not needed" else empty end)),
      (.stands_on | to_entries[] | "stands_on \(.key + 1)" as $at | .value | kind($at),
        (if .need | blank then "\($at): no need" else empty end), (if pathless then "\($at): a claim without a path of the repository" else empty end),
        (if .use | IN("reuse", "extend") | not then "\($at): use is \"reuse\" or \"extend\"" elif .use == "extend" and (.why | blank) then "\($at): an extension that does not say why reuse does not do" else empty end)),
      (.not_needed | to_entries[] | "not_needed \(.key + 1)" as $at | .value | kind($at), (if .why | blank then "\($at): it does not say why" else empty end)),
      (.missing | to_entries[] | "missing \(.key + 1)" as $at | .value | kind($at),
        (if .what | blank then "\($at): it does not say what" else empty end), (if pathless then "\($at): a claim without a path of the repository: what comes nearest" else empty end),
        (if .why | blank then "\($at): it does not say why what exists does not do" else empty end),
        (if (.issue | . != null and type != "number" and (type != "string" or blank)) or (.decision | . != null and (type != "string" or blank)) then "\($at): issue is a number, a title or null, and decision a text or null"
         elif .issue == $self then "\($at): #\($self) is the feature itself"
         elif (.issue | type) == "number" and (.issue < 1 or .issue != (.issue | floor)) then "\($at): issue is a number, or a title"
         elif ([.issue, .decision] | map(select(. != null)) | length) != 1 then "\($at): it names one thing that it needs, an issue or a decision" else empty end)) end' "$3" 2> /dev/null)" || die 5 "$3 does not have the form that the header of foundations.sh gives"
  refuse "$problems"
  while IFS= read -r p; do
    case "/$p/" in //*|*/../*|*/./*) problems="$problems${problems:+$'\n'}$p: not a path from the root of the repository"; continue ;; esac
    git cat-file -e "$BASE:${p%/}" 2> /dev/null || problems="$problems${problems:+$'\n'}$p: main does not hold it"
  done < <(jq -r '[(.stands_on, .missing)[].paths[]] | unique[]' "$3")
  while IFS= read -r n; do
    p="$(unusable "$n")" || exit $?
    [ -z "$p" ] || problems="$problems${problems:+$'\n'}$p"
  done < <(jq -r '[.missing[].issue | numbers] | unique[]' "$3")
  refuse "$problems"
  if [ "$(jq -r .answer "$3")" = enough ]; then
    jq --argjson n "$1" '. + {for: $n}' "$3" > "$D/foundations.json"
    jq -r "$ONE"'"foundations: enough", (.stands_on[] | "- \(.kind), \(.need | one): \(.paths | join(", "))\(if .use == "extend" then ", extended: \(.why | one)" else "" end)")' "$3"
    return
  fi
  jq -r --arg id "$(date +%s%N)" "$ONE $NEEDS"'def paths: .paths | map("`\(.)`") | join(", ");
    "BP foundations: \(.missing | length) missing, the design waits", "",
    "Before anything more is designed here, the product needs what follows. Nothing below says how to make it: that is settled apart.", "",
    "## Missing", "",
    (.missing[] | "- **\(.kind)**: \(.what | one). Looked at: \(paths). Why that does not do: \(.why | one | sub("[.]$"; "")). It needs \(needs)."), "",
    (if (.stands_on | length) > 0 then "## What exists already", "", (.stands_on[] | "- **\(.kind)**: \(.need | one): \(paths)\(if .use == "extend" then ", to extend: \(.why | one)" else "" end)"), "" else empty end),
    "## How to go on", "",
    (if any(.missing[]; (.issue | type) == "number") then "This issue is marked as blocked by each issue above, and the design goes on once they are closed. " else "" end)
      + (if any(.missing[]; (.issue | type) != "number") then "For a line without an issue number, comment here `Foundations: ` and, in your own words, what was decided, or which issue carries it. " else "" end)
      + "To do without one of them, say it the same way, `Foundations: ` and your own words, without a question, and take off its blocked-by link if it has one. No other comment ends the wait. Then start the command again: it looks at the foundations again first.", "",
    ({id: $id, missing: [.missing[] | {kind, what: (.what | one), issue, decision}]} | hidden)' "$3" > "$D/foundations.md"
  bash "$REVIEW" scan "$D/foundations.md" > /dev/null || exit $?
  rendered "$D/foundations.md" "what is missing"
  jq -r "$ONE $NEEDS"'"foundations: missing, \(.missing | length): post it, then end", (.missing[] | "- \(.kind), \(.what | one): it needs \(needs)")' "$3"
}
record_id() { sed -n 's/^<!-- design-bp: \(.*\) -->$/\1/p' "$D/foundations.md" 2> /dev/null | jq -r '.id // empty'; } # of the record rendered here
awaited() { [ "$(v '.foundations.waits // [] | length')" -gt 0 ]; }
unfounded() { ! awaited || die 12 "a foundation is missing, and nothing is asked meanwhile: $(v .foundations.url)"; }
foundations_links() { # <issue>, the numbers on stdin: GitHub's own links to the issues that the record names. One that it refuses is named
  local n REFUSED=""
  while IFS= read -r n; do blocked_by "$1" "$n"; done
  [ -z "$REFUSED" ] || echo "$REFUSED"
}
