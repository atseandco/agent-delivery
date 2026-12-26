#!/usr/bin/env bash
# The software contract of a Business Process whose two documents are validated on main (issue #19): where it
# stands, how each technical question is settled, what the maintainer is asked, what the reviewers get.
# Sourced by bp.sh, never run: bp.sh's header gives the commands. No model takes part in what is here.
#
# `bp.sh mode` keeps its first line, "mode: done", and adds "contract: <state>":
#   write      nothing is asked, or everything asked is answered and approved; the contract is to write, or to
#              go on with on its branch. "request: none" says that its request is not posted yet
#   waiting    a question has no answer, a file of the request is not approved, a report that it cannot be
#              written is not settled, or its pull request is open and nothing was asked on it
#   revise     the maintainer asked for something on its pull request
#   validated  it is validated on main: the breakdown into issues comes next
# The process is that of the issue's decision file; without one, that of the validated process whose documents or
# contract name this issue in their header ("issue: 7"); without one, the request names it (.bp).
# A contract without a request is validated when main says so; after a change to the process, only when it
# changed on main since the documents did.
#
# request.json, for bp.sh contract:
#   { bp: "BP-nnn", needed only when mode names no process,
#     branch: "<type>/<subject>", not the documents' branch,
#     paths: ["<folder>/contract.md", and any decision record to write, and the decisions index],
#     raised: ["<a technical question that the documents raise>"], numbered after those of the decision file,
#     settled: [{id: "T1", by, how, source, why_ordinary}], each question once:
#       by "decision"    source: an active record of the index, an invariant, or <file>.md#<section>
#       by "code"        source: a path that main holds
#       by "choice"      why_ordinary: why ADR-ORG-017 section 1 does not make it structural
#       by "structural"  source: "D1", a choice that the design record signs, or that a question here asks
#       by "maintainer"  source: "Q2", a question of this request, or one that is answered
#       by "open"        an open point that the contract names; source: "D1" when nobody signed that choice
#     design: "<URL of the design record on this issue>" or null,
#     questions: [{title, situation, question, options: [{option, consequence}], recommended: "a", reason, no_source,
#                  kind, from: ["D1"]}] }   kind is one of KINDS, below: nothing technical is asked
# A second request, the last, holds a question, a file or a design to add; each of its questions says opened_by,
# "Q<n>" or "review". Its branch is the first one's.

REQUESTS_MAX=2
KINDS=(business_rule contradiction irreversible security spending protected_path)

# ---- where it stands ---------------------------------------------------------------------------------
header_at_base() { git show "$BASE:$1" 2> /dev/null | awk -v k="$2" 'NR == 1 && $0 != "---" { exit } NR > 1 && $0 == "---" { exit } index($0, k ":") == 1 { sub(/^[^:]*:[ \t]*/, ""); sub(/[ \t\r]+$/, ""); print; exit }'; }
folder_of() { git ls-tree --name-only "$BASE" -- "$DIR/" | grep -E "/$1-[^/]*$" || true; } # <BP-nnn>
documents_validated() { [ "$(status_at_base "$1/process.md")" = validated ] && [ "$(status_at_base "$1/acceptance.md")" = validated ]; } # <folder>
documents_now() { # <folder>: {path: sha256} of the two documents on main
  local f; for f in process acceptance; do printf '%s\t%s\n' "$1/$f.md" "$(git show "$BASE:$1/$f.md" 2> /dev/null | sha256sum | cut -d' ' -f1)"; done \
    | jq -Rn '[inputs | split("\t") | {key: .[0], value: .[1]}] | from_entries'; }

contract_view() { # <issue> <view>: the view, with .contract and .work, what this run reviews and pushes
  local n="$1" v="$2" id="" folder="" f file status valid=false has='{"on_origin": false, "pull": null, "requests": []}' branch prot trace=null docs named=()
  id="$(jq -r '.contract.requests[0].data.bp // (if .mode == "done" then .bp.id else empty end) // empty' <<< "$v")"
  if [ -z "$id" ] && jq -e '.bp == null and .split == null and .former == null and (.contested | not) and .parent == null and .orphan == null' <<< "$v" > /dev/null; then
    while IFS= read -r folder; do
      documents_validated "$folder" || continue
      for f in contract process acceptance; do
        [ "$(header_at_base "$folder/$f.md" issue)" != "$n" ] || { named+=("$(grep -oE 'BP-[0-9]{3}' <<< "${folder##*/}" | head -1)"); break; }
      done
    done < <(git ls-tree -d --name-only "$BASE" -- "$DIR/" | grep -E '/BP-[0-9]{3}-[^/]*$' || true)
    [ "${#named[@]}" -ne 1 ] || id="${named[0]}"
  fi
  folder=""; [ -z "$id" ] || folder="$(folder_of "$id")"
  if [ -z "$id" ] || [ "$(grep -c . <<< "$folder")" -ne 1 ] || ! documents_validated "$folder"; then
    jq --argjson many "$(printf '%s\n' "${named[@]}" | jq -Rn '[inputs | select(. != "")]')" '.contract = null | .processes = $many
      | .work = {phase: "documents", mode, branch: .bp.branch, paths: (.bp.paths // []), approval, pull, requests}' <<< "$v"
    return
  fi
  file="$folder/contract.md"; status="$(status_at_base "$file")"; docs="$(documents_now "$folder")"
  branch="$(jq -r '.contract.requests[0].data.branch // empty' <<< "$v")"
  if [ -n "$branch" ]; then
    has="$(on_github "$branch")" || exit $?
    if [ "$(jq .on_origin <<< "$has")" = true ] && jq -e .contract.trace <<< "$v" > /dev/null; then trace="$(traced "$branch" "$(jq .contract.trace.files <<< "$v")")"; fi
  fi
  if [ "$status" = validated ]; then
    if [ -n "$branch" ]; then valid="$(jq '.pull.merged? // false' <<< "$has")"
    elif [ "$(jq -r '.bp.kind // ""' <<< "$v")" = change ]; then
      # The last change of the documents is in the history of the contract's last one, or is the same commit.
      if git merge-base --is-ancestor "$(git log -1 --format=%H "$BASE" -- "$folder/process.md" "$folder/acceptance.md")" "$(git log -1 --format=%H "$BASE" -- "$file")"; then valid=true; fi
    else valid=true; fi
  fi
  prot="$(jq -r --arg f "$file" '[$f, .contract.requests[].data.paths[]] | unique | .[]' <<< "$v" | protected | jq -Rn '[inputs]')" || die 2 "cannot tell the protected paths"
  jq --arg id "$id" --arg folder "$folder" --arg file "$file" --arg status "$status" --argjson valid "$valid" --argjson has "$has" --argjson prot "$prot" --argjson trace "$trace" --argjson docs "$docs" '
    .answers as $a | .contract as $c
    | .mode = "done" | .processes = []
    | .contract = ($c + ($has | del(.requests)) + {id: $id, folder: $folder, path: $file, on_main: ($status != ""), protected: $prot, trace_current: $trace,
        branch: ($c.requests[0].data.branch // null), paths: ([$file, $c.requests[].data.paths[]] | unique),
        missing: (if $c.approval != null and $c.approval.yes then $prot - $c.approval.paths else $prot end),
        unanswered: [$c.questions[] | select($a[.id] == null or ($a[.id] | has("reason"))) | {id, title, url, why: ($a[.id].reason // null)}]})
    | if .contract.blocked != null and .contract.blocked.settled == null and .contract.blocked.documents != $docs then .contract.blocked.settled = "the documents changed on main since" else . end
    | .contract.state = (.contract as $k | if $valid then "validated"
        elif ($k.unanswered | length) > 0 then "waiting"
        elif $k.pull.state? == "open" then (if ($has.requests | length) > 0 then "revise" else "waiting" end)
        elif $k.blocked != null and $k.blocked.settled == null then "waiting"
        elif ($c.requests | length) > 0 and ($k.missing | length) > 0 then "waiting"
        else "write" end)
    | .work = {phase: "contract", mode: .contract.state, branch: .contract.branch, paths: .contract.paths, approval: .contract.approval, pull: .contract.pull, requests: $has.requests}' <<< "$v"
}
in_state() { # <state>...: of the contract
  local s; s="$(v '.contract.state // empty')"
  [ -n "$s" ] || die 12 "no contract is due: the mode is $(v .mode), and no process whose two documents are validated on main is known for this issue"
  case " $* " in *" $s "*) ;; *) die 12 "the contract is \"$s\", and this runs in: $*" ;; esac
}
contract_lines() { # what `mode` prints of it, or why it cannot tell which process the issue is about
  if [ "$(v .contract)" = null ]; then
    v 'if (.processes | length) > 1 then "contract: \(.processes | join(", ")) name this issue in their headers: for the contract of one of them, the request says which (bp)" else empty end'
    return
  fi
  v 'def one: gsub("[[:space:]]+"; " "); .work as $w | (.foundations.waits // [] | length) as $f | .contract
    | "contract: \(.state)",
      "contract of: \(.id), \(.path), \(if .state == "validated" then "validated on main" elif .on_main then "on main: change it, never write it anew" else "new" end)",
      (if .state == "validated" then "next: the breakdown of \(.id) into issues" else
        (.settled as $s | .technical[] | .id as $t | "technical: \($t), \(.text | one)\($s | map(select(.id == $t))[0] | if . then " (settled by \(.by)\(if .source then ", \(.source)" else "" end))" else "" end)"),
        (if .design then "design: \(.design.url), \(.design.choices | map("\(.id) \(.outcome)") | join(", "))" else empty end),
        (if (.requests | length) == 0 then "request: none" else .requests[] | "request: \(.url)" end),
        (.unanswered[] | "unanswered: \(.id), \(.title | one)\(if .why then ": \(.why)" else "" end) (\(.url))"),
        (if (.protected | length) == 0 then "approval: none needed"
         elif .approval != null and (.approval.yes | not) then "approval: refused, for \(.missing | join(", ")) (\(.approval.url))"
         elif (.missing | length) > 0 then "approval: missing, for \(.missing | join(", "))" else "approval: \(.approval.url)" end),
        (if .blocked == null then empty elif .blocked.settled then "settled: \(.blocked.settled), what \(.blocked.url) reports" else "blocked: \(.blocked.url): neither the maintainer'"'"'s own words nor a change of the documents settles it" end),
        (if .branch then "branch: \(.branch), \(if .on_origin then "on origin" else "not on origin" end)" else empty end),
        (if .trace then "trace: \(.trace.url), \(if .trace_current then "of the branch'"'"'s contract" else "of another contract than the branch'"'"'s" end)" else empty end),
        (if .pull == null then empty
         elif .pull.state == "open" then "pull request: \(.pull.url), open\(if $f > 0 then ", and a foundation is missing: not to merge yet" elif ($w.requests | length) == 0 then ", and nothing is asked on it: it waits for the maintainer to read and merge it" else "" end)"
         elif .pull.merged then "pull request: \(.pull.url), merged, and the contract is not validated on main"
         else "pull request: \(.pull.url), closed without merge: read why before writing again" end),
        ($w.requests[] | "request on it: \(.url): \(.body | one)"),
        "next: the software contract of \(.id) (contract.md), then its breakdown into issues" end)'
}

# ---- the design of the structural choices --------------------------------------------------------------
cmd_design() { # <issue> <dir> <brief.md>
  number "$1"; setup; outside "$2"; mkdir -p "$D"; look "$1"; in_state write revise
  [ "$(v .contract.design)" = null ] || die 12 "the design of this contract is posted: $(v .contract.design.url). One design groups its structural choices, and there is no second"
  [ ! -e "$D/design" ] || die 12 "a design is started in $D/design: go on with it"
  [ -f "$3" ] || die 2 "no such brief: $3"
  section "$3" Choices | grep -qE '^- D1: .*[^[:space:]]' || die 10 "the brief names no choice: \"## Choices\", with a line per structural choice, \"- D1: ...\""
  CLAUDE_PROJECT_DIR="$REPO" bash "$HERE/../design/design.sh" brief "$D/design" structural "$3" "$1"
}
design_calls() {
  jq -r 'def n: if . == null then "not read" else tostring end; .calls[]
    | "| design, \(.name | sub("-(claude|codex)$"; "") | gsub("-"; " ")), \(if .by == "codex" then "Codex" else "Claude" end) | \(.model | n) | \(.effort | n) | \(.tokens | n) | \(.seconds | n) | \(.status) |"' "$D/design/state.json"
}

# ---- the request -----------------------------------------------------------------------------------------
refers() { # <BP-nnn> <reference>: why a decision cannot settle a question, with the functions of the checks
  ( set +eu; . "$HERE/check-common.sh"; BP="$1"; INDEX="$(get decisions_index)"; LOG="$(mktemp)"; reference request 1 "$2"; sed 's/^check: FAIL request:1: //' "$LOG"; rm -f "$LOG" )
}
cmd_contract() { # <issue> <dir> <request.json>
  local n bp folder file offset toffset problems="" f t r index records prot out
  number "$1"; setup; outside "$2"; mkdir -p "$D"; look "$1"
  jq -e 'type == "object" and all(.paths, .raised, .settled, .questions; type == "array")' "$3" > /dev/null 2>&1 || die 2 "$3 does not have the form that the header of contract.sh gives: paths, raised, settled and questions are lists"
  bp="$(jq -r '.bp // empty' "$3")"
  if [ "$(v .contract)" = null ]; then
    [ "$(v .mode)" = explore ] && [ "$(v '.split == null and .parent == null and .orphan == null and (.contested | not)')" = true ] || in_state write
    [ -n "$bp" ] || die 12 "no contract is due on #$1: no process is known for this issue. When it asks for the contract of a process that is validated already, the request names it: bp"
    folder=""; [[ ! "$bp" =~ ^BP-[0-9]{3}$ ]] || folder="$(folder_of "$bp")"
    [ -n "$folder" ] && documents_validated "$folder" || refuse "$bp: its two documents are not validated on main"
    n=0; offset=0; jq -n '{technical: [], requests: [], design: null, settled: []}' > "$D/known.json"
  else
    in_state write revise
    [ -z "$bp" ] || [ "$bp" = "$(v .contract.id)" ] || refuse "bp: this issue is $(v .contract.id)'s, not $bp's"
    bp="$(v .contract.id)"; folder="$(v .contract.folder)"; v .contract > "$D/known.json"
    n="$(v '.contract.requests | length')"; offset="$(v '(.questions + .contract.questions) | length')"
  fi
  [ "$n" -lt "$REQUESTS_MAX" ] || die 12 "$REQUESTS_MAX requests are posted, and there is no third: what is left is an open point of the contract, or a report (bp.sh blocked)"
  file="$folder/contract.md"; toffset="$(jq '.technical | length' "$D/known.json")"

  problems="$(jq -r --argjson n "$n" --argjson offset "$offset" --argjson toffset "$toffset" --argjson max "$QUESTIONS_MAX" --arg file "$file" --argjson kinds "$(printf '%s\n' "${KINDS[@]}" | jq -Rn '[inputs]')" \
    --slurpfile k "$D/known.json" --slurpfile w "$D/view.json" "$ONE"'
    . as $r | $k[0] as $k
    | ($k.technical + (.raised | to_entries | map({id: "T\($toffset + .key + 1)", text: .value}))) as $t
    | (.questions | to_entries | map(.value + {id: "Q\($offset + .key + 1)"})) as $q
    | ([$k.requests[].data.design // empty] | last) as $cited
    | ([$k.settled[].id]) as $before
    | (.raised | to_entries[] | select(.value | blank) | "T\($toffset + .key + 1): an empty question"),
      ($t[] | .id as $id | ([$r.settled[] | select(.id == $id)] | length) as $times
        | if $times == 0 and ($before | index($id)) == null then "\($id) (\(.text | one)): nothing settles it, and it is not an open point either"
          elif $times > 1 then "\($id) is settled \($times) times" else empty end),
      (.settled[] | .id as $id | select(any($t[]; .id == $id) | not) | "\($id): no technical question bears this number"),
      (.settled[] | .id as $id
        | (if .how | blank then "\($id): it does not say how" else empty end),
          (if .by == "decision" or .by == "code" then (if .source | blank then "\($id): settled by \(.by), without its source" else empty end)
           elif .by == "choice" then (if .why_ordinary | blank then "\($id): a choice that does not say why it is not structural (why_ordinary)" else empty end)
           elif .by == "structural" then .source as $s
             | (if $r.design == null then "\($id): a structural choice is designed first by the two models: no design is named"
                else ([$k.design.choices // [] | .[] | select(.id == $s)][0].outcome) as $o
                  | if $o == null then "\($id): the design record has no choice \($s)"
                    elif $o == "open" then "\($id): nobody signed \($s): it is an open point, by \"open\", or the contract cannot be written"
                    elif ($o | startswith("maintainer")) and (any($q[]; .from // [] | index($s)) or any($k.requests[].data.questions[]?; .from // [] | index($s)) | not) then "\($id): \($s) waits for the maintainer, and no question here is asked from it" else empty end end)
           elif .by == "maintainer" then .source as $s | (if any($q[]; .id == $s) or (($w[0].answers[$s // ""] // {reason: 1}) | has("reason") | not) then empty else "\($id): \($s) is neither asked here nor answered" end)
           elif .by == "open" then empty
           else "\($id): settled by \(.by), which is none of decision, code, choice, structural, maintainer, open" end)),
      (if .design != null and .design != $k.design.url? then "design: \(.design) is not the design record posted on this issue"
       elif .design == null and $k.design != null and $cited == null then "design: the record \($k.design.url) is on this issue, and is not named" else empty end),
      (if .design != null and .design != $cited then ([.settled[].source] as $s | $k.design.choices // [] | .[] | select(.id | IN($s[]) | not) | "design: nothing takes up \(.id), \(.title | one)") else empty end),
      (if ($q | length) > $max then "\($q | length) questions, at most \($max)" else empty end),
      ($q[] | .id as $id
        | (if .kind | IN($kinds[]) | not then "\($id): \"\(.kind)\" is not his to settle: only \($kinds | join(", ")) is asked, and a choice of technique never is" else empty end),
          (if any(.title, .situation, .question, .reason, .no_source; blank) then "\($id): its title, its situation, the question, the reason of the recommendation and where the answer was looked for are all needed" else empty end),
          (if (.options | type) != "array" or (.options | length) < 2 or (.options | length) > 4 then "\($id): two to four options are needed"
           elif any(.options[]; (.option | blank) or (.consequence | blank)) then "\($id): an option without its consequence"
           elif (.recommended | type) != "string" or (.recommended | length) != 1 or ((.recommended | explode[0]) - 97 | . < 0) or ((.recommended | explode[0]) - 97) >= (.options | length) then "\($id): no recommendation among its options" else empty end),
          (if $n > 0 then (.opened_by // "") as $o | (if $o == "review" or (($w[0].answers[$o] // {reason: 1}) | has("reason") | not) then empty else "\($id): a second request asks only what an answer or the review opened: opened_by is Q<n> or \"review\"" end) else empty end)),
      (if $n == 0 and (.paths | index($file)) == null then "paths: \($file) is missing" else empty end),
      (if $n > 0 and ($q | length) == 0 and (.paths - [$k.requests[].data.paths[]] | length) == 0 and (.design == null or .design == $cited) then "a second request that asks nothing, adds no file and no design" else empty end)' "$3")" || die 5 "the file does not have the form that the header of contract.sh gives"
  while IFS=$'\t' read -r t f; do
    [ -n "$t" ] || continue
    r="$(refers "$bp" "${f%% *}")"; [ -z "$r" ] || problems="$problems${problems:+$'\n'}$t: $r"
  done < <(jq -r '.settled[] | select(.by == "decision" and ((.source // "") | test("[^[:space:]]"))) | "\(.id)\t\(.source)"' "$3")
  while IFS=$'\t' read -r t f; do
    [ -n "$t" ] || continue
    r="${f%%[:# ]*}"; git cat-file -e "$BASE:${r%/}" 2> /dev/null || problems="$problems${problems:+$'\n'}$t: main holds no $r"
  done < <(jq -r '.settled[] | select(.by == "code" and ((.source // "") | test("[^[:space:]]"))) | "\(.id)\t\(.source)"' "$3")
  # contract.md, and the decision records that the product's convention asks for, with their index: nothing else
  index="$(get decisions_index)"; records="$(dirname "$index")"
  while IFS= read -r f; do
    case "$f" in "$file"|"$index") continue ;; esac
    if [[ "$f" == *..* ]] || [[ "$f" != "$records"/*.md ]] || [[ "$f" == "$DIR"/* ]] || [[ "$f" == "$DOMAIN"/* ]]; then problems="$problems${problems:+$'\n'}paths: $f is neither the contract nor a decision record under $records"; fi
  done < <(jq -r '.paths[]' "$3")
  if [ "$n" -eq 0 ]; then
    f="$(jq -r '.branch // ""' "$3")"
    { git check-ref-format --branch "$f" > /dev/null 2>&1 && [[ "$f" =~ ^[A-Za-z0-9._/-]+$ ]] && [ "$f" != main ] && [ "$f" != "$(v '.bp.branch // ""')" ]; } \
      || problems="$problems${problems:+$'\n'}branch: not a branch the contract can be written on, apart from the documents: \"$f\""
  else f="$(jq -r '.requests[0].data.branch' "$D/known.json")"; fi
  refuse "$problems"

  prot="$( { echo "$file"; jq -r '.paths[]' "$3"; } | sort -u | protected | jq -Rn '[inputs]')" || die 2 "cannot tell the protected paths"
  out="$D/contract-request-$((n + 1)).md"
  jq -r --arg bp "$bp" --arg branch "$f" --arg file "$file" --argjson n "$n" --argjson offset "$offset" --argjson toffset "$toffset" --argjson prot "$prot" --slurpfile k "$D/known.json" --slurpfile w "$D/view.json" "$ONE"'
    def letter: [97 + .] | implode;
    def cell: one | gsub("\\|"; "\\|");
    . as $r | $k[0] as $k
    | (.questions | to_entries | map(.value + {id: "Q\($offset + .key + 1)"})) as $q
    | ($k.technical + (.raised | to_entries | map({id: "T\($toffset + .key + 1)", text: .value}))) as $t
    | (if $k.approval != null and $k.approval.yes then $prot - $k.approval.paths else $prot end) as $ask
    | def count($n; $one; $many): "\($n) \(if $n == 1 then $one else $many end)";
      "BP contract: \(count($q | length; "question"; "questions")) asked, \(count(.settled | length; "technical question"; "technical questions")) taken up", "",
      (if $n == 0 then "The two documents of \($bp) are validated. This is what its software contract, `\($file)`, is written on." else "Second and last request for the contract of \($bp)." end),
      (if ($q | length) + ($ask | length) == 0 then "Nothing is asked of you here: the next thing to read is the pull request." else empty end), "",
      (if ($q | length) + ($ask | length) > 0 then "## How to answer", "",
        (if ($q | length) == 0 then "To approve the files below, one comment with the line `Paths: yes`. Nothing is written before it." else
        "In one comment: `\([$q[0:2][] | "\(.id) a"] | join(", "))`, or `\($q[0].id): ` and your own words.\(if ($ask | length) > 0 then " To approve the files below, a line `Paths: yes`." else "" end) A question that you leave out stays open, and nothing is written before it is answered." end), "" else empty end),
      (if ($q | length) > 0 then "## Questions", "",
        ($q[] | "**\(.id)** \(.title | one)", "", "\(.situation | one) \(.question | one)", "",
          (.options | to_entries[] | "- \(.key | letter). \(.value.option | one | rtrimstr(".")): \(.value.consequence | one)"), "",
          "Recommended: \(.recommended). \(.reason | one)", "",
          "Why it is yours: \(.kind | gsub("_"; " ")). Looked for in: \(.no_source | one)\(if .opened_by then " Opened by: \(.opened_by)." else "" end)\(if (.from // [] | length) > 0 then " (\(.from | join(", ")))" else "" end)", "") else empty end),
      "## Files", "",
      (if ($ask | length) > 0 then "Protected, to approve:", "", ($ask[] | "- `\(.)`"), "" else empty end),
      (($prot - $ask) | if length > 0 then "Protected, approved already in \($k.approval.url): \(map("`\(.)`") | join(", ")).", "" else empty end),
      ((.paths - $prot) | if length > 0 then "Written too, not protected: \(map("`\(.)`") | join(", ")).", "" else empty end),
      "Branch: `\($branch)`. Nothing is pushed without your approval, and only you merge.", "",
      "## Technical questions", "",
      (if (.settled | length) == 0 then "None." else "| Question | Settled by | How |", "| --- | --- | --- |",
        (.settled[] | .id as $id | "| \($id). \($t[] | select(.id == $id) | .text | cell) | \(
          if .by == "decision" then "decision \(.source | cell)" elif .by == "code" then "existing code, `\(.source | cell)`"
          elif .by == "choice" then "an ordinary choice of the author, which the review judges"
          elif .by == "structural" then "\(.source) of the design ([record](\($r.design)))" elif .by == "maintainer" then "your answer to \(.source)"
          else "nothing: an open point\(if .source then ", \(.source) of the design" else "" end)" end) | \(.how | cell)\(if .why_ordinary then " Not structural: \(.why_ordinary | cell)" else "" end) |") end), "",
      ({bp: $bp, branch: $branch, paths: ([$file] + .paths | unique), series: ($n + 1), design,
        questions: [$q[] | {id, title: (.title | one), options: [range(.options | length) | letter], from: (.from // [])}],
        raised: [.raised[] | one], settled: [.settled[] | {id, by, source: (.source // null), how: (.how | one)}]} | hidden)' "$3" > "$out"
  rendered "$out" "the request for the contract, $(jq '.questions | length' "$3") question(s)"
}

# ---- a contract that cannot be written ---------------------------------------------------------------------
cmd_blocked() { # <issue> <dir> <why.md>
  number "$1"; setup; outside "$2"; mkdir -p "$D"; look "$1"; in_state write revise
  [ -s "$3" ] || die 2 "no such file, or an empty one: $3"
  grep -qE 'BP[0-9]{3}-([RD][0-9]+|AC-[0-9]+)|INV-[A-Z]+-[0-9]+|D[0-9]+|[^[:space:]]+\.md' "$3" || refuse "$3 gives no evidence: neither an identifier nor a file"
  jq -Rsr --arg id "$(v .contract.id)" --argjson docs "$(documents_now "$(v .contract.folder)")" "$ONE"'"BP blocked: the contract of \($id) cannot be written as its documents stand", "",
    sub("[[:space:]]+$"; ""), "",
    "The business documents are not changed here. One comment in your own words settles it for the contract; a change to the documents, merged, does too. Then start the command again: nothing goes on before.", "",
    ({bp: $id, documents: $docs} | hidden)' "$3" > "$D/blocked.md"
  rendered "$D/blocked.md" "the report"
}

# ---- the review, and what the pull request says ---------------------------------------------------------------
contract_input() { # <mode> <branch>: what both reviewers get
  local mode="$1" branch="$2" file folder from="$BASE" others
  file="$(v .contract.path)"; folder="$(v .contract.folder)"; [ "$mode" = write ] || from="refs/remotes/origin/$branch"
  cat <<TXT
Review the software contract of $(v .contract.id) below, as a diff review, against the two business documents, which the
maintainer validated, the decisions it cites and the code of this repository.

A software contract says what the implementation guarantees, before any code: the owner of each element, the
interfaces, the transactional and security guarantees, the behaviour on failure, on retry and under concurrency, the client's
obligations, what guarantees each invariant and each scenario in production and at which level it is proven, the open
points and the verification commands. The product's issues convention says what it holds and who validates it. No code of
this process may exist yet, and none is expected here. A script checked its form: the output is below. Look for:
- a scenario, an invariant or a rule that the guarantor named cannot guarantee, or a proof at a level that cannot show it;
- a failure, a repetition, a lost answer or a race that leaves a state which the documents forbid, or that the contract does not say;
- a right, a secret or personal data that a named path does not protect; an interface that tells more than the documents allow;
- a contradiction with an active decision, a convention, an invariant, another contract or the existing code, or something
  said to exist that does not, or to be new that exists;
- a technical question settled otherwise than its source says, or not settled and not named as an open point;
- a structural choice (one that shapes the process, the contract or a decision record, or that several issues will reuse) that is
  presented as an ordinary one, without a signed choice of the design record, or that departs from the one signed;
- a business rule that the contract adds, drops or changes: the documents alone give them;
- a decision or a convention that is copied instead of cited; a plan, a task list, an order of files, or an element that this
  process does not need.
The business documents are not under review. When the contract cannot meet them, or they contradict each other, say so, with the
evidence: that is a finding whose escalation is requirement_meaning. Only a point that is the maintainer's alone carries an escalation: a business
or product rule, two active decisions that contradict each other, an irreversible or serious security consequence, spending. A
choice of technique never is. Write no verification obligation.

TXT
  v '.issue | "\(.title)", "", .body' > "$D/feature.md"; part ISSUE "$D/feature.md"
  part "WHAT WAS DECIDED, ASKED AND ANSWERED" "$D/decisions.md"
  git show "$BASE:$folder/process.md" > "$D/process.md"; git show "$BASE:$folder/acceptance.md" > "$D/acceptance.md"
  part "$folder/process.md, VALIDATED" "$D/process.md"; part "$folder/acceptance.md, VALIDATED" "$D/acceptance.md"
  part "$file, THE CONTRACT UNDER REVIEW" "$file"
  part TRACE "$D/contract-trace.md"; part "OUTPUT OF THE CHECK WITHOUT A MODEL" "$D/contract-check.log"
  if [ "$mode" = revise ]; then
    v '.work.requests[] | "- \(.body)"' > "$D/requests.md"; part "WHAT THE MAINTAINER ASKS TO CHANGE" "$D/requests.md"
    printf '\nReview only what this revision changes, against what the maintainer asked.\n'
  elif git cat-file -e "$BASE:$file" 2> /dev/null; then
    printf '\nThis contract exists, and issues and code already rest on it: review what the change does to it, below as a diff.\n'
  fi
  if git cat-file -e "$from:$file" 2> /dev/null; then git diff "$from" -- "$file" > "$D/contract.diff"; part "DIFF OF THE CONTRACT" "$D/contract.diff"; fi
  mapfile -t others < <(v --arg f "$file" '.work.paths[] | select(. != $f)')
  if [ "${#others[@]}" -gt 0 ]; then git diff "$from" -- "${others[@]}" > "$D/records.diff"; part "DIFF OF THE DECISION RECORDS" "$D/records.diff"; fi
}
contract_short() { # for the pull request's short view
  v '.contract as $c | ($c.technical | map({key: .id, value: .text}) | from_entries) as $t
    | def rows($by): [$c.settled[] | select(.by == $by)];
      "bp: for the short view, each structural choice with its record:",
      (rows("structural") | if length == 0 then "- none" else .[] | "- \($t[.id]): \(.how) (\(.source) of \($c.design.url // "the design"))" end),
      "bp: and what stays open:",
      (rows("open") | if length == 0 then "- none of the technical questions" else .[] | "- \(.id), \($t[.id]): \(.how)" end)'
}
