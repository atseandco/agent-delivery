#!/usr/bin/env bash
# How a feature is split into Business Processes, by two models that never wait for the maintainer
# (issue #21). Sourced by bp.sh, never run: bp.sh's header gives the commands. No model takes part in
# what is written here: it builds what each one is given, refuses what a split may not be (split.jq),
# counts the calls and gives the result.
#
# The steps, each one call at most, plus one repeat of a refused output: a proposal of each model; when
# both see one process, new or the same existing one, that is the split. Otherwise a common version by
# Claude and a verdict of Codex; with a defect, one revision and one last verdict; with a defect still
# standing, what the session found at its source. A call that fails, or is refused twice, ends that step,
# never the split: `split_step` says what follows.
#
# In <dir>: split-state.json (calls.sh's state, with the commit, the existing processes and the last
# comment that contests), split-needs.json, split-brief.md, the outputs kept (split-proposal-claude.json,
# split-proposal-codex.json, split-common-<1|2>.json, split-verdict-<1|2>.json), split-settled.json, then
# split-result.json, and split.md, the record to post when there are several processes.

SPLIT_MAX=3   # calls to each model

sq() { jq -L "$HERE" "$@"; }
needs() { cat "$D/split-needs.json"; }
held() { jq -c .held "$D/split-state.json"; }
open_split() { # <dir>: every command that follows says, as its last line, what comes next
  outside "$1"; [ -f "$D/split-state.json" ] || die 12 "no brief of a split is accepted in $D: bp.sh split comes first"
  STATE=split-state.json; CALLS_MUST_END=1; trap split_after EXIT
}
last_contest() { jq -r '.contests[-1].url // ""' "$D/view.json"; }

cmd_split() { # <issue> <dir> <brief.md>
  local brief="$3" problems
  number "$1"; setup; outside "$2"; mkdir -p "$D"; look "$1"; in_mode explore
  [ ! -e "$D/split-state.json" ] || die 2 "$D already holds a split: use another directory"
  followed
  [ "$(v .place)" = null ] || die 12 "the feature is split already, $(v .place.url): only the maintainer has it split again, with a comment that begins with \"Split:\""
  check_brief "$brief" Needs Touched "Drafts and superseded" Commit
  problems="$(section "$brief" Needs | jq -Rnr --slurpfile w "$D/view.json" 'def one: gsub("[[:space:]]+"; " ") | sub("^ "; "") | sub(" $"; "");
    ($w[0].issue | "\(.title)\n\(.body)" | one) as $text
    | [inputs | select(test("[^[:space:]]"))] as $l
    | $l | to_entries[] | (.key + 1) as $n | (.value | capture("^[-*] N(?<n>[0-9]+): \"(?<w>.*[^[:space:]].*)\"[[:space:]]*$") // null) as $m
      | if $m == null then "\"## Needs\": not - N\($n): \"<words of the issue>\": \(.value)"
        elif $m.n != "\($n)" then "\"## Needs\": N\($n) is expected, and N\($m.n) is given"
        elif ($m.w | one) as $q | $text | contains($q) | not then "N\($n): the issue does not hold these words: \($m.w)" else empty end')"
  [ -z "$problems" ] || die 10 "$problems"
  founded "$1"
  bash "$REVIEW" scan "$brief" || exit $?
  bash "$REVIEW" guard "$D/guard.start" || exit $?
  section "$brief" Needs | jq -Rn --slurpfile w "$D/view.json" '[inputs | capture("^[-*] N[0-9]+: \"(?<words>.*)\"[[:space:]]*$") | . + {maintainer: false}]
    + [$w[0].contests[] | {words: .text, maintainer: true}] | to_entries | map({id: "N\(.key + 1)"} + .value)' > "$D/split-needs.json"
  { echo "## Needs"; echo
    jq -r '.[] | "- \(.id): \"\(.words)\"\(if .maintainer then " (asked of the split itself: it cannot be left out; of two such needs that contradict each other, the later holds)" else "" end)"' "$D/split-needs.json"
    local s; for s in Touched "Drafts and superseded" Commit; do printf '\n## %s\n' "$s"; section "$brief" "$s"; done; } > "$D/split-brief.md"
  numbers
  jq -n --argjson n "$1" --arg c "$(git rev-parse HEAD)" --arg u "$(last_contest)" --argjson h "$(printf '%s' "$HELD" | jq -Rn '[inputs | select(. != "")]')" \
    '{issue: $n, commit: $c, contest: $u, held: $h, calls: []}' > "$D/split-state.json"
  echo "bp: brief of the split accepted, $(jq length "$D/split-needs.json") need(s), in $D"
  open_split "$2"
}

# ---- what each call is given -------------------------------------------------------------------------
split_role() { # <what the designer does>
  cat <<TXT
You $1 of the product whose repository is your working directory. You are
read-only and change nothing. You design no solution.

You are not a reviewer. AGENTS.md, at the repository root, is written for reviewers. Its rules on never
writing and never reading secrets apply to you. Its rules about reviewing do not: findings and their
priorities, what blocks, approve or block, and the output format it names.

- Work from this input and from the files in your working directory. Open no other directory, no web
  page, no issue and no pull request.
- A behaviour found in the code is a fact, never an approved business rule. A draft or a superseded
  document is not a source.
- Wherever a source is asked for, give one, in one of two forms: a path relative to the repository root
  and the heading or the identifier read there, <path>#<section>; or the number of a need, N1.
- This input holds read markers, lines of their own of the form read-marker- and ten digits: copy every
  one into read_markers, in order, and no other.
- Answer with one JSON document that follows the output schema, with no code fence and no text around it.

What a Business Process is: one actor starts it, with an intention of their own, through one trigger, and
it ends with an outcome of its own, which somebody can observe. Count those outcomes.
- Steps that only make sense one after the other for one outcome are one process. The statuses of one
  thing are its states. A screen, a channel, a means or the lack of a network is not a process.
- Two outcomes that different actors seek, or that the same actor seeks at different times for different
  reasons, are two processes, even when they touch the same thing.
- An existing process that already gives the outcome is changed, never doubled.
- Neither the size of the work nor the convenience of the code is a reason to split or to join.
- What the feature only relies on is not a process of the list, unless a need asks for it.
TXT
}
split_rules_of_list() { cat <<'TXT'
Rules of the list, which a script checks:
- each process: a title, its actor, its trigger, its outcome; changes, the existing process it changes
  (one of EXISTING PROCESSES), or null when it is new; the numbers of the needs it carries, at least one;
  the processes of this list that must exist before it can be lived, and why, without a cycle;
- each need is carried by one process or more, or is in left_out with its reason: it is no business of a
  process, for example, or it is asked elsewhere. Never both;
- no two processes with the same actor, trigger and outcome;
- goal: the process that carries the feature's own goal, the one the feature is asked for;
- questions: the business questions met that no active source answers, each with its process. They do not
  stop the split and you do not settle them.
TXT
}
split_context() {
  part BRIEF "$D/split-brief.md"
  git ls-tree --name-only "$BASE" -- "$DIR/" | grep -E '/BP-[0-9]{3}-[^/]*$' > "$D/split-existing.md" || echo "None." > "$D/split-existing.md"
  part "EXISTING PROCESSES" "$D/split-existing.md"
}
split_input() { # <name>, on stdout
  case "$1" in
    split-proposal-*)
      split_role "say which Business Processes one feature holds"; cat <<'TXT'

TASK. From the needs of the brief, say which Business Processes this feature holds: one, or several. The
brief quotes the needs word for word and says what the feature touches; read those files, the active
decisions and the existing processes before you answer. When a need or a document names a way to split,
it is not a decision: judge it.

TXT
      split_rules_of_list; echo; cat "$HERE/derivation-rules.md"; split_context ;;
    split-common)
      split_role "write one split from two proposals, for one feature"; cat <<'TXT'

TASK. Two proposals, A and B, say which Business Processes the feature of the brief holds, and differ.
Write the one version that holds best: it may be A, B, a mix, or a third one. Neither is yours to defend.
Where they differ, settle it by evidence, in this order: the needs, the active decisions, the facts of
the repository, what a Business Process is. Never by preference, nor by taking the middle.
In taken, say for each proposal what you take from it, what you leave, and why, with the evidence. Keep the
business questions of both that still hold. answers is empty.

TXT
      split_rules_of_list; echo; cat "$HERE/derivation-rules.md"; split_context
      jq 'del(.read_markers)' "$D/split-proposal-claude.json" > "$D/split-a.json"; part "PROPOSAL A" "$D/split-a.json"
      jq 'del(.read_markers)' "$D/split-proposal-codex.json" > "$D/split-b.json"; part "PROPOSAL B" "$D/split-b.json" ;;
    split-verdict|split-last-verdict)
      split_role "judge the split of one feature into Business Processes"; cat <<'TXT'

TASK. Say whether the version below holds, or give its defects. A defect is one of these, and nothing else:
- need_not_carried: a need is not carried, although a process claims it or left_out sets it aside;
- decision_contradicted: an active decision is contradicted;
- false_fact: a fact that the version rests on is false;
- not_a_process: a process has no actor, trigger or outcome of its own, or two of them are states or steps
  of one process;
- dependency: a dependency is missing, or circular.
Each defect has one source that shows it. What you would rather have, a better title, another order or a
split that is as good is a preference: it goes in remarks, and counts for nothing. Look for no defect to
have one: a version that holds is the best answer.
With a defect, give in split your own complete split, one that has none. Without any, the verdict is holds
and split is null.

TXT
      split_rules_of_list; echo; cat "$HERE/derivation-rules.md"
      if [ "$1" = split-last-verdict ]; then cat <<'TXT'

This is the last verdict. The version was revised after the first one, whose defects are given below; answers
says, for each, what was corrected or why it is no defect. In resolutions, say for each defect X1, X2 ...
whether it is resolved, and why: evidence that answers it resolves it. Then list in defects those that still
stand, with their number in of, and what the revision itself broke, with "revision" in of. Nothing else is
judged again.
TXT
        split_context; part "VERSION TO JUDGE" "$D/split-common-2.json"
        jq '{defects: .defects}' "$D/split-verdict-1.json" > "$D/split-first.json"; part "FIRST VERDICT" "$D/split-first.json"
      else echo; echo "This is the first verdict: resolutions is empty, and of is null."; split_context; part "VERSION TO JUDGE" "$D/split-common-1.json"; fi ;;
    split-revision)
      split_role "revise the split of one feature into Business Processes, once"; cat <<'TXT'

TASK. The verdict below gives the defects of the version below, and a complete split that would have none.
Return the whole version, revised. For each defect X1, X2 ..., one entry in answers: corrected, with what you
changed; or not corrected, with the evidence that it is no defect and its source. Open each source before you
answer. Nobody defends a version: take the complete split, wholly or in part, when it is right. Change nothing
that no defect calls for. taken says what this version still takes from proposals A and B.

TXT
      split_rules_of_list; echo; cat "$HERE/derivation-rules.md"; split_context
      part VERSION "$D/split-common-1.json"; part VERDICT "$D/split-verdict-1.json" ;;
  esac
  refusal "$1"
}
split_schema() { case "$1" in split-proposal-*) echo "$HERE/split.schema.json" ;; split-common|split-revision) echo "$HERE/split-common.schema.json" ;; *) echo "$HERE/split-verdict.schema.json" ;; esac; }

# ---- what an output may not say ------------------------------------------------------------------------
# sources <file> <jq: "<where>\t<source>" per line>: each one that is neither a need nor a file with its section
sources() {
  local at s path commit; commit="$(jq -r .commit "$D/split-state.json")"
  while IFS=$'\t' read -r at s; do
    if [[ "$s" =~ ^N[0-9]+$ ]]; then jq -e --arg s "$s" 'any(.[]; .id == $s)' "$D/split-needs.json" > /dev/null || echo "$at: its source $s is no need of the brief"; continue; fi
    path="${s%%#*}"
    if [ "$path" = "$s" ] || ! [[ "${s#*#}" =~ [^[:space:]] ]]; then echo "$at: its source is neither <path>#<section> nor the number of a need: \"$s\""
    elif [ "$(git cat-file -t "$commit:$path" 2> /dev/null)" != blob ]; then echo "$at: its source $path is no file of the repository"; fi
  done < <(jq -r "$2" "$1")
}
split_problems() { # <name> <output>
  local first=null same=false
  case "$1" in
    split-proposal-*) sq -r --argjson n "$(needs)" --argjson h "$(held)" 'include "split"; problems($n; $h)' "$2" ;;
    split-common|split-revision)
      [ "$1" = split-common ] || first="$(jq -c '[.defects[].id]' "$D/split-verdict-1.json")"
      sq -r --argjson n "$(needs)" --argjson h "$(held)" --argjson first "$first" 'include "split"; problems($n; $h),
        (if ([.taken[].from] | sort) != ["A", "B"] then "taken: one entry for A and one for B are needed" else empty end),
        (.taken[] | select(.took | blank) | "taken from \(.from): it does not say what"),
        (.taken[] | select((.left | blank | not) and (.why_left | blank)) | "left of \(.from): without why"),
        ([.answers[].defect] as $got
         | if $first == null then (if ($got | length) > 0 then "answers: there is no verdict to answer yet" else empty end)
           else (($first - $got)[] | "\(.): no answer"), (($got - $first)[] | "\(.): not a defect of the verdict"),
                ($got | group_by(.)[] | select(length > 1) | "\(.[0]): answered twice"),
                (.answers[] | select(.how | blank) | "\(.defect): it does not say how") end)' "$2"
      sources "$2" '.answers[] | select(.corrected | not) | "\(.defect)\t\(.source // "")"' ;;
    *)
      if [ "$1" = split-last-verdict ]; then
        first="$(jq -c '[.defects[].id]' "$D/split-verdict-1.json")"
        same="$(jq -n --slurpfile a "$D/split-common-1.json" --slurpfile b "$D/split-common-2.json" '[$a[0], $b[0]] | map({processes, goal, left_out}) | .[0] == .[1]')"
      fi
      sq -r --argjson n "$(needs)" --argjson h "$(held)" --argjson first "$first" --argjson same "$same" \
         --argjson size "$(jq '.processes | length' "$D/split-common-$([ "$1" = split-verdict ] && echo 1 || echo 2).json")" 'include "split";
        ([.resolutions[] | select(.resolved | not) | .defect]) as $stand | [.defects[].of] as $of
        | (if .verdict == "holds" and (.defects | length) > 0 then "the verdict is holds, with a defect" else empty end),
          (if .verdict == "holds" and .split != null then "the verdict is holds, with another split: what is only preferred goes in remarks" else empty end),
          (if .verdict == "defects" and (.defects | length) == 0 then "the verdict is defects, with no defect: a remark counts for nothing" else empty end),
          (if (.defects | length) > 0 then (if .split == null then "defects without a complete split" else .split | problems($n; $h) | "its complete split: \(.)" end) else empty end),
          (.defects | to_entries[] | "defect \(.key + 1)" as $at | .value
            | (if .what | blank then "\($at): it does not say what is wrong" else empty end),
              (.processes[] | select(. < 1 or . > $size) | "\($at): there is no process \(.) in the version judged")),
          (if $first == null then (if (.resolutions | length) > 0 or any($of[]; . != null) then "a first verdict resolves no defect: resolutions is empty, and of is null" else empty end)
           else [.resolutions[].defect] as $got
             | (($first - $got)[] | "\(.): no resolution"), (($got - $first)[] | "\(.): not a defect of the first verdict"),
               ($got | group_by(.)[] | select(length > 1) | "\(.[0]): resolved twice"),
               (.resolutions[] | select(.why | blank) | "\(.defect): it does not say why"),
               (($stand - $of)[] | "\(.): not resolved, and not among the defects"),
               ($of[] | select(IN($stand[], "revision") | not) | "a defect of \(tojson): only one that is not resolved, or \"revision\", is judged again"),
               (if $same and any($of[]; . == "revision") then "a defect of \"revision\", when the revision changed nothing" else empty end) end)' "$2"
      sources "$2" '.defects | to_entries[] | "defect \(.key + 1)\t\(.value.source | gsub("[\t\n]"; " "))"' ;;
  esac
}
keep_split() { # <name> <output>; 0 kept, 5 refused
  local name="$1" out="$2" problems
  validated "$name" "$out" "$(split_schema "$name")" || return $?
  out="$D/$CALL.kept.json"
  problems="$(split_problems "$name" "$out")" || die 2 "the output of $name cannot be checked"
  sendable "$name" "$out" "$problems" || return $?
  case "$name" in split-common) FILE=split-common-1.json ;; split-revision) FILE=split-common-2.json ;; split-verdict) FILE=split-verdict-1.json ;; split-last-verdict) FILE=split-verdict-2.json ;; *) FILE="$name.json" ;; esac
  case "$name" in
    *verdict) # each defect has a number: that of the first verdict, or the next one
      jq --argjson from "$([ "$name" = split-verdict ] && echo 0 || jq '.defects | length' "$D/split-verdict-1.json")" '
        .defects |= (reduce .[] as $d ({n: $from, out: []}; if $d.of != null and $d.of != "revision" then .out += [{id: $d.of} + $d] else .n += 1 | .out += [{id: "X\(.n)"} + $d] end) | .out)' "$out" > "$D/$FILE" ;;
    *) cp -- "$out" "$D/$FILE" ;;
  esac
  echo "bp: $name accepted, $FILE"
}

# ---- the calls -------------------------------------------------------------------------------------------
split_name() { # <claude|codex> <call> -> NAME
  case "$1:$2" in
    claude:proposal|codex:proposal) NAME="split-proposal-$1" ;;
    claude:common|claude:revision|codex:verdict|codex:last-verdict) NAME="split-$2" ;;
    *) die 2 "not a call to ${1^} for a split: $2" ;;
  esac
}
split_allow() { # <name> <claude|codex>
  local want="$1"
  [ "$(made "$2")" -lt "$SPLIT_MAX" ] || die 12 "at most $SPLIT_MAX calls to ${2^} for one split, and they are made"
  if [ "$(last "$1" status)" = started ]; then
    [ "$2" = codex ] || die 12 "$1 waits for its output: run accept, without the file when the subagent gave nothing"
    end "$1" failed; die 12 "$1 was cut short before its end: it counts as failed, and is not made again"
  fi
  # The two proposals are made in any order, side by side when that suits; everything else has its turn.
  case "$1" in split-proposal-*) [ "$(sent "$1")" = open ] && return 0 ;; esac
  [ "$(split_step | cut -f1)" = "$want" ] || die 12 "$1 is not the next step"
}
split_announce() { echo "bp: call $(made "$2") of at most $SPLIT_MAX to ${2^} for this split$([ "$(refusals "$1")" -eq 0 ] || echo ", $1 asked once more after a refusal")"; }

split_prepare() { # <dir> <call>
  local box rc=0 NAME
  split_name claude "$2"; open_split "$1"; setup; unchanged; split_allow "$NAME" claude; begin "$NAME" claude
  box="$(mktemp -d "$(dirname "$D")/bp-input.XXXXXXXX")"
  split_input "$NAME" > "$box/input.md"; part "OUTPUT SCHEMA" "$(split_schema "$NAME")" >> "$box/input.md"; mark_input "$box/input.md"
  bash "$REVIEW" scan "$box/input.md" || { rc=$?; end "$NAME" failed; exit "$rc"; }
  echo "input: $box/input.md"; echo "output: $D/$CALL.json"; split_announce "$NAME" claude
  trap - EXIT
}
split_accept() { # <dir> <call> [options]
  local NAME out
  split_name claude "$2"; open_split "$1"; shift 2; setup; reported "$@"
  [ "$(last "$NAME" status)" = started ] || die 12 "no $NAME call is waiting for its output"
  unchanged; CALL="bp-${NAME%-claude}-c$(last "$NAME" attempt)-claude"; out="$D/$CALL.json"
  if ! grep -qs '[^[:space:]]' "$out"; then
    echo "It gave no output." > "$D/$NAME.refused"; end "$NAME" refused "$(measured "$NAME" "$out")"; die 5 "$NAME REFUSED: it gave no output"
  fi
  settle "$NAME" "$out" "$(measured "$NAME" "$out")" failed
}
split_codex() { # <dir> <call>
  local NAME
  split_name codex "$2"; open_split "$1"; setup; unchanged; split_allow "$NAME" codex; begin "$NAME" codex
  split_input "$NAME" > "$D/$CALL.in"; mark_input "$D/$CALL.in"; split_announce "$NAME" codex
  ask_codex "$NAME" "$(split_schema "$NAME")"
}

# ---- what comes next, and the result -----------------------------------------------------------------------
sent() { if accepted "$1"; then echo kept; elif ended "$1"; then echo ended; else echo open; fi; } # <name>
standing() { if accepted split-last-verdict; then echo "$D/split-verdict-2.json"; else echo "$D/split-verdict-1.json"; fi; }
version() { if accepted split-revision; then echo "$D/split-common-2.json"; else echo "$D/split-common-1.json"; fi; }

# split_step: the name of the next call, "settle", "none", or "result", a tab, where the split comes from
# (both, claude, codex, common), a tab, its file, a tab, how it was reached.
split_step() {
  local a b f
  a="$(sent split-proposal-claude)"; b="$(sent split-proposal-codex)"
  result() { printf 'result\t%s\t%s\t%s\n' "$1" "$2" "$3"; }
  [ "$a" != open ] || { echo split-proposal-claude; return; }
  [ "$b" != open ] || { echo split-proposal-codex; return; }
  case "$a:$b" in
    ended:ended) echo none; return ;;
    ended:*) result codex "$D/split-proposal-codex.json" "It is Codex's proposal: Claude did not take part."; return ;;
    *:ended) result claude "$D/split-proposal-claude.json" "It is Claude's proposal: Codex did not take part."; return ;;
  esac
  if jq -en --slurpfile a "$D/split-proposal-claude.json" --slurpfile b "$D/split-proposal-codex.json" '[$a[0], $b[0]] | all(.[]; .processes | length == 1) and .[0].processes[0].changes == .[1].processes[0].changes' > /dev/null; then
    result both "$D/split-proposal-claude.json" "Claude and Codex each proposed it alone, and agree."; return
  fi
  case "$(sent split-common)" in
    open) echo split-common; return ;;
    ended) # two proposals that passed the checks, and nobody to join them: the smaller, else that of the model that answers
      if [ "$(jq '.processes | length' "$D/split-proposal-claude.json")" -lt "$(jq '.processes | length' "$D/split-proposal-codex.json")" ]; then a=claude; else a=codex; fi
      result "$a" "$D/split-proposal-$a.json" "It is ${a^}'s proposal, taken without a common version, which Claude did not give."; return ;;
  esac
  case "$(sent split-verdict)" in
    open) echo split-verdict; return ;;
    ended) result common "$D/split-common-1.json" "It is the common version that Claude wrote from both proposals: Codex did not take part in its verdict."; return ;;
  esac
  if [ "$(jq -r .verdict "$D/split-verdict-1.json")" = holds ]; then result common "$D/split-common-1.json" "It is the common version of the proposals of Claude and Codex, in which Codex found no defect."; return; fi
  [ "$(sent split-revision)" != open ] || { echo split-revision; return; }
  if accepted split-revision; then
    [ "$(sent split-last-verdict)" != open ] || { echo split-last-verdict; return; }
    if accepted split-last-verdict && [ "$(jq -r .verdict "$D/split-verdict-2.json")" = holds ]; then
      result common "$D/split-common-2.json" "It is the common version of the proposals of Claude and Codex, revised once, in which Codex found no defect left."; return; fi
  fi
  [ -f "$D/split-settled.json" ] || { echo settle; return; }
  # The rule of the defects that still stand
  f="$(jq -r '[.[].finding] | "\(map(select(. == "confirmed")) | length) \(map(select(. == "not_established")) | length)"' "$D/split-settled.json")"
  a="${f% *}"; b="${f#* }"
  local own="It is Codex's complete split, taken in place of the common version" short="$( ! ended split-revision || echo " Claude did not give the revision."; ! ended split-last-verdict || echo " Codex did not give the last verdict.")"
  jq '.split' "$(standing)" > "$D/split-complete.json"
  if [ "$a" -gt 0 ]; then result codex "$D/split-complete.json" "$own: $a of its defects confirmed at the source.$short"
  elif [ "$b" -eq 0 ]; then result common "$(version)" "It is the common version of the proposals of Claude and Codex: no defect still standing was confirmed at its source.$short"
  elif [ "$(jq '.processes | length' "$D/split-complete.json")" -lt "$(jq '.processes | length' "$(version)")" ]; then
    result codex "$D/split-complete.json" "$own because it has fewer processes: no defect was confirmed at the source, and $b could not be established.$short"
  else result common "$(version)" "It is the common version of the proposals of Claude and Codex: no defect was confirmed at the source, and $b could not be established.$short"; fi
}

split_after() { # on exit: says what comes next, and writes the result when there is one
  local rc=$? step from file how
  trap - EXIT; set +e
  IFS=$'\t' read -r step from file how <<< "$(split_step)"
  case "$step" in
    settle) echo "bp: defects still standing:"; jq -r '.defects[] | "- \(.id) (\(.kind), \(.source)): \(.what | gsub("[[:space:]]+"; " "))"' "$(standing)"; echo "split: next, settle, the session" ;;
    split-*) case "$step" in *-claude|*-common|*-revision) from=Claude ;; *) from=Codex ;; esac
      step="${step#split-}"; step="${step%-claude}"; step="${step%-codex}"; [ "$step" != common ] || step="common version"
      echo "split: next, ${step//-/ }, $from" ;;
    none) echo "split: none: neither model gave a proposal that can be kept. The next run starts again" ;;
    result) [ -f "$D/split-result.json" ] || conclude "$from" "$file" "$how" || exit 2
      sq -r 'include "split"; "split: result, \(count_of(.processes | length; "process"; "processes")). \(.how)"' "$D/split-result.json" ;;
    *) echo "split: its state cannot be read" >&2; [ "$rc" -ne 0 ] || rc=2 ;;
  esac
  exit "$rc"
}

or_null() { if [ -f "$1" ]; then echo "$1"; else echo null > "$D/null.json"; echo "$D/null.json"; fi; }
conclude() { # <from> <file> <how>: split-result.json, and split.md when there are several processes
  local names; names="$(for n in split-proposal-claude split-common split-revision; do ! ended "$n" || echo Claude; done; for n in split-proposal-codex split-verdict split-last-verdict; do ! ended "$n" || echo Codex; done)"
  sq --arg from "$1" --arg how "$3" --argjson needs "$(needs)" --argjson missing "$(jq -Rnc '[inputs | select(. != "")] | unique' <<< "$names")" --argjson n "$(jq .issue "$D/split-state.json")" \
     --slurpfile other "$(or_null "$D/split-proposal-codex.json")" --slurpfile v "$(or_null "$(version)")" --slurpfile stand "$(or_null "$(standing)")" --slurpfile found "$(or_null "$D/split-settled.json")" '
    . as $r | (if $from == "both" then .questions + $other[0].questions else .questions end) as $q
    | {issue: $n, processes: (.goal as $g | .processes | to_entries | map(.value + {issue: (if .key + 1 == $g then $n else null end)})), goal, needs: $needs, left_out,
       questions: ($q | to_entries | map({id: "C-Q\(.key + 1)"} + .value)),
       # A defect names processes of the version judged. The split may be the other one: there, the
       # processes that carry the same needs.
       unestablished: [($found[0] // [])[] | select(.finding == "not_established") as $f | $stand[0].defects[] | select(.id == $f.defect) | . as $d
         | ([$d.processes[] as $k | $v[0].processes[$k - 1].needs[]] + [$d.source | select(test("^N[0-9]+$"))]) as $on
         | ([range($r.processes | length) | select($r.processes[.].needs | any(.[]; IN($on[]))) | . + 1]) as $by
         | {id, kind, what, source, read: $f.read,
            processes: (if $from == "common" and ($d.processes | length) > 0 then $d.processes elif ($by | length) > 0 then $by else [range($r.processes | length) | . + 1] end)}],
       missing: $missing, from: $from, how: $how}' "$2" > "$D/split-result.tmp" && mv "$D/split-result.tmp" "$D/split-result.json" || return 1
  [ "$(jq '.processes | length' "$D/split-result.json")" -gt 1 ] || return 0
  local limit; for limit in 4000 1200 300; do
    render_split "$limit" > "$D/split.md" || return 1
    [ "$(jq -Rs length "$D/split.md")" -gt 60000 ] || break
  done
  rendered "$D/split.md" "the record of the split"
}

CALLS_TABLE='def n: if . == null then "not read" else tostring end;
  def split_calls: .calls[] | "| split, \(.name | sub("^split-"; "") | sub("-(claude|codex)$"; "") | gsub("-"; " ") | if . == "common" then "common version" else . end), \(if .by == "codex" then "Codex" else "Claude" end) | \(.model | n) | \(.effort | n) | \(.tokens | n) | \(.seconds | n) | \(.status) |";'
CALLS_HEAD=$'| Call | Model | Effort | Tokens | Seconds | Status |\n| --- | --- | --- | --- | --- | --- |'

# Every text of a model goes on one line, and is cut only when the whole would pass the limit of a comment
# (65536 characters): the record must always be posted. What the next run reads, in the last line, is whole.
render_split() { # <characters of one text>
  sq -r --argjson limit "$1" --arg head "$CALLS_HEAD" --slurpfile s "$D/split-state.json" --slurpfile c1 "$(or_null "$D/split-common-1.json")" --slurpfile c2 "$(or_null "$D/split-common-2.json")" \
     --slurpfile v1 "$(or_null "$D/split-verdict-1.json")" --slurpfile v2 "$(or_null "$D/split-verdict-2.json")" --slurpfile found "$(or_null "$D/split-settled.json")" 'include "split"; '"$CALLS_TABLE"'
    def hidden: "<!-- design-bp: \(tojson | gsub(">"; "\\u003e") | gsub("<"; "\\u003c")) -->";
    def short: one | gsub("\\|"; "\\|") | if length > $limit then .[:$limit] + "…" else . end;
    def said: short | if test("[.!?…]$") then . else . + "." end;
    def words: {confirmed: "confirmed", not_confirmed: "not confirmed", not_established: "not established"}[.];
    . as $r | ($c2[0] // $c1[0]) as $c
    | "BP split: \(.processes | length) processes", "",
      "\(.how) Nothing is asked here. A comment that begins with `Split:` and your own words, before the decision file of this issue, has the next run split again.", "",
      "| | Process | Actor | Trigger | Outcome | New or changed | Needs | Depends on | Issue |", "| --- | --- | --- | --- | --- | --- | --- | --- | --- |",
      (.processes | to_entries[] | .key as $k | .value
        | "| \($k + 1) | \(.title | short) | \(.actor | short) | \(.trigger | short) | \(.outcome | short) | \(.changes // "new") | \(.needs | join(", ")) | \(.depends_on | if length == 0 then "none" else map("\(.process): \(.why | short)") | join("; ") end) | \(if $k + 1 == $r.goal then "this one" else "to open" end) |"),
      "", "## Needs", "", (.needs[] | "- \(.id): \"\(.words | one)\""),
      (.left_out[] | "- Left out, \(.need): \(.reason | said)"),
      "", "## What came from each model", "",
      (if .from == "claude" or .from == "both" then "- Claude: the whole split." elif $c == null or .from == "codex" then "- Codex: the whole split." else empty end),
      (if $c == null then empty else $c.taken[] | "- \(if .from == "A" then "Claude" else "Codex" end)\(if $r.from == "codex" then ", in the common version" else "" end): \(.took | said)\(if .left | blank then "" else " Left: \(.left | said) Why: \(.why_left | said)" end)" end),
      (.missing[] | "- \(.) did not take part in every step."),
      "", "## Defects, and how each was settled", "",
      ([($v1[0].defects // [])[], (($v2[0].defects // [])[] | select(.of == "revision"))]
        | if length == 0 then "None." else .[] | . as $d
          | ([($v2[0].resolutions // [])[] | select(.defect == $d.id and .resolved)][0]) as $ok | ([($c2[0].answers // [])[] | select(.defect == $d.id)][0]) as $a | ([($found[0] // [])[] | select(.defect == $d.id)][0]) as $f
          | "- \($d.id) (\($d.kind | gsub("_"; " ")), \($d.source | short)): \($d.what | said) \(if $ok then "\(if $a.corrected then "Corrected" else "Answered" end): \($a.how | said) Codex accepts it: \($ok.why | said)" elif $f then "Checked at its source, \($f.finding | words): \($f.read | said)" else "" end)" end),
      "", "## Calls", "", $head, ($s[0] | split_calls), "",
      (del(.missing) + {missing} | hidden)' "$D/split-result.json"
}

cmd_settle() { # <dir> <checks.json>
  local problems
  open_split "$1"
  [ "$(split_step)" = settle ] || die 12 "no defect waits to be checked"
  jq -e 'type == "array"' "$2" > /dev/null 2>&1 || die 2 "not a list: [{defect, finding, read}]: $2"
  problems="$(sq -r --slurpfile s "$(standing)" 'include "split"; [$s[0].defects[].id] as $want | [.[].defect] as $got
    | (($want - $got)[] | "\(.): not checked"), (($got - $want)[] | "\(.): no such defect stands"),
      ($got | group_by(.)[] | select(length > 1) | "\(.[0]): checked twice"),
      (.[] | (if .finding | IN("confirmed", "not_confirmed", "not_established") | not then "\(.defect): finding is confirmed, not_confirmed or not_established, not \(.finding)" else empty end),
             (if .read | blank then "\(.defect): it does not say what was read" else empty end))' "$2")" || die 2 "$2 does not have the form that the header of bp.sh gives"
  refuse "$problems"
  bash "$REVIEW" scan "$2" || exit $?
  jq '[.[] | {defect, finding, read}]' "$2" > "$D/split-settled.json"
}

# ---- the issues of the processes, and the next one -----------------------------------------------------------
recorded() { # the record of this issue's split, still to be followed
  [ "$(v .split)" != null ] || die 12 "no split is recorded on this issue: bp.sh post comes first"
  [ "$(v .contested)" = false ] || die 12 "the maintainer contests the split: it is made again first"
  followed
}
try() { # <what> <gh api arguments>...: what GitHub refuses is named, and does not end the run
  local what="$1" err; shift
  err="$(gh api "$@" 2>&1 > /dev/null)" || { REFUSED="$REFUSED${REFUSED:+$'\n'}refused: $what: $(tail -1 <<< "$err" | cut -c1-200)"; return 0; }
}

point() { # <the issue split> <the issue that existed> <process> <the split>: says there, once, where it comes from
  local seen
  seen="$(list "repos/$REPOSITORY/issues/$2/comments?per_page=100" | jq --arg agent "$AGENT" --arg maintainer "$MAINT" -f "$HERE/view.jq")" || die 2 "cannot read the comments of #$2"
  ! jq -e --argjson n "$1" '.origins | index($n) != null' <<< "$seen" > /dev/null || return 0
  jq -r --argjson n "$1" --argjson k "$3" --arg url "$(v .split.url)" '"BP origin: this issue carries a process of #\($n)", "",
    "#\($n) was split into \(.processes | length) Business Processes, and this issue, which existed already, carries number \($k), \(.processes[$k - 1].title | gsub("[[:space:]]+"; " ")) (record: \($url)). Its title, body, labels and parent are left as they are.", "",
    "<!-- design-bp: \({split_from: $n} | tojson) -->"' <<< "$4" > "$D/origin-$2.md"
  send "$2" "$D/origin-$2.md"
}
unusable() { # <n>: why this issue cannot be named as one that is open; nothing when it can
  local e
  if ! e="$(gh api "repos/$REPOSITORY/issues/$1" 2> "$D/given.err")"; then
    grep -qE 'HTTP (404|410)' "$D/given.err" || die 2 "cannot read issue #$1: $(tail -1 "$D/given.err")"
    echo "#$1 does not exist"; return
  fi
  jq -r --argjson i "$1" 'if .number != $i then "#\($i) is now another issue, \(.html_url)" elif has("pull_request") then "#\($i) is a pull request" elif .state != "open" then "#\($i) is closed" else empty end' <<< "$e"
}
blocked_by() { # <issue> <the issue that blocks it>: GitHub's own link, once
  local blocked id
  blocked="$(gh api --paginate "repos/$REPOSITORY/issues/$1/dependencies/blocked_by?per_page=100" --jq '.[].number' 2> /dev/null || true)"
  ! grep -qxF -- "$2" <<< "$blocked" || return 0
  id="$(gh api "repos/$REPOSITORY/issues/$2" --jq .id)" || die 2 "cannot read #$2"
  try "#$1 blocked by #$2" "repos/$REPOSITORY/issues/$1/dependencies/blocked_by" -F "issue_id=$id"
}

cmd_issues() { # <issue> <dir> <issues.json>
  local n="$1" mine known k p e num id given pool had opened="" title body label parent repo_labels dep said="" REFUSED="" dropped="" out
  number "$n"; setup; outside "$2"; mkdir -p "$D"; look "$n"; in_mode explore; recorded
  jq -e '.issues | type == "array"' "$3" > /dev/null 2>&1 || die 2 "not {issues: [...]}: $3"
  refuse "$(sq -r --slurpfile w "$D/view.json" 'include "split"; $w[0].split.data as $d
    | [.issues[].process] as $got
    | ([$d.processes | to_entries[] | select(.value.issue == null) | .key + 1] - $got | .[] | "process \(.): no issue is given for it"),
      ($got | group_by(.)[] | select(length > 1) | "process \(.[0]): given twice"),
      (.issues[] | . as $e | .process as $k | "process \($k)" as $at
        | if $k == $d.goal then "\($at): this issue keeps it"
          elif ($k | type) != "number" or $k < 1 or $k > ($d.processes | length) then "\($at): not in the split"
          elif .issue != null then
            (if (.issue | type) != "number" or .issue < 1 or .issue != (.issue | floor) then "\($at): issue is the number of an issue"
             elif $d.processes[$k - 1].issue | . != null and . != $e.issue then "\($at): the record names #\($d.processes[$k - 1].issue), not #\($e.issue)"
             else $d.processes | to_entries[] | select(.key + 1 != $k and .value.issue == $e.issue and .key + 1 != $d.goal) | "#\($e.issue): the record gives it to process \(.key + 1)" end),
            (if any(.title, .body, .type, .parent, (.labels // [] | .[]); . != null) then "\($at): an existing issue is given by its number alone, and nothing of it is changed" else empty end)
          elif .title | blank then "\($at): no title"
          else (if .searched | blank then "\($at): it does not say what was searched among the open issues" else empty end),
               (if .not_carried | blank then "\($at): it does not say why no open issue carries it" else empty end) end),
      ([.issues[] | select(.issue != null)] | group_by(.issue)[] | select(length > 1) | "#\(.[0].issue): given for processes \(map(.process) | join(" and "))")' "$3")"
  refuse "$(sq -r --slurpfile w "$D/view.json" --argjson labels "$(get issues.labels)" --argjson n "$n" 'include "split"; $w[0].split.data as $d
    | .issues[] | select(.issue == null) | .process as $k | "process \($k)" as $at | (.body // "" | gsub("(?m)^[[:space:]]*>[[:space:]]?"; "") | one) as $body
    | ($d.processes[$k - 1].needs[] as $id | $d.needs[] | select(.id == $id) | select((.words | one) as $q | $body | contains($q) | not) | "\($at): its body does not quote \(.id), word for word: \(.words | one)"),
      (if $body | test("#\($n)(?![0-9])") | not then "\($at): its body does not name the issue it comes from, #\($n)" else empty end),
      (if .parent != null and (.parent | type) != "number" then "\($at): parent is the number of an issue, or null" else empty end),
      (.labels // [] | .[] | . as $l | select(any($labels[]; . == $l or (endswith("*") and (rtrimstr("*") as $x | $l | startswith($x)))) | not) | "\($at): the profile does not let the agents set the label \($l)")' "$3")"
  # The issues that exist already: each is read before anything is written. One that the record names is not
  # judged again: it may be closed since.
  given="$(jq -c --slurpfile w "$D/view.json" '[.issues[] | select(.issue != null) | select($w[0].split.data.processes[.process - 1].issue == null) | {process, issue}]' "$3")"
  while IFS= read -r num; do
    if [ "$num" = "$n" ]; then said="$said${said:+$'\n'}#$num is the issue that was split"; continue; fi
    e="$(unusable "$num")" || exit $?
    [ -z "$e" ] || said="$said${said:+$'\n'}$e"
  done < <(jq -r '.[].issue' <<< "$given")
  refuse "$said"
  # Everything is scanned before anything is opened.
  while IFS= read -r k; do
    jq -r --argjson k "$k" '.issues[] | select(.process == $k) | .title, "", .body' "$3" > "$D/issue-$k.scan"
    bash "$REVIEW" scan "$D/issue-$k.scan" > /dev/null || { e=$?; echo "bp: the issue of process $k is not opened, and nothing is" >&2; exit "$e"; }
    unwithheld "$D/issue-$k.scan"
  done < <(jq -r '.issues[] | select(.issue == null) | .process' "$3")
  repo_labels="$(list "repos/$REPOSITORY/labels?per_page=100" | jq -c 'map(.name)')" || exit $?

  # Issues that an earlier run opened from this one: the agent's alone, by the mark of their last line
  mine="$(list "repos/$REPOSITORY/issues?state=all&creator=$(jq -rn --arg a "$AGENT" '$a | @uri')&per_page=100")" || exit $?
  mine="$(jq -c --arg a "$AGENT" --argjson n "$n" '[.[] | select(.user.login == $a and (has("pull_request") | not)) | . as $i
    | ((.body // "" | gsub("\r"; "") | [scan("(?m)^<!-- design-bp: (.*) -->$")[0]] | last // "null") | fromjson? // null) as $m
    | select($m != null and $m.split_from? == $n) | {number: $i.number, state: $i.state, process: $m.process}] | sort_by(.number)' <<< "$mine")"
  opened="$(jq -r '.[].number' <<< "$mine")"   # those whose labels, type and parent are set below: no other issue is edited
  # Beside them, the issues that existed and that an earlier record of this split names, while they are open
  pool="$mine"
  while IFS= read -r num; do
    e="$(gh api "repos/$REPOSITORY/issues/$num" --jq '{state}')" || die 2 "cannot read issue #$num, which an earlier split names"
    pool="$(jq -c --argjson i "$num" --argjson e "$e" --slurpfile w "$D/view.json" 'if $e.state == "open" then . + [$w[0].named[] | select(.number == $i) + $e] else . end' <<< "$pool")"
  done < <(jq -r --argjson p "$pool" --argjson n "$n" '.split.data.processes as $d | .named[].number | select(. != $n and (IN($p[].number) | not) and (IN($d[].issue) | not))' "$D/view.json")
  had="$(v -c '[.split.data.processes[].issue]')"
  known="$(v -c '.split.data' | jq -c --argjson g "$given" 'reduce $g[] as $e (.; .processes[$e.process - 1].issue = $e.issue)')"
  while IFS= read -r k; do
    p="$(jq -c --argjson k "$k" '.processes[$k - 1]' <<< "$known")"; num="$(jq -r '.issue // empty' <<< "$p")"
    if [ -n "$num" ]; then
      if jq -e --argjson i "$num" 'index($i) != null' <<< "$had" > /dev/null; then echo "process $k: #$num, already named by the record"
      else echo "process $k: #$num, which existed already"; fi
    else
      num="$(sq -r --argjson p "$p" --argjson d "$known" 'include "split"; [$d.processes[].issue] as $used | [.[] | select(.number | IN($used[]) | not) | select(.process | same_process($p))][0].number // empty' <<< "$pool")"
      if [ -n "$num" ]; then
        if grep -qxF -- "$num" <<< "$opened"; then echo "process $k: #$num, already opened by an earlier run ($(jq -r --argjson i "$num" '.[] | select(.number == $i) | .state' <<< "$pool"))"
        else echo "process $k: #$num, which existed already, and which an earlier split names"; fi
      else
        { jq -r --argjson k "$k" '.issues[] | select(.process == $k) | .body | sub("[[:space:]]+$"; "")' "$3"; echo
          jq -r --argjson n "$n" '{split_from: $n, process: {title, actor, trigger, outcome, changes}} | "<!-- design-bp: \(tojson | gsub(">"; "\\u003e") | gsub("<"; "\\u003c")) -->"' <<< "$p"; } > "$D/issue-$k.md"
        title="$(jq -r --argjson k "$k" '.issues[] | select(.process == $k) | .title | gsub("[[:space:]]+"; " ")' "$3")"
        out="$(gh api "repos/$REPOSITORY/issues" -f "title=$title" -F "body=@$D/issue-$k.md" --jq '"\(.number)\t\(.html_url)"')" || die 2 "the issue of process $k could not be opened. Run the same command again: it uses those already opened"
        num="${out%%$'\t'*}"; opened="$opened"$'\n'"$num"; echo "process $k: #$num opened, ${out#*$'\t'}"
      fi
      known="$(jq -c --argjson k "$k" --argjson i "$num" '.processes[$k - 1].issue = $i' <<< "$known")"
    fi
  done < <(jq -r '.goal as $g | .processes | to_entries[] | select(.key + 1 != $g) | .key + 1' <<< "$known")

  # Labels, type, parent and dependencies: what is missing is added, nothing is taken away. An issue that
  # existed gets its dependencies alone, and one comment by which it finds its place when it is run.
  while IFS= read -r k; do
    num="$(jq -r --argjson k "$k" '.processes[$k - 1].issue' <<< "$known")"
    if ! grep -qxF -- "$num" <<< "$opened"; then point "$n" "$num" "$k" "$known"; continue; fi
    e="$(jq -c --argjson k "$k" '[.issues[] | select(.process == $k)][0] // {}' "$3")"
    while IFS= read -r label; do
      [ -n "$label" ] || continue
      # GitHub's documentation does not say what adding an unknown label does: it is never sent.
      if jq -e --arg l "$label" 'index($l) != null' <<< "$repo_labels" > /dev/null; then try "label \"$label\" on #$num" "repos/$REPOSITORY/issues/$num/labels" -f "labels[]=$label"
      else REFUSED="$REFUSED${REFUSED:+$'\n'}refused: label \"$label\" on #$num: the repository has none of that name"; fi
    done < <(jq -r '.labels // [] | .[]' <<< "$e")
    title="$(jq -r '.type // empty' <<< "$e")"; [ -z "$title" ] || try "type \"$title\" on #$num" -X PATCH "repos/$REPOSITORY/issues/$num" -f "type=$title"
    parent="$(jq -r '.parent // empty' <<< "$e")"
    id="$(gh api "repos/$REPOSITORY/issues/$num" --jq .id)" || die 2 "cannot read #$num"
    if [ -n "$parent" ] && ! gh api "repos/$REPOSITORY/issues/$num/parent" > /dev/null 2>&1; then try "parent #$parent of #$num" "repos/$REPOSITORY/issues/$parent/sub_issues" -F "sub_issue_id=$id"; fi
  done < <(jq -r '.goal as $g | .processes | to_entries[] | select(.key + 1 != $g) | .key + 1' <<< "$known")
  while IFS=$'\t' read -r num dep; do
    [ -n "$num" ] || continue
    blocked_by "$num" "$dep"
  done < <(jq -r '.processes as $p | $p[] | .issue as $i | .depends_on[] | "\($i)\t\($p[.process - 1].issue)"' <<< "$known")
  dropped="$(jq -r --argjson d "$known" --argjson n "$n" '[$d.processes[].issue] as $used | .[] | select(.state == "open" and (.number | IN($used[]) | not)) | "dropped: #\(.number), \(.process.title | gsub("[[:space:]]+"; " ")): the split no longer has it. It is left open: closing it is the maintainer'"'"'s"' <<< "$pool")"
  [ -z "$REFUSED" ] || echo "$REFUSED"; [ -z "$dropped" ] || echo "$dropped"

  # The record, the same comment, now names each issue
  v .split.body | jq -Rrs --argjson d "$known" --arg notes "$REFUSED${dropped:+${REFUSED:+$'\n'}$dropped}" '
    def hidden: "<!-- design-bp: \(tojson | gsub(">"; "\\u003e") | gsub("<"; "\\u003c")) -->";
    gsub("\r"; "") | sub("\n## Issues\n[\\s\\S]*$"; "\n") | split("\n") | map(select(startswith("<!-- design-bp: ") | not)
      | if test("^\\| [0-9]+ \\| .* \\| to open \\|$") then (capture("^\\| (?<k>[0-9]+) ").k | tonumber) as $k | sub("to open \\|$"; "#\($d.processes[$k - 1].issue) |") else . end)
    | join("\n") | sub("\n+$"; "") | ., "", (if $notes == "" then empty else "## Issues", "", ($notes | split("\n")[] | "- \(.)"), "" end), ($d | hidden)' > "$D/split-record.md"
  bash "$REVIEW" scan "$D/split-record.md" > /dev/null || exit $?
  unwithheld "$D/split-record.md"
  gh api -X PATCH "repos/$REPOSITORY/issues/comments/$(v .split.id)" -F "body=@$D/split-record.md" > /dev/null \
    || die 2 "the issues are opened, and the record could not name them. Run the same command again: it uses them"
  echo "bp: the record names every issue, $(v .split.url)"
}

cmd_next() { # <issue> <dir>
  local n="$1" left k num mode data
  number "$n"; setup; outside "$2"; mkdir -p "$D"; look "$n"; in_mode explore; recorded
  data="$(v -c .split.data)"
  jq -e 'all(.processes[]; .issue != null)' <<< "$data" > /dev/null || die 12 "a process of the split has no issue yet: bp.sh issues comes first"
  left="$(jq -c '[range(.processes | length) | . + 1]' <<< "$data")"
  while :; do
    k="$(sq -r --argjson left "$left" 'include "split"; next_of($left) // empty' <<< "$data")"
    [ -n "$k" ] || die 2 "no process is left to design, and this issue still has none"
    num="$(jq -r --argjson k "$k" '.processes[$k - 1].issue' <<< "$data")"
    [ "$num" != "$n" ] || break
    mode="$(view "$num" | jq -r .mode)" || die 2 "cannot read #$num"
    [ "$mode" = done ] || break
    left="$(jq -c --argjson k "$k" '. - [$k]' <<< "$left")"   # designed already: nothing waits for it any more
  done
  jq -r --argjson k "$k" --argjson n "$n" '.processes[$k - 1] | "next: process \($k), \(.title | gsub("[[:space:]]+"; " ")), #\(.issue)\(if .issue != $n then ": another issue than #\($n), to work on in a new directory" else "" end)"' <<< "$data"
}
