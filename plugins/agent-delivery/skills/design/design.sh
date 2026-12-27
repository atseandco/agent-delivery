#!/usr/bin/env bash
# The mechanical part of the design skill (issue #11): what the two designers are given, what they
# may answer, the version both sign, the outcome of each choice and the record. SKILL.md says when
# each command runs; this file only says what each one does. No model takes part in any of it.
#
#   design.sh dir     [<issue>] [--low-quota]
#       makes a new place for one design and prints "directory: <dir>", the <dir> of the other commands.
#       Before it, what is left of the second reviewer's quota is said, on lines "quota: ", with the work that
#       claude-agent holds for the product on this computer (fix-issue's codex-quota.sh, atseandco/agent-delivery#72).
#       Too little left: nothing is made, exit 16, unless --low-quota asks for it. Not known: said, and refuses nothing.
#       It outlives the session and a restart of the computer, which a scratchpad and /tmp may not: a
#       design on hold is all in it. It is <place>/design, where <place> is a new directory, readable by
#       its owner only, in ${AGENT_DESIGNS_DIR:-${XDG_STATE_HOME:-~/.local/state}/agent-delivery/designs}/
#       <owner>__<name>/; the inputs of the Claude designer go beside <dir>, in <place>. Nothing removes
#       it: a design that is no longer needed is removed by hand, <place> whole.
#   design.sh brief   <dir> <local|structural> <brief.md> [<issue>]
#       starts a design in <dir>, outside the repository. The brief holds exactly the sections
#       "## Need", "## What must be true at the end", "## Constraints", "## Active decisions" and
#       "## Commit" (the full SHA of HEAD), and optionally "## Choices" (a line per choice,
#       "- D1: ..."), none empty.
#   design.sh prepare <dir> <answer|proposal|revision>
#       a call to the Claude designer: writes its input and prints "input: <file>", to name in the
#       subagent's prompt, and "output: <file>", where its final message goes, verbatim.
#   design.sh accept  <dir> <answer|proposal|revision> [--model <id>] [--tokens <n>] [--seconds <n>]
#       checks that output and keeps it; the options are what Claude Code reported for the call.
#   design.sh codex   <dir> <answer|verdict|last-verdict>
#       a call to Codex, through fix-issue's review.sh ask: writes its input, checks its output and
#       keeps it. It lasts up to minutes_per_codex_review.
#   design.sh resume  <dir>
#       takes up a design, on hold or between two calls: checks that every accepted file is the one that
#       was accepted and that the work tree is the one of the design's commit, then prints "design: next, ",
#       the one step that is next. Only the maintainer asks for it. When the work tree is on another
#       commit, it says which one the design needs and how to go back to it, and changes nothing.
#   design.sh facts   <dir> <facts.md>
#       the checks made between the first answers and the proposal, each with its source.
#   design.sh record  <dir>
#       the outcome of each choice (<dir>/outcome.json) and the record: complete in
#       <dir>/record.md, and as the two comments that post sends, <dir>/record-1.md (what is
#       decided) and <dir>/record-2.md (its details), with the size of each.
#   design.sh post    <dir>
#       computes the record again, scans it, and posts it on the design's issue as two comments, or
#       prints it whole when the design has none. Both are measured before either is posted. When
#       only the first could be posted, the same command posts the second alone.
#
# Order and limits: both answers, the facts, the proposal, the verdict; then, at level structural
# and only when a choice fails, one revision and one last verdict. At most four calls at level local
# and six at level structural, plus one repeat of a refused output: each named call whose output is
# refused is asked once more, with the reason; a second refusal ends it. A Codex call that fails is
# not made again.
#
# On hold (issue #39): a Codex call that ends in 6 without any answer is unavailable, not failed. It is
# not counted, and the design waits, for as long as it takes: the command says what Codex reported, the
# calls done and the line that the maintainer types. Until `resume`, the same call is refused (12). An
# answer that Codex gave before its error makes the call a failed one, as before: nobody asks again when
# there is something to read. While the last verdict is on hold, `record` works, on the first version;
# once recorded, the design is not taken up.
#
# Exit: 0 done; 2 usage, or a failed post with nothing posted by it; 3 a secret-shaped value; 4 the
# work tree changed since the design began, or is on another commit; 5 an output refused, with the reason; 6 Codex
# unavailable, the design on hold when it gave no answer; 7 the validator failed; 8 the call exceeded its bound; 9 a path of the repository in
# an input; 10 the brief lacks something, to ask the maintainer before any call; 11 the brief, the
# facts or an accepted output changed, the signature is void; 12 the call is not allowed now (order,
# limit, second refusal, or on hold until resume), the record is not due yet, or it is already posted; 13 a part of the
# record is too long for a comment, nothing was posted; 14 the record is posted, its details are not;
# 15 the record holds a point that is withheld (withheld.sh of fix-issue), nothing was posted.

set -euo pipefail

HERE="$(cd "$(dirname "$(realpath "$0")")" && pwd)"
REVIEW="$HERE/../fix-issue/review.sh"
COMMENT_MAX=65536 # characters GitHub accepts in one comment

die() { echo "design: $2" >&2; exit "$1"; }
command -v jq > /dev/null 2>&1 || die 2 "jq is required"
REPO="${CLAUDE_PROJECT_DIR:-$(git rev-parse --show-toplevel 2> /dev/null || true)}"
[ -n "$REPO" ] || die 2 "not inside a git work tree"
REPO="$(realpath "$REPO")"

CALL_PREFIX=design
ON_HOLD=say_hold
# The state of the calls, their order of refusal and repeat, and what both skills do with an output
. "$HERE/calls.sh"

# ---- state ------------------------------------------------------------------------------------
# <dir>/state.json: level, issue, commit, brief_sha256, facts_sha256 once the facts are kept, posted
# {record, details} (their URLs), and one entry per call: {n, name, by, attempt, status: started |
# accepted | refused | failed | unavailable, file, sha256, model, effort, tokens, seconds, exit}; an
# unavailable one also has ended, reported and reset (calls.sh), and resumed, the time it was taken up.
open_dir() { # <dir> -> D, LEVEL, LIMIT
  D="$(realpath -m -- "$1")"
  jq -e '(.level | type) == "string" and (.brief_sha256 | type) == "string"' "$D/state.json" > /dev/null 2>&1 \
    || die 2 "no design in $D: give it an accepted brief first"
  LEVEL="$(jq -r .level "$D/state.json")"
  if [ "$LEVEL" = local ]; then LIMIT=4; else LIMIT=6; fi
}
# Every accepted file is still the one that was accepted. A proposal is what both designers sign, and
# it rests on the brief and the facts.
intact() { # [facts]: leaves the facts out, when they are about to be replaced
  local file want
  while IFS=$'\t' read -r file want; do
    [ -n "$file" ] || continue
    [ -f "$D/$file" ] && [ "$(sha "$D/$file")" = "$want" ] && continue
    case "$file" in
      proposal-*) die 11 "$file changed after it was accepted (sha256 is no longer $want): the signature is void" ;;
      *) die 11 "$file changed after it was accepted: the signature is void" ;;
    esac
  done < <(jq -r --arg skip "${1:-}" '["brief.md", .brief_sha256 // "none"],
    (if .facts_sha256 != null and $skip != "facts" then ["facts.md", .facts_sha256] else empty end),
    (.calls[] | select(.status == "accepted") | [.file, .sha256]) | @tsv' "$D/state.json")
}

# Is the call allowed now? Sets NEED, the files it needs, on the way.
allow() { # <name>
  local name="$1" used left base=0 b status
  used="$(count)"; left=$((LIMIT - used)); status="$(last "$name" status)"
  case "$status" in
    accepted) die 12 "$name is already accepted: a call is made once" ;;
    failed) die 12 "$name failed, and is not made again" ;;
    unavailable)
      [ ! -f "$D/record.md" ] || die 12 "already recorded, without $name: $D/record.md"
      [ -n "$(last "$name" resumed)" ] || die 12 "on hold: Codex was unavailable for $name. Only the maintainer takes it up, by typing: $(take_up)" ;;
  esac
  ! ended "$name" || die 12 "$name was refused twice: it is not asked again"
  case "$name" in
    answer-claude|answer-codex) ;;
    proposal)
      accepted answer-claude && accepted answer-codex || die 12 "the proposal comes after both first answers"
      [ -n "$(jq -r '.facts_sha256 // empty' "$D/state.json")" ] || die 12 "the proposal comes after the checks: design.sh facts <dir> <file>" ;;
    verdict) accepted proposal || die 12 "the verdict comes after the proposal" ;;
    revision)
      [ "$LEVEL" = structural ] || die 12 "level local has no revision"
      accepted verdict || die 12 "the revision comes after the verdict"
      [ -n "$(failed_choices)" ] || die 12 "no choice failed: nothing to revise"
      [ "$left" -ge 2 ] || die 12 "limit of $LIMIT calls at level $LEVEL: $used made, too few left for a revision and its verdict" ;;
    last-verdict)
      [ "$LEVEL" = structural ] || die 12 "level local has no last verdict"
      accepted revision || die 12 "the last verdict comes after the revision" ;;
  esac
  for b in answer-claude answer-codex proposal verdict; do
    ! ended "$b" || die 12 "$b has ended without an accepted output: the design cannot finish"
    accepted "$b" || base=$((base + 1))
  done
  if [ "$left" -lt 1 ] || [ "$left" -lt "$base" ]; then
    die 12 "limit of $LIMIT calls at level $LEVEL: $used made, $base needed to finish"
  fi
}

# ---- a place for a design, and a design on hold ---------------------------------------------------
cmd_dir() { # [<issue>] [--low-quota]
  local issue="" base key place a low=() said rc=0
  for a in "$@"; do case "$a" in --low-quota) low=(--low-quota) ;; *) [ -z "$issue" ] || die 2 "usage: design.sh dir [<issue>] [--low-quota]"; issue="$a" ;; esac; done
  case "$issue" in *[!0-9]*) die 2 "issue must be a number: $issue" ;; esac
  base="$(realpath -m -- "${AGENT_DESIGNS_DIR:-${XDG_STATE_HOME:-$HOME/.local/state}/agent-delivery/designs}")"
  case "$base/" in "$REPO"/*) die 2 "refused, inside the repository: $base" ;; esac
  key="$(jq -r '.repository | select(type == "string" and test("^[A-Za-z0-9._-]+/[A-Za-z0-9._-]+$")) | sub("/"; "__")' \
    "${AGENT_PROFILE:-$REPO/.claude/agent-profile.json}" 2> /dev/null)" || key=""
  base="$base/${key:-$(basename "$REPO")}"
  # A design takes several calls to the second reviewer: what is left of its quota is said before anything is made
  said="$(bash "$HERE/../fix-issue/codex-quota.sh" check ${low[@]+"${low[@]}"} ${key:+--repository "${key/__//}"} 2>&1)" || rc=$?
  [ -z "$said" ] || sed 's/^/quota: /' <<< "$said"
  [ "$rc" -ne 16 ] || die 16 "nothing made: too little is left of the second reviewer's quota for a design. Only the maintainer starts it all the same, in his own words: design.sh dir${issue:+ $issue} --low-quota"
  mkdir -p "$base" && place="$(mktemp -d "$base/${issue:-brief}-$(date +%Y%m%d)-XXXXXX")" || die 2 "cannot make a directory in $base"
  echo "directory: $place/design"
}

take_up() { case "$D" in *[[:space:]]*) echo "/agent-delivery:design \"$D\"" ;; *) echo "/agent-delivery:design $D" ;; esac; }
titled() { # <name>: "answer, Codex"
  case "$1" in *-claude|proposal|revision) echo "${1%-claude}, Claude" ;; *) echo "${1%-codex}, Codex" ;; esac
}
say_hold() { # <name>: what the maintainer reads when Codex gave no answer
  local done_ reset
  done_="$(jq -r '(.facts_sha256 != null) as $facts
    | [.calls[] | select(.status == "accepted") | "\(.name | sub("-(claude|codex)$"; "")) (\(if .by == "codex" then "Codex" else "Claude" end))"]
    | (if $facts then (index("proposal (Claude)") // length) as $i | .[:$i] + ["facts"] + .[$i:] else . end)
    | if length == 0 then "nothing yet" else join(", ") end' "$D/state.json")"
  reset="$(last "$1" reset)"
  echo
  echo "design: ON HOLD, not ended: Codex was unavailable for this call ($(titled "$1")) and gave no answer."
  echo "design: Codex reported: $(last "$1" reported)"
  if [ -n "$reset" ]; then echo "design: Codex gives the reset at $reset, in this computer's time zone"; else echo "design: Codex gives no time for the reset"; fi
  echo "design: done, and not made again: $done_"
  echo "design: the call without an answer is not counted: $(count) of $LIMIT calls made"
  echo "design: nobody makes this call again before the maintainer types this line, in a new session or in this one while its time bound allows:"
  take_up
  if [ "$1" = last-verdict ]; then
    echo "design: or, without waiting, the record on the first version, whose failed choices stay open; the design is then not taken up any more:"
    printf '%s record %s\n' "$HERE/design.sh" "$D"
  fi
}

next_call() { # the one step that is next, whatever stopped the design
  local n
  for n in answer-claude answer-codex; do accepted "$n" || { echo "$n"; return; }; done
  [ -n "$(jq -r '.facts_sha256 // empty' "$D/state.json")" ] || { echo facts; return; }
  for n in proposal verdict; do accepted "$n" || { echo "$n"; return; }; done
  if [ "$(last last-verdict status)" = unavailable ]; then echo last-verdict; else next_step; fi
}

cmd_resume() { # <dir>
  local n next commit head
  open_dir "$1"
  [ -z "$(posted record)" ] || die 12 "already posted: $(posted record). There is nothing to take up"
  [ ! -f "$D/record.md" ] || die 12 "already recorded: $D/record.md. There is nothing to take up"
  intact
  while IFS= read -r n; do
    ! ended "$n" || die 12 "$n has ended without an accepted output: this design is not on hold, and is not taken up"
    [ "$(last "$n" status)" != started ] || die 12 "$n was started, and its end is not known: this design is not on hold, and is not taken up"
  done < <(jq -r '[.calls[].name] | unique[]' "$D/state.json")

  commit="$(jq -r .commit "$D/state.json")"; head="$(git -C "$REPO" rev-parse HEAD 2> /dev/null || true)"
  if [ "$head" != "$commit" ]; then
    echo "design: this design rests on the commit $commit, and the work tree is on ${head:-no commit}. Nothing was changed."
    echo "design: in a clone whose work tree is clean, type:"
    git -C "$REPO" cat-file -e "$commit^{commit}" 2> /dev/null || echo "git fetch origin $commit"
    echo "git switch --detach $commit"
    echo "design: then, in a session of that clone:"
    take_up
    exit 4
  fi
  unchanged

  next="$(next_call)"
  if [ "$(last "$next" status)" = unavailable ]; then
    update --arg n "$next" --argjson at "$(date +%s)" '(.calls | map(.name) | rindex($n)) as $i | .calls[$i].resumed = $at'
  fi
  echo "design: taken up, level $LEVEL, $(count) of $LIMIT calls made, in $D"
  case "$next" in
    facts) echo "design: next, facts, the session (section 3)" ;;
    record) echo "design: next, record (section 7)" ;;
    *) echo "design: next, $(titled "$next") (section $(case "$next" in answer-*) echo 2 ;; proposal) echo 4 ;; verdict) echo 5 ;; *) echo 6 ;; esac))" ;;
  esac
}

# ---- the brief --------------------------------------------------------------------------------
END_STATE="What must be true at the end"
section() { awk -v h="## $2" '$0 == h { on = 1; next } /^## / { on = 0 } on' "$1"; }

cmd_brief() { # <dir> <level> <brief> [<issue>]
  local level="$2" brief="$3" issue="${4:-}" s text missing="" extra head
  D="$(realpath -m -- "$1")"
  case "$level" in local|structural) ;; *) die 2 "level must be local or structural: $level" ;; esac
  case "$issue" in *[!0-9]*) die 2 "issue must be a number: $issue" ;; esac
  case "$D/" in "$REPO"/*) die 2 "refused, inside the repository: $D" ;; esac
  [ -f "$brief" ] || die 2 "no such brief: $brief"
  [ ! -e "$D/state.json" ] || die 2 "$D already holds a design: use another directory"

  for s in Need "$END_STATE" Constraints "Active decisions" Commit; do
    text="$(section "$brief" "$s" | tr -s '[:space:]' ' ' | sed 's/^[ *-]*//; s/[ .]*$//')"
    # A placeholder is not an answer. "None" is one for the constraints and the decisions only.
    if [ -z "$text" ] || grep -qixE '\?+|tbd|todo|unknown|to be (defined|confirmed|decided)|n/a|\.+' <<< "$text" \
       || { [ "$s" = "$END_STATE" ] && grep -qixE 'none|nothing' <<< "$text"; }; then
      missing="$missing${missing:+, }\"## $s\""
    fi
  done
  [ -z "$missing" ] || die 10 "the brief does not give $missing: find it in the sources, or ask the maintainer before any call"
  extra="$(grep -E '^## ' "$brief" | grep -vxE "## (Need|$END_STATE|Constraints|Active decisions|Commit|Choices)" | paste -sd, - || true)"
  [ -z "$extra" ] || die 10 "the brief holds other sections, and a solution already envisaged does not belong in it: $extra"
  head="$(git -C "$REPO" rev-parse HEAD)" || die 2 "the repository has no commit"
  section "$brief" Commit | grep -qwF -- "$head" || die 10 "\"## Commit\" does not give the full SHA of HEAD, $head"

  bash "$REVIEW" scan "$brief" || exit $?
  mkdir -p "$D"
  bash "$REVIEW" guard "$D/guard.start" || exit $?
  cp -- "$brief" "$D/brief.md"
  jq -n --arg brief "$(sha "$D/brief.md")" --arg level "$level" --arg issue "$issue" --arg commit "$head" \
    '{level: $level, issue: (if $issue == "" then null else ($issue | tonumber) end), commit: $commit, brief_sha256: $brief, calls: []}' > "$D/state.json"
  echo "design: brief accepted, level $level, in $D"
}

# ---- the inputs -------------------------------------------------------------------------------
# A call starts from files, never from a conversation: each input holds all it needs. The first
# answers' input tells of one designer only, so that neither learns that there is another answer.
rules() { # <role>
  cat <<EOF
You are $1 of one decision of the repository in your working directory. You design: you are
read-only and change nothing.

You are not a reviewer. AGENTS.md, at the repository root, is written for reviewers. Its rules on
never writing and never reading secrets apply to you. Its rules about reviewing do not: findings and
their priorities, what blocks, approve or block, and the output format it names.

- CLAUDE.md at the repository root, and the decisions it leads to, hold for what you design. Read a
  decision before you rely on it, not its title only.
- Work from this input and from the files in your working directory. Open no other directory, no web
  page, no issue and no pull request, and look nowhere for how this subject was settled elsewhere.
- Cite files by their path relative to the repository root, never by an absolute path.
- The brief describes the need. If it seems to call for a particular solution, that is not a decision.
- This input holds read markers, lines of their own of the form read-marker- and ten digits: copy
  every one into read_markers, in order, and no other.
- Be brief: a decision (a solution or a replacement included) in at most 150 words,
  any other field in at most 60. This is guidance: never drop a fact, a figure or a limit to meet it.
- Answer with one JSON document that follows the output schema, with no code fence and no text around it.
EOF
}
task_answer() {
  rules "the designer"
  cat <<'EOF'

TASK. Design a solution to the brief below, from the need and the constraints alone. Give your
solution, the most serious alternative, what would make your solution wrong, and the facts to check
that could change it. Answer each question of the schema plainly: what the real problem is and whether
its complexity can be removed; whether a standard capability, or one already in the repository, solves
it; what you would do from scratch; whether it is reasonable for a team of one; whether this choice
will serve as a model for later ones. Prefer the simplest solution that reaches what must be true at
the end. If the subject holds several separate choices, give one solution for each. If a rule of the
business is missing, say so: never guess it.
EOF
  part BRIEF "$D/brief.md"
}
task_proposal() {
  rules "a co-designer"
  cat <<EOF

TASK. Write the one proposal that both designers can sign, from the brief, the two first answers and
the facts checked since. The level is $LEVEL. Neither answer is yours to defend: take what is best in
each, and a third solution is welcome when it is better than both. Sort the points: agreement,
complement, fact checked, trade-off. When the two answers disagree, settle it by the end state, the
constraints, the active decisions and the facts, in that order.

- Split what can be settled separately into choices D1, D2 ..., with the brief's identifiers when it
  gives some, so that one choice left open does not hold the others. Do not split one choice in two.
- For each choice, say how what must be true at the end is reached. If it is not reached, say so with
  reached false: it cannot be signed, and that is better than a claim that does not hold.
- State figures. A figure the brief asks for and does not give is yours to choose, with its reason,
  unless it is a rule of the business.
- maintainer_question is only for an answer the maintainer alone can give, of one of the schema's
  kinds. An unknown business rule is asked, never guessed. A technical question is yours to settle.
- safest_option is what to do meanwhile if the choice stayed open.
- revision is null.
EOF
  part BRIEF "$D/brief.md"; part "ANSWER A" "$D/answer-claude.json"; part "ANSWER B" "$D/answer-codex.json"
  part "FACTS CHECKED" "$D/facts.md"
}
task_verdict() { # <proposal> <choices asked, one per line>
  rules "a co-designer"
  cat <<EOF

TASK. Give your verdict on the proposal below, on this exact version, for each of these choices and no
other: $(paste -sd, - <<< "$2" | sed 's/,/, /g').

You judge the approach, as an architect who must sign it to move on, not details:
- agreed: you would build it this way.
- agreed_with_checks: the approach stands. Each defect that can be corrected without changing the
  approach becomes a check, with the criterion that shows it is met. The checks are followed to the
  code review: nothing you write there is lost.
- approach_fails: what must be true at the end is not reached, a constraint or an active decision is
  broken, or a fact the choice rests on is false. Name which, give the evidence, and write a full
  replacement for that choice. A preference, a detail, a missing precision or a better wording is never
  approach_fails: it is a check, or nothing.

A choice whose end_state says reached false cannot be agreed. maintainer_question is only for an answer
the maintainer alone can give, of one of the schema's kinds; repeat the proposal's when you agree that
it is the maintainer's.

Copy this value into proposal_sha256: it names the version you sign.
proposal sha256: $(sha "$1")
EOF
}
input_for() { # <name>: the input, on stdout
  local asked
  case "$1" in
    answer-*) task_answer ;;
    proposal) task_proposal ;;
    verdict)
      asked="$(jq -r '.choices[].id' "$D/proposal-1.json")"
      task_verdict "$D/proposal-1.json" "$asked"
      part BRIEF "$D/brief.md"; part "FACTS CHECKED" "$D/facts.md"; part PROPOSAL "$D/proposal-1.json" ;;
    revision)
      rules "a co-designer"
      cat <<EOF

TASK. Revise the proposal below, once. The approach of these choices failed, for the reasons and with
the replacement the verdict gives: $(failed_choices | paste -sd, - | sed 's/,/, /g').

- Return each of them, with the replacement taken, wholly or in part, or your own solution. Say in
  revision whether the replacement is taken, and why. Nobody defends their version: take the
  replacement when it reaches what must be true at the end and yours did not.
- The other choices are agreed. Do not return them, unless your revision truly changes one: it is
  then judged again.
- Use the identifiers of the proposal, and no new one.
EOF
      part BRIEF "$D/brief.md"; part "FACTS CHECKED" "$D/facts.md"; part PROPOSAL "$D/proposal-1.json"; part VERDICT "$D/verdict-1.json" ;;
    last-verdict)
      asked="$(asked_again)"
      task_verdict "$D/proposal-2.json" "$asked"
      cat <<'EOF'

This is the last verdict. The proposal was revised after the first one, given below: each choice that
had failed says in revision whether the replacement was taken, and why. Judge what is written now. The
choices you are not asked about are agreed and stay as they were.
EOF
      part BRIEF "$D/brief.md"; part "FACTS CHECKED" "$D/facts.md"; part PROPOSAL "$D/proposal-2.json"; part "FIRST VERDICT" "$D/verdict-1.json" ;;
  esac
  refusal "$1"
}
build_input() { # <name> <claude|codex> <file>, marked, its markers in <dir>/<CALL>.markers
  local schema
  schema="$(schema_of "$1")"
  { input_for "$1"
    # Codex gets the schema through --output-schema; the Claude designer reads it here.
    [ "$2" = codex ] || part "OUTPUT SCHEMA" "$schema"
  } > "$3"
  mark_input "$3"
}
schema_of() {
  case "$1" in answer-*) echo "$HERE/answer.schema.json" ;; proposal|revision) echo "$HERE/proposal.schema.json" ;; *) echo "$HERE/verdict.schema.json" ;; esac
}

# ---- what an output may not say ----------------------------------------------------------------
# Choices whose approach the first verdict found failing, and, after the revision, the choices the
# last verdict answers: those, and an agreed one that the revision changed.
failed_choices() { jq -r '.verdicts[] | select(.verdict == "approach_fails") | .choice' "$D/verdict-1.json"; }
asked_again() {
  jq -r --slurpfile one "$D/proposal-1.json" --slurpfile v "$D/verdict-1.json" '
    ($one[0].choices | map({key: .id, value: del(.revision)}) | from_entries) as $before
    | ([$v[0].verdicts[] | select(.verdict == "approach_fails") | .choice]) as $failed
    | .choices[] | select((.id | IN($failed[])) or (del(.revision) != $before[.id])) | .id' "$D/proposal-2.json"
}

BLANK='def blank: test("[^[:space:]]") | not;
  def question($at): .maintainer_question | select(. != null) | select(.question | blank) | "\($at): an empty maintainer question";'

problems_answer() {
  jq -r "$BLANK"'
    (if (.solutions | length) == 0 then "no solution" else empty end),
    (.solutions[] | select((.solution | blank) or (.alternative | blank) or (.wrong_if | blank))
      | "\(.choice): the solution, its alternative and what would make it wrong are all needed")' "$1"
}
problems_proposal() { # <output> <proposal|revision>
  local want=""
  if [ "$2" = proposal ]; then
    want="$(section "$D/brief.md" Choices | grep -oE '^[-* ]*\**D[1-9][0-9]*' | grep -oE 'D[0-9]+' || true)"
    jq -r "$BLANK"'(if (.problem | blank) then "the problem is empty" else empty end),
      (.choices[] | select(.revision != null) | "\(.id): revision is null in a first proposal")' "$1"
  else
    want="$(failed_choices)"
    jq -r --slurpfile one "$D/proposal-1.json" --arg want "$want" "$BLANK"'($want | split("\n")) as $failed
      | .choices[] | . as $c
      | (if .id | IN($one[0].choices[].id) then empty else "\(.id): not a choice of the proposal" end),
        (if (.id | IN($failed[])) and (.revision == null or (.revision.why | blank))
           then "\(.id): the revision does not say whether the replacement is taken, and why" else empty end)' "$1"
  fi
  jq -r --arg want "$want" "$BLANK"'
    (if (.choices | length) == 0 then "no choice" else empty end),
    ([.choices[].id] | group_by(.)[] | select(length > 1) | "\(.[0]): given twice"),
    (([$want | split("\n")[] | select(. != "")] - [.choices[].id])[] | "\(.): missing"),
    (.choices[] | . as $c
     | (if .id | test("^D[1-9][0-9]*$") then empty else "\(.id): not an identifier D1, D2 ..." end),
       (if (.title | blank) or (.decision | blank) then "\(.id): no title or no decision" else empty end),
       (if .end_state.how | blank then "\(.id): does not say how the end state is reached, or why it is not" else empty end),
       (if (.safest_option.option | blank) or (.safest_option.trade_off | blank) then "\(.id): no safest option with its trade-off" else empty end),
       question(.id))' "$1"
}
problems_verdict() { # <output> <proposal> <choices asked>
  jq -r --arg sha "$(sha "$2")" --arg asked "$3" --slurpfile p "$2" "$BLANK"'
    ([$asked | split("\n")[] | select(. != "")]) as $asked
    | ([.verdicts[].choice]) as $got
    | ($p[0].choices | map({key: .id, value: .}) | from_entries) as $choice
    | (if .proposal_sha256 == $sha then empty else "it carries the sha256 \(.proposal_sha256), not \($sha): it is not a verdict on this version" end),
      (($asked - $got)[] | "\(.): no verdict"),
      (($got - $asked) | unique[] | "\(.): not asked; a choice already agreed is not reopened"),
      ($got | group_by(.)[] | select(length > 1) | "\(.[0]): answered twice"),
      (.verdicts[] | . as $v | .choice as $id
       | (if .verdict == "approach_fails" then
            (if .failure == null then "\($id): approach_fails without its failure"
             else (.failure
               | (if .broken | blank then "\($id): approach_fails without naming what is broken" else empty end),
                 (if .evidence | blank then "\($id): approach_fails without evidence" else empty end),
                 (if .replacement | blank then "\($id): approach_fails without a replacement" else empty end)) end)
          else
            (if .failure != null then "\($id): \(.verdict) with a failure" else empty end),
            (if .maintainer_question != null then empty
             elif $choice[$id].end_state.reached == false then "\($id): \(.verdict), but the proposal says that its end state is not reached"
             elif .end_state_reached | not then "\($id): \(.verdict), but the verdict says that its end state is not reached"
             else empty end),
            (if .verdict == "agreed" and (.checks | length) > 0 then "\($id): agreed with a check, which is agreed_with_checks" else empty end),
            (if .verdict == "agreed_with_checks" and (.checks | length) == 0 then "\($id): agreed_with_checks without a check" else empty end)
          end),
         (.checks[] | select((.title | blank) or (.criterion | blank)) | "\($id): a check without its title or its criterion"),
         question($id))' "$1"
}

# Checks an output and keeps it as <file>: read markers taken out, since they belong to the call,
# and absolute paths of the repository or of Codex's copy made relative, since no input may hold one.
keep() { # <name> <output>; 0 kept, 5 refused
  local name="$1" out="$2" problems file
  validated "$name" "$out" "$(schema_of "$name")" || return $?
  out="$D/$CALL.kept.json"
  case "$name" in
    answer-*)     file="$name.json";     problems="$(problems_answer "$out")" ;;
    proposal)     file=proposal-1.json;  problems="$(problems_proposal "$out" proposal)" ;;
    revision)     file=proposal-2.json;  problems="$(problems_proposal "$out" revision)" ;;
    verdict)      file=verdict-1.json;   problems="$(problems_verdict "$out" "$D/proposal-1.json" "$(jq -r '.choices[].id' "$D/proposal-1.json")")" ;;
    last-verdict) file=verdict-2.json;   problems="$(problems_verdict "$out" "$D/proposal-2.json" "$(asked_again)")" ;;
  esac
  sendable "$name" "$out" "$problems" || return $?
  if [ "$name" = revision ]; then # the agreed choices are the first version's, to the byte
    jq --slurpfile r "$out" '($r[0].choices | map({key: .id, value: .}) | from_entries) as $new
      | .choices |= map($new[.id] // .)' "$D/proposal-1.json" > "$D/$file"
  else
    cp -- "$out" "$D/$file"
  fi
  FILE="$file"
  echo "design: $name accepted, $file sha256 $(sha "$D/$file")"
}

# ---- the calls ---------------------------------------------------------------------------------
claude_name() { case "$1" in answer) echo answer-claude ;; proposal|revision) echo "$1" ;; *) die 2 "not a call to the Claude designer: $1" ;; esac; }

announce() { # <name>
  local again=""
  [ "$(refusals "$1")" -eq 0 ] || again=", $1 asked once more after a refusal"
  echo "design: call $(count) of $LIMIT at most$again"
}

cmd_prepare() { # <dir> <call>
  local name box
  name="$(claude_name "$2")" || exit $?
  open_dir "$1"; intact; unchanged; allow "$name"
  begin "$name" claude
  # The input lies outside the design's directory, whose other files the designer is not to find.
  box="$(mktemp -d "$(dirname "$D")/design-input.XXXXXXXX")"
  build_input "$name" claude "$box/input.md"
  bash "$REVIEW" scan "$box/input.md" || { local rc=$?; unsent "$name"; exit "$rc"; }
  echo "input: $box/input.md"
  echo "output: $D/$CALL.json"
  announce "$name"
}

cmd_accept() { # <dir> <call> [options]
  local name out attempt more
  name="$(claude_name "$2")" || exit $?
  open_dir "$1"; shift 2
  reported "$@"
  [ "$(last "$name" status)" = started ] || die 12 "no $name call is waiting for its output"
  intact; unchanged
  attempt="$(last "$name" attempt)"; CALL="design-${name%-claude}-c$attempt-claude"; out="$D/$CALL.json"
  more="$(measured "$name" "$out")"
  settle "$name" "$out" "$more" waits   # the validator failed: the output still waits
}

cmd_codex() { # <dir> <call>
  local name
  case "$2" in answer) name=answer-codex ;; verdict|last-verdict) name="$2" ;; *) die 2 "not a call to Codex: $2" ;; esac
  open_dir "$1"; intact; unchanged; allow "$name"
  begin "$name" codex
  build_input "$name" codex "$D/$CALL.in"
  announce "$name"
  ask_codex "$name" "$(schema_of "$name")"
  case "$name" in verdict|last-verdict) jq -r '.verdicts[] | "design: \(.choice) \(.verdict)"' "$D/$FILE"; echo "design: next, $(next_step)" ;; esac
}

cmd_facts() { # <dir> <file>
  open_dir "$1"; intact facts
  [ -f "$2" ] && grep -q '[^[:space:]]' "$2" || die 2 "no facts in $2: when none can change a choice, say so in it"
  [ -z "$(last proposal status)" ] || die 12 "the proposal was already asked for"
  bash "$REVIEW" scan "$2" || exit $?
  cp -- "$2" "$D/facts.md"
  update --arg h "$(sha "$D/facts.md")" '.facts_sha256 = $h'
  echo "design: facts kept"
}

# ---- the outcome and the record ------------------------------------------------------------------
# After the first verdict: "revision", "last-verdict" or "record".
next_step() {
  local left s
  left=$((LIMIT - $(count)))
  if [ "$LEVEL" = structural ] && [ -n "$(failed_choices)" ]; then
    if accepted revision; then
      # An unavailable last verdict holds no record back: it stands on the first version, or waits (resume)
      [ "$(last last-verdict status)" != unavailable ] || { echo record; return; }
      if ! accepted last-verdict && ! ended last-verdict && [ "$left" -ge 1 ]; then echo last-verdict; return; fi
    else
      s="$(last revision status)"
      if [ "$s" = started ] || { ! ended revision && [ "$left" -ge 2 ]; }; then echo revision; return; fi
    fi
  fi
  echo record
}

cmd_record() { # <dir>
  local version=1 next
  open_dir "$1"; intact; unchanged
  accepted verdict || die 12 "no verdict: nothing is signed, and there is no record"
  next="$(next_step)"
  [ "$next" = record ] || die 12 "a choice failed: the $next comes before the record"
  # A revision that no verdict judged is signed by nobody: the first version stands.
  ! accepted last-verdict || version=2
  jq -n --argjson version "$version" --arg level "$LEVEL" --slurpfile p "$D/proposal-$version.json" \
     --slurpfile v1 "$D/verdict-1.json" --slurpfile v2 "$D/verdict-$version.json" '
    ($v1[0].verdicts | map({key: .choice, value: (. + {on: 1})}) | from_entries) as $first
    | ($v2[0].verdicts | map({key: .choice, value: (. + {on: $version})}) | from_entries) as $final
    | reduce $p[0].choices[] as $c ({n: 0, out: []};
        ($final[$c.id] // $first[$c.id]) as $v
        | (if $v.maintainer_question != null then "maintainer"
           elif $v.verdict == "approach_fails" then "open"
           elif $c.maintainer_question != null then "maintainer"
           else "signed" end) as $outcome
        | .n as $n
        | (if $outcome == "signed" or ($outcome == "maintainer" and $v.verdict != "approach_fails") then [$v.checks | to_entries[] | {id: "V\($n + .key + 1)"} + .value] else [] end) as $checks
        | .n += ($checks | length)
        | .out += [{id: $c.id, outcome: $outcome, checks: $checks, question: ($v.maintainer_question // $c.maintainer_question),
            unsigned: (if $outcome != "open" then null elif $level == "local" and $c.reversible then "safest_option" else "on_hold" end),
            choice: $c, verdict: $v}]) | .out' > "$D/outcome.json"
  render "$version" all > "$D/record.md"
  render "$version" record > "$D/record-1.md"
  render "$version" details > "$D/record-2.md"
  head -1 "$D/record.md"
  jq -r '.[] | "design: \(.id) \(.outcome)"' "$D/outcome.json"
  echo "design: record in $D/record.md; as comments, record-1.md $(size 1) characters, record-2.md $(size 2)"
}

size() { jq -Rs length "$D/record-$1.md"; } # in characters, whatever the locale

# Every field a model wrote goes on one line, so that none can pass for a line of the record. The
# record is what is decided and what fix-issue reads; the details are what it rests on.
render() { # <version> <all|record|details>
  jq -r --arg part "$2" --argjson version "$1" --arg sha "$(sha "$D/proposal-$1.json")" --slurpfile p "$D/proposal-$1.json" --slurpfile s "$D/state.json" '
    def one: gsub("[[:space:]]+"; " ") | sub("^ "; "") | sub(" $"; "");
    def n: if . == null then "not read" else tostring end;
    . as $o | $s[0] as $s
    | ([$o[] | select(.outcome == "signed")] | length) as $signed
    | (if $part == "details" then "Design record details", "",
        "They belong to the design record of the proposal, version \($version), sha256 `\($sha)`."
      else
      "Design record: \(if $signed == ($o | length) then "signed" elif $signed == 0 then "open" else "partial" end)",
      "", "Level \($s.level), on commit \($s.commit). Proposal, version \($version), sha256 `\($sha)`.",
      "", "## Problem", "", ($p[0].problem | one),
      "", "## Decisions",
      ($o[] | .choice as $c | .verdict as $v
       | "", "### \(.id). \($c.title | one): \(.outcome)\(if .outcome == "maintainer" then " (\(.question.kind))" else "" end)", "",
         (if .outcome == "signed" then
            "- Decision: \($c.decision | one)", "- How the end state is reached: \($c.end_state.how | one)"
          elif .outcome == "maintainer" then
            "- Question for the maintainer (\(.question.kind)): \(.question.question | one)", "- Proposed, unsigned until it is answered: \($c.decision | one)",
            (if $v.verdict == "approach_fails" then "- Codex, moreover: \($v.failure.kind), \($v.failure.broken | one). \($v.failure.evidence | one) Replacement: \($v.failure.replacement | one)" else empty end),
            (if $v.verdict == "approach_fails" then $v.checks[] | "- To check in any case: \(.title | one). Criterion: \(.criterion | one)" else empty end)
          else
            (if .unsigned == "safest_option"
             then "- UNSIGNED. The choice is reversible; meanwhile, the safest option: \($c.safest_option.option | one)", "- Its trade-off: \($c.safest_option.trade_off | one)"
             else "- UNSIGNED, on hold: neither position is to be built before it is settled." end),
            "- Position of Claude: \($c.decision | one)\(if $c.revision then " On the replacement: \($c.revision.why | one)" else "" end)",
            "- Position of Codex: \($v.failure.kind), \($v.failure.broken | one). \($v.failure.evidence | one) Replacement: \($v.failure.replacement | one)",
            ($v.checks[] | "- Codex, moreover: \(.title | one). Criterion: \(.criterion | one)")
          end)),
      "", "## Checks", "",
      ($o[] | select(.outcome == "maintainer" and (.checks | length) > 0)
       | "\([.checks[].id] | join(", ")) (\(.id)) \(if (.checks | length) == 1 then "holds" else "hold" end) once the maintainer has answered the question of \(.id).", ""),
      ([$o[] | .id as $id | .checks[] | "- \(.id) (\($id)): \(.title | one)", "  Criterion: \(.criterion | one)"] | if length == 0 then "None." else .[] end),
      "", "## Signatures", "",
      "Proposal sha256 `\($sha)`. It rests on the brief, sha256 `\($s.brief_sha256)`, and the facts checked, sha256 `\($s.facts_sha256)`.", "",
      "| Choice | Claude | Codex |", "| --- | --- | --- |",
      ($o[] | "| \(.id) | \(if .outcome == "signed" then "signed, as author of this version" else "not signed" end) | \(.verdict.verdict)\(if .verdict.on != $version then ", in the first verdict; the choice is unchanged since" else "" end) |"),
      "", "Calls:", "", "| Call | Model | Effort | Tokens | Seconds | Status |", "| --- | --- | --- | --- | --- | --- |",
      ($s.calls[] | "| \(.n). \(.name | sub("-(claude|codex)$"; "")), \(if .by == "codex" then "Codex" else "Claude" end) | \(.model | n) | \(.effort | n) | \(.tokens | n) | \(.seconds | n) | \(.status) |"),
      # What the design took of the quota of the second reviewer, when the CLI gave it at both ends
      ([$s.calls[] | select(.by == "codex") | .quota | objects] | (map(.before | objects) | first) as $b | (map(.after | objects) | last) as $a
        | def p($w): .[$w].left | if . == null then "not known" else "\(.) %" end;
        if $b == null or $a == null or ([$b[], $a[]] | all(. == null)) then empty
        else "", "Left of the second reviewer\u0027s quota: \($b | p("five_hours")) of five hours and \($b | p("week")) of the week before its first call, \($a | p("five_hours")) and \($a | p("week")) after its last\(if (map(.usable) | all) then "" else ", other work or a new window included" end)." end),
      (if $part == "record" then "", "Rejected options, evidence, remaining assumptions and what would reopen it are in the comment \"Design record details\" that follows." else empty end)
      end),
      (if $part == "record" then empty else
      "", "## Rejected options", "",
      ([$o[] | .id as $id | .choice.rejected[] | "- \($id): \(.option | one): \(.why | one)"] | if length == 0 then "None." else .[] end),
      "", "## Evidence", "",
      ([$o[] | .id as $id | .choice.evidence[] | "- \($id): \(.fact | one) (\(.source | one))"] | if length == 0 then "None." else .[] end),
      "", "## Remaining assumptions", "",
      ([$o[] | .id as $id | .choice.assumptions[] | "- \($id): \(one)"] | if length == 0 then "None." else .[] end),
      "", "## What would reopen it", "",
      ([$o[] | .id as $id | .choice.reopen_if[] | "- \($id): \(one)"] | if length == 0 then "Nothing named." else .[] end)
      end)
  ' "$D/outcome.json"
}

posted() { jq -r --arg k "$1" '.posted[$k] // empty' "$D/state.json"; }
comment() { # <issue> <file> <record|details>: posts it, and remembers that it is posted
  local url
  url="$(gh api "repos/{owner}/{repo}/issues/$1/comments" -F body=@"$2" --jq '.html_url')" || return 1
  update --arg k "$3" --arg url "${url:-posted}" '.posted[$k] = $url'
  echo "design: posted $url"
}

cmd_post() { # <dir>
  local issue long=""
  cmd_record "$1" > /dev/null
  bash "$REVIEW" scan "$D/record.md" || { local rc=$?; echo "design: not posted (review.sh scan exit $rc)" >&2; exit "$rc"; }
  issue="$(jq -r '.issue // empty' "$D/state.json")"
  # Printed, it stays in the conversation; posted, it says nothing that is withheld (issue #13)
  [ -z "$issue" ] || bash "$(dirname "$REVIEW")/withheld.sh" check "$D/record.md" || { local held=$?; echo "design: not posted (withheld.sh check exit $held)" >&2; exit "$held"; }
  if [ -z "$issue" ]; then cat "$D/record.md"; return; fi
  [ -z "$(posted details)" ] || die 12 "already posted: $(posted record) and $(posted details)"
  [ "$(size 1)" -le "$COMMENT_MAX" ] || long="the record (record-1.md) is $(size 1) characters long"
  [ "$(size 2)" -le "$COMMENT_MAX" ] || long="$long${long:+; }the details (record-2.md) are $(size 2) characters long"
  [ -z "$long" ] || die 13 "nothing posted: $long, and a comment holds $COMMENT_MAX at most. The whole record is $D/record.md"
  if [ -z "$(posted record)" ]; then
    comment "$issue" "$D/record-1.md" record \
      || die 2 "the record could not be posted on #$issue. Look at the issue before posting again: a request that fails may still have arrived"
  fi
  comment "$issue" "$D/record-2.md" details \
    || die 14 "the record is posted, $(posted record), but its details are not. Look at the issue, then run post again: it posts the details only"
}

usage="usage: design.sh dir [<issue>] [--low-quota] | brief <dir> <local|structural> <brief.md> [<issue>] | resume <dir> | prepare <dir> <answer|proposal|revision> | accept <dir> <answer|proposal|revision> [--model <id>] [--tokens <n>] [--seconds <n>] | codex <dir> <answer|verdict|last-verdict> | facts <dir> <facts.md> | record <dir> | post <dir>"
cmd="${1:-}"; [ $# -eq 0 ] || shift
case "$cmd" in
  dir)     [ $# -le 2 ] || die 2 "$usage"; cmd_dir "$@" ;;
  resume)  [ $# -eq 1 ] || die 2 "$usage"; cmd_resume "$@" ;;
  brief)   [ $# -eq 3 ] || [ $# -eq 4 ] || die 2 "$usage"; cmd_brief "$@" ;;
  prepare) [ $# -eq 2 ] || die 2 "$usage"; cmd_prepare "$@" ;;
  accept)  [ $# -ge 2 ] || die 2 "$usage"; cmd_accept "$@" ;;
  codex)   [ $# -eq 2 ] || die 2 "$usage"; cmd_codex "$@" ;;
  facts)   [ $# -eq 2 ] || die 2 "$usage"; cmd_facts "$@" ;;
  record)  [ $# -eq 1 ] || die 2 "$usage"; cmd_record "$@" ;;
  post)    [ $# -eq 1 ] || die 2 "$usage"; cmd_post "$@" ;;
  *) die 2 "$usage" ;;
esac
