#!/usr/bin/env bash
# The knowledge of a technology, given to a run before it plans and kept until it ends (atseandco/agent-delivery#82, ADR-ORG-021). The profile's
# optional key `technologies` says which ones a product uses, where, and for which paths; technologies/<name>.md is the guide of each one; the
# documentation is that of the package installed in the product.
#
#   technology.sh declared                      each technology of the profile, with its root
#   technology.sh select <dir> places <file>    those that the places where the run expects to work touch, one place a line (step 2, before the plan);
#                                               begins a new selection, whatever is there, and adds what the work tree changes already
#   technology.sh select <dir> again            the way back, whenever the state cannot be relied on: selects from <dir>/plan-places.txt, <dir>/plan-files.txt
#                                               and what the work tree changes
#   technology.sh select <dir> plan <file>      the same for the files of the plan; one that no file touches any more leaves the selection
#   technology.sh select <dir> edit <path>      the same for a file outside the plan, before it is edited (step 4)
#   technology.sh select <dir> work-tree        the same for what the work tree changes since the branch left origin/main: committed, staged or not, new,
#                                               deleted, both paths of a rename, and the name that origin/main gave since to a changed file (step 6)
#   technology.sh select <dir> rebased          the same after the rebase of step 9, when no review is left to read what it brings: selects nothing more
#   technology.sh give <dir>                    prints what is selected and was not given: each installation, its pages, the guide once a name
#   technology.sh reviewers <dir>               writes <dir>/technology-reviewers.md, what both reviewers get, or removes it when nothing is selected
#   technology.sh holds <input>                 whether the input of a reviewer holds that text, composed again from the state of the run (review.sh mark)
#   technology.sh restore <name>                SessionStart hook, matcher "compact": prints again what was given, from the hook's input on stdin
#
# A place is a path from the root: a file, there or to come, is matched itself; a directory, one that exists or a path ended by "/", only when all its
# tracked files answer alike to each technology. <dir> is the scratch directory of the run, outside the work tree.
#
#   technology.sh measure before <dir>          runs the product's `measure` command of each technology given, on the untouched branch (step 3)
#   technology.sh measure after <dir>           the same on what the work tree changes, at every step 6; writes <dir>/measure.md, the table
#   technology.sh measured output|receipt|body <file>
#                                               whether the output of step 6, that output once recorded, or the body of the pull request, holds the table of now and the line
#                                               "Development server: errors read, <what was seen>." or "... errors not read, <why>."
#   technology.sh recorded <state> <run_id>     what the record of a run may publish of a state (hooks/run-record.sh)
#
# The state of a session's run is .claude/logs/runs/<session>.technologies.json, removed when another run begins (hooks/run-record.sh):
#   { schema: "technologies/1", run_id, dir, entries: [ {name, root, version, found: how, step, late, late_step, active, given, gives, docs, pages, missing,
# delivered: {guide_sha256, bytes, restorations}, measures: {runs, before, after}} ],
# texts: { <name>: {file, sha256, guide_sha256, bytes, restorations} }, refused: true from the moment a list is read until it is accepted,
# partial: true once the selection was begun again over another one of the run, mark: of the last measure, server: the line of the last output recorded }
# `texts` is what a compaction gives back, one a name; `delivered` is what each installation received: the whole text, or its own lines when the
# guide was there already. A measure is {status: measured, no-page, unchanged or failed, reason, commit, base, tree, lines, over}. No command is kept.
#
# The product's command runs from the root of the work tree, the paths on its standard input, one a line. It prints lines
# `measure: {"what", "value", "unit", "ceiling"}`, or `measure: no-page` alone, and exits 0 within its ceilings, 1 above one. Anything else is
# refused. What was measured is current as long as the content of the work tree is the same, committed or not, and no step 6 has begun since:
# `select work-tree`, `select rebased` and `measure after` each take the earlier measure back first. The lock is not held while the command runs.
# An entry stays when it leaves the selection (active: false), and is given again if it comes back. Late: found once code may exist, by edit or by work-tree;
# late_step is where, while step stays that of the first time.
#
# When in doubt, nothing is current:
#   - a list that is refused, for its form or for what it says, takes back all that was given: nothing is given, composed, marked or restored until a list
#     is accepted (`select again`, or `select plan` for the plan's), then `give`;
#   - a state that was lost and begun again proves nothing of when a technology was found: it is late, late_step null;
#   - a delivery is recorded once all of its output was printed.
# The run is that of the session's latest record, run-<run_id>.json, never of its watch file:
#   open      the state is the run's; only then does `restore` print a text;
#   closed    by another session that started here, or at the session's end, under a session that goes on: the commands go on, and `restore` prints
#             no text: it says what is lost, and that `give` gives it back;
#   unknown   no record, one that cannot be read, or the latest closed by a next run that has none. Two such runs cannot be told apart: `restore`
#             prints no text, and says that `select again`, then `give`, deliver again.
# `holds` and `reviewers` read the state before the profile, so that a profile that is lost during a run removes nothing from what the reviewers get.
#
# Exit: 0 done, nothing left to give; 1 the profile declares none; 2 usage, or something that cannot be read or written; 3 the profile;
# 4 (select) something is to give, each named; 5 (give) a package that cannot be read, is too old or has no documentation; 6 (select) a directory that says
# nothing, each named; 7 (give) a text over LIMIT; 8 (select rebased) a technology that no review can read any more; 9 (holds, measured) the text is not there.
# 10 (measure, measured, holds) no valid measure within the ceilings, or not that of this work tree.
# After 5, 6 or 7 nothing is delivered. restore always exits 0: it says in the context what it could not give back.

set -uo pipefail
export LC_ALL=C.UTF-8

HERE="$(dirname "$(realpath "$0")")"
LIMIT=9900        # characters; Claude Code cuts what a hook prints at 10,000 (https://code.claude.com/docs/en/hooks)
LONG=100          # lines; a longer output goes through a file (SKILL.md, What enters the conversation)
SECTION='## For the reviewers'
TITLE='# The technologies of this change'   # second-input.sh knows it too
MEASURES='### The measures of this change'
SERVER='^Development server: errors (read|not read), [^[:space:]].*\.$'
W=""                                       # a temporary directory of the command

die() { local code="$1"; shift; echo "technology: $*" >&2; exit "$code"; }
command -v jq > /dev/null || die 2 "jq is required"
USAGE="usage: technology.sh declared | select <dir> places <file> | plan <file> | edit <path> | work-tree | rebased | give <dir> | reviewers <dir> | holds <input> | restore <name> | measure before|after <dir> | measured output|receipt|body <file> | recorded <state> <run_id>"

sha() { sha256sum | cut -c1-64; }
guide() { printf '%s/technologies/%s.md' "$HERE" "$1"; }
field() { sed -n "1,5s/^$2: //p" "$(guide "$1")"; }   # of the guide's head

# ---- the run and its state ---------------------------------------------------------------------------------------------
in_session() { # -> SESSION, STATE. 1 when there is none
  SESSION="${1:-}"; [[ "$SESSION" =~ ^[A-Za-z0-9_-][A-Za-z0-9._-]*$ ]] || return 1
  STATE="$RUNS/$SESSION.technologies.json"
}
find_run() { # -> RUN, RECORD (open, closed, unknown), from the session's latest record; one that was published is closed
  local f t latest=-1 file="" said
  RUN=unknown; RECORD=unknown
  for f in "$RUNS/run-$SESSION-"*.json; do
    t="${f#"$RUNS/run-$SESSION-"}"; t="${t%.json}"; t="${t%.published}"
    [[ "$t" =~ ^[0-9]{1,15}$ ]] && [ "$((10#$t))" -gt "$latest" ] || continue
    latest="$((10#$t))"; file="$f"
  done
  [ -n "$file" ] || return 0
  said="$(jq -r 'select((.run_id | type) == "string") | (if .status == "open" then "open" elif (.end_source | IN("recovered", "session-end")) then "closed" else "unknown" end) + " " + .run_id' "$file" 2> /dev/null)" || return 0
  case "$said" in "open "?*|"closed "?*) RECORD="${said%% *}"; RUN="${said#* }" ;; esac
}
lock() { mkdir -p "$RUNS" && exec 9> "$STATE.lock" && flock -w 10 9; } 2> /dev/null
read_state() { # -> S. 1: there is none, or it is of another run than RUN; 2: it cannot be read, or a field that says what was given is missing or
               # contradicts another; 3: the last list was refused, so that the selection is not verified
  S=""
  [ -e "$STATE" ] || return 1
  S="$(jq -c '
    def count: type == "number" and . >= 0 and . == floor;
    def measure: . == null or (type == "object" and all(.commit, .base, .tree; type == "string") and (.reason | type | IN("null", "string")) and (.lines | type) == "array"
      and all(.lines[]; type == "object" and all(.what, .unit; type == "string") and all(.value, .ceiling; type == "number"))
      and .over == ([.lines[] | select(.value > .ceiling)] | length) and (if .status == "measured" then .lines != [] else (.status | IN("no-page", "unchanged", "failed")) and .lines == [] end));
    select(.schema == "technologies/1" and (.run_id | type) == "string" and (.dir | type) == "string" and (.refused | IN(null, true)) and (.partial | IN(null, true))
    and all(.mark, .server; type | IN("null", "string"))
    and (.texts | type) == "object" and all(.texts[]; type == "object" and all(.file, .sha256, .guide_sha256; type == "string") and (.restorations | type) == "number")
    and (.entries | type) == "array" and (.texts as $t | all(.entries[]; type == "object" and all(.name, .root, .found; type == "string")
      and all(.late, .active, .given; type == "boolean") and (.gives | type) == "number" and all(.step, .late_step; type | IN("null", "number"))
      and all(.pages, .missing; type == "array" and all(.[]; type == "string"))
      and (if .gives > 0 then all(.version, .docs; type == "string") and (.delivered | type == "object" and (.guide_sha256 | type) == "string" and all(.bytes, .restorations; count)) else (.given | not) end)
      and (.measures | . == null or (type == "object" and (.runs | count) and (.before | measure) and (.after | measure)))
      and (if .active and .given then $t[.name] != null else true end))))' "$STATE" 2> /dev/null)" \
    && [ -n "$S" ] || { S=""; return 2; }
  [ "$(jq -r .run_id <<< "$S")" = "$RUN" ] || { S=""; return 1; }
  [ "$(jq -r .refused <<< "$S")" = null ] || return 3
}
write_state() { printf '%s\n' "$S" > "$STATE.new" 2> /dev/null && mv -f -- "$STATE.new" "$STATE" 2> /dev/null || die 2 "cannot write $STATE"; }
change() { local out; out="$(jq -c "$@" <<< "$S")" && [ -n "$out" ] || die 2 "the state of the technologies cannot be computed"; S="$out"; }

# ---- what is given, composed from the state and the guide ----------------------------------------------------------------
installations() { # <name>: the head of its text, for the entries that are selected and given
  jq -r --arg n "$1" --arg package "$(field "$1" package)" '
    [.entries[] | select(.name == $n and .active and .given)] as $e
    | "# The technology \($n), as it is installed here", "",
      ($e | to_entries[] | .key as $i | .value as $v
        | "- at `\($v.root)`: \($package) \($v.version), its documentation in \($v.docs)",
          (first($e[:$i][] | select(.pages == $v.pages and .missing == $v.missing)) // null) as $same
          | if $same then "  its pages: the same as at `\($same.root)`"
            else "  its pages, under that directory: \($v.pages | join(", "))",
                 (if $v.missing == [] then empty else "  NOT FOUND in this version: \($v.missing | join(", "))" end) end),
      (if any($e[]; .missing != []) then "", "Do not rely on a page that is not found: look in the documentation directory for the one that took its place, open it, and name it in the plan, or say there that none was found." else empty end),
      ""' <<< "$S"
}
compose() { # <name>: the whole text of a technology
  local g; g="$(guide "$1")"; [ -r "$g" ] || return 1
  installations "$1" || return 1
  cat -- "$g" && printf '\nEnd of the knowledge of %s: %s.\n' "$1" "$(sha < "$g" | cut -c1-16)"
}
for_reviewers() { # the same for both, without a path of this machine; nothing when nothing is selected
  local n
  jq -e 'any(.entries[]; .active and .given)' <<< "$S" > /dev/null || return 0
  jq -r --arg title "$TITLE" '$title, "",
    "What follows says where to look, never what blocks: the priorities, the evidence and the verdict stay those of AGENTS.md. Where AGENTS.md or a CLAUDE.md of this repository says otherwise, it prevails.", "",
    (.entries[] | select(.active and .given) | "- \(.name) at `\(.root)`, installed version \(.version)."
      + (if .late then (if .late_step then " It was found late, at step \(.late_step), once code may have been written" else " It counts as late: nothing proves that it was given before the code" end) + ": the part `Technology` of the plan, revised for it, is at the head of the verification output." else "" end)
      + (if .missing == [] then "" else " This version does not hold these pages of its guide: \(.missing | join(", ")). Check that the plan names what was opened in their place." end))' <<< "$S" || return 1
  while IFS= read -r n; do
    printf '\n## %s\n' "$n"; sed "1,/^$SECTION\$/d" "$(guide "$n")" || return 1
  done < <(jq -r '[.entries[] | select(.active and .given) | .name] | unique[]' <<< "$S")
}
put_reviewers() { # <dir>
  local text; text="$(for_reviewers)" || die 2 "the text of the reviewers cannot be composed"
  if [ -z "$text" ]; then rm -f -- "$1/technology-reviewers.md"
  else { printf '%s\n' "$text" > "$1/technology-reviewers.md"; } 2> /dev/null; fi || die 2 "cannot write $1/technology-reviewers.md"
}
keep_texts() { # writes again the text of each technology that is given, once the selection has changed
  local n f text
  while IFS= read -r n; do
    f="$DIR/technology-$n.md"
    text="$(compose "$n")" || die 2 "the text of $n cannot be composed"
    { printf '%s\n' "$text" > "$f"; } 2> /dev/null || die 2 "cannot write $f"
    change --arg n "$n" --arg f "$f" --arg s "$(sha < "$f")" --arg g "$(sha < "$(guide "$n")")" --argjson b "$(wc -c < "$f")" \
      '.texts[$n] = {file: $f, sha256: $s, guide_sha256: $g, bytes: $b, restorations: (.texts[$n].restorations // 0)}'
  done < <(jq -r '[.entries[] | select(.active and .given) | .name] | unique[]' <<< "$S")
}

# ---- what the commands need ----------------------------------------------------------------------------------------------
TOP=""; RUNS=""; DIR=""; RUN=""; RECORD=""; PROFILE=""
work_tree() { TOP="$(git rev-parse --show-toplevel 2> /dev/null)" || die 2 "not inside a git work tree"; RUNS="${RUN_LOG_DIR:-$TOP/.claude/logs/runs}"; PROFILE="${AGENT_PROFILE:-$TOP/.claude/agent-profile.json}"; }
declared() { # -> ENTRIES
  bash "$HERE/profile.sh" check > /dev/null || exit 3
  ENTRIES="$(jq -c '.technologies // []' "$PROFILE")" || exit 3
  [ "$ENTRIES" != "[]" ] || { echo "technology: the profile declares none"; exit 1; }
}
still_declared() { # what selects needs the key, and a run that has a state had it
  local rc=0
  (declared) > /dev/null || rc=$?
  if [ "$rc" -eq 1 ] && in_session "${CLAUDE_CODE_SESSION_ID:-}" && [ -e "$STATE" ]; then die 3 "this run selected technologies, and the profile has lost the key technologies: put it back"; fi
  declared
}
begin() { # <dir>: the run, its state to be read under a lock
  DIR="$(realpath -m -- "$1")"
  case "$DIR/" in "$(realpath -- "$TOP")"/*) die 2 "$DIR is inside the work tree" ;; esac
  [ -d "$DIR" ] || die 2 "no such directory: $DIR"
  in_session "${CLAUDE_CODE_SESSION_ID:-}" || die 2 "no session: CLAUDE_CODE_SESSION_ID is not set, and nothing could be given back after a compaction"
  find_run
  lock || die 2 "cannot lock $STATE"
}
recover() { # what a command says when it has no state of this run that it can rely on
  die 2 "$1: run technology.sh select $DIR again, which reads the lists of the run and the work tree, then technology.sh give $DIR"
}
usable() { # <what read_state returned> [<what comes before "nothing was selected">]
  case "$1" in 0) ;; 1) recover "${2:-}$NONE" ;; 2) recover "$BROKEN" ;; *) recover "$DOUBT" ;; esac
}
NONE="nothing was selected in this run"; BROKEN="the state of the run's technologies cannot be read"; DOUBT="the last list was refused, and nothing is current since. Correct it"

# ---- select ----------------------------------------------------------------------------------------------------------------
PATHS=(); REFUSED=(); HITS=(); AGAIN=()
UNMEASURED='del(.mark, .server) | .entries |= map(if .measures == null then . else .measures.after = null end)'
places() { # <file> -> PATHS
  local p; [ -f "$1" ] && [ -r "$1" ] || die 2 "no such file: $1"
  while IFS= read -r p || [ -n "$p" ]; do
    p="${p%$'\r'}"; [ -n "$p" ] || continue
    place "$p"
  done < "$1"
  [ "${#PATHS[@]}" -gt 0 ] || die 2 "$1 names no place"
}
place() { # a place written in another way would pass for one that touches nothing
  case "/${1%/}/" in
    /[[:space:]]*|*[[:space:]]/|*//*|*/./*|*/../*|*[*?{}\\\`]*|/[-+]" "*|*" ("*")/") die 2 "not a plain path from the root, alone on its line: $1" ;;
  esac
  PATHS+=("$1")
}
names() { # <git arguments>... -> PATHS
  local p; git -C "$TOP" "$@" -z > "$W/list" 2> /dev/null || die 2 "git $1 failed"
  while IFS= read -r -d '' p; do
    case "$p" in *$'\n'*) die 2 "a file's name holds a line break: $(printf '%q' "$p")" ;; esac
    PATHS+=("$p")
  done < "$W/list"
}
changed() { # what the work tree changes -> PATHS
  local base from to; local -A has=()
  base="$(git -C "$TOP" merge-base HEAD refs/remotes/origin/main 2> /dev/null || git -C "$TOP" merge-base HEAD main 2> /dev/null)" || die 2 "no main to compare with"
  names diff --no-ext-diff --name-only --no-renames "$base"
  names diff --no-ext-diff --cached --name-only --no-renames "$base"
  names ls-files --others --exclude-standard --full-name
  # What a rebase will bring: a changed file under the name that origin/main gave it since
  git -C "$TOP" rev-parse -q --verify 'refs/remotes/origin/main^{commit}' > /dev/null || return 0
  for from in ${PATHS[@]+"${PATHS[@]}"}; do has["$from"]=1; done
  git -C "$TOP" diff --no-ext-diff --name-status -M --diff-filter=R -z "$base" refs/remotes/origin/main > "$W/renames" 2> /dev/null || die 2 "git diff failed"
  while IFS= read -r -d '' _ && IFS= read -r -d '' from && IFS= read -r -d '' to; do
    [ -z "${has["$from"]+x}" ] || PATHS+=("$to")
  done < "$W/renames"
}
touched() { # -> HITS, the indexes of the entries that PATHS touches; REFUSED, the directories that say nothing
  local i n p all hit; local -a globs dirs=()
  n="$(jq length <<< "$ENTRIES")"; HITS=()
  : > "$W/files"
  for p in ${PATHS[@]+"${PATHS[@]}"}; do
    if [ "$1" = listed ] && { [[ "$p" == */ ]] || { [ -d "$TOP/$p" ] && [ ! -L "$TOP/$p" ]; }; }; then dirs+=("${p%/}"); else printf '%s\n' "$p" >> "$W/files"; fi
  done
  for ((i = 0; i < n; i++)); do
    mapfile -t globs < <(jq -r --argjson i "$i" '.[$i].paths[]' <<< "$ENTRIES")
    bash "$HERE/profile.sh" regex "${globs[@]}" > "$W/regex.$i" || die 2 "the paths of the profile cannot be read"
    if grep -qE -f "$W/regex.$i" "$W/files"; then HITS+=("$i"); fi
  done
  for p in ${dirs[@]+"${dirs[@]}"}; do
    git -C "$TOP" --literal-pathspecs -c core.quotePath=false ls-files --full-name -- "$p/" > "$W/under" 2> /dev/null || die 2 "git ls-files failed"
    all="$(grep -c . "$W/under")"
    [ "$all" -gt 0 ] || { REFUSED+=("$p/ holds no tracked file: name the files that will be there"); continue; }
    for ((i = 0; i < n; i++)); do
      hit="$(grep -cE -f "$W/regex.$i" "$W/under")"
      if [ "$hit" -eq "$all" ]; then HITS+=("$i")
      elif [ "$hit" -gt 0 ]; then
        REFUSED+=("$p/ is mixed, $hit of its $all files are of $(jq -r --argjson i "$i" '.[$i] | "\(.name) at \(.root)"' <<< "$ENTRIES"): name the directories or the files below it"); break
      fi
    done
  done
}
found_again() { # what the work tree touches already -> HITS, AGAIN
  local -a listed=(${HITS[@]+"${HITS[@]}"})
  PATHS=(); changed; touched changed; AGAIN=(${HITS[@]+"${HITS[@]}"})
  HITS=(${listed[@]+"${listed[@]}"} ${AGAIN[@]+"${AGAIN[@]}"})
}
indexes() { local i; for i in "$@"; do echo "$i"; done | jq -sc --argjson e "$ENTRIES" 'unique | map($e[.] | {name, root})'; }
cmd_select() { # <dir> <source> [<value>]
  local source="$2" rc=0 step late=true hits again r accepted
  case "$source:$#" in places:3|again:2|plan:3|edit:3|work-tree:2|rebased:2) ;; *) die 2 "$USAGE" ;; esac
  begin "$1"; W="$(mktemp -d)" || die 2 "no temporary directory"; trap 'rm -rf -- "$W"' EXIT
  read_state || rc=$?
  if [ "$source" = rebased ] && [ "$rc" -eq 1 ] && [ ! -e "$STATE" ] && [ ! -e "$DIR/plan-places.txt" ]; then :     # step 2 found no declaration: the rebase brings the first
  elif [ "$rc" -ne 0 ] && [ "$source" = rebased ]; then
    die 2 "what this run was given can no longer be verified, and its reviews have ended: push nothing, and stop with the reason failure"
  else case "$source:$rc" in places:*|again:*|plan:3) ;; *) usable "$rc" ;; esac; fi
  case "$rc" in 1|2) S="$(jq -nc --arg r "$RUN" '{schema: "technologies/1", run_id: $r, dir: "", entries: [], texts: {}}')" ;; esac
  # A selection begun again over another one no longer says all that the run was given: its record does not either
  case "$source:$rc" in
    again:[12]|places:2) change '.partial = true' ;;
    places:[03]|again:[03]) if [ "$source" = places ] || [ "$RUN" = unknown ]; then change 'if any(.entries[]; .gives > 0) then .partial = true else . end'; fi ;;
  esac
  # Whether what is found in step 2 is on time: not when a state was lost, nor when the first list begins again over one that holds something
  case "$source:$rc" in
    places:2|again:[12]) ;;
    places:*) late="$(jq '.entries != []' <<< "$S")" ;;
    again:*) [ "$RUN" = unknown ] || late=false ;;
    plan:*) late=false ;;
  esac
  change --arg d "$DIR" '.dir = $d | del(.refused)'
  if [ "$source" != rebased ]; then
    # Nothing is current from here until the list is accepted, wherever this stops
    accepted="$S"; change '.refused = true | .entries |= map(.given = false)'; write_state; rm -f -- "$DIR/technology-reviewers.md"; S="$accepted"
    if [ "$source" = places ] || { [ "$source" = again ] && [ "$RUN" = unknown ]; }; then change '.entries = [] | .texts = {}'; fi     # another run may have left what is there
  fi
  case "$source" in
    places) step=2; places "$3"; touched listed; found_again ;;
    again) step=2; [ ! -e "$DIR/plan-files.txt" ] || places "$DIR/plan-files.txt"
      [ -e "$DIR/plan-files.txt" ] && [ ! -e "$DIR/plan-places.txt" ] || places "$DIR/plan-places.txt"
      touched listed; found_again ;;
    plan) step=2; places "$3"; touched listed ;;
    edit) step=4; place "$3"; touched listed ;;
    work-tree) step=6; changed; touched changed ;;
    rebased) step=9; changed; touched changed ;;
  esac
  if [ "${#REFUSED[@]}" -gt 0 ]; then
    printf 'refused: %s\n' "${REFUSED[@]}" >&2
    die 6 "nothing is selected from it, and nothing is current any more: narrow it, run technology.sh select $DIR again, then technology.sh give $DIR"
  fi
  hits="$(indexes ${HITS[@]+"${HITS[@]}"})"; again="$(indexes ${AGAIN[@]+"${AGAIN[@]}"})"
  if [ "$source" = rebased ]; then
    r="$(jq -r --argjson h "$hits" '.entries as $e | $h[] | . as $x | select(any($e[]; .name == $x.name and .root == $x.root and .active and .given) | not) | "too late: \(.name) at \(.root)"' <<< "$S")"
    [ -z "$r" ] || { printf '%s\n' "$r"; die 8 "the rebase brings what this run was not given, and its reviews have ended: push nothing, and stop with the reason main-moved"; }
    # The reviews are over, and step 6 begins again: its measure too. A first declaration that the change does not touch is an empty selection
    change "$UNMEASURED"; write_state; rm -f -- "${DIR:?}/measure.md"
    echo "technology: the rebase brings nothing that was not given"; return 0
  fi
  change --argjson h "$hits" --argjson again "$again" --arg how "$source" --argjson step "$step" --argjson late "$late" '
    def same($x): .name == $x.name and .root == $x.root;
    # Found by a step that says when; or in a state begun again, or by the work tree beside a list, and then nobody knows when
    def lateness: . as $x | any($again[]; same($x)) as $t | if $late or $t then .late = true | .late_step = (if $t or ($how | IN("places", "again")) then null else $step end) else . end;
    .entries |= map(. as $x | if any($h[]; same($x)) then (if .active then . else .active = true | .given = false | lateness end)
        elif $how == "plan" and .gives > 0 then .active = false
        elif ($how | IN("plan", "places")) and .gives == 0 then empty else . end)
    | reduce $h[] as $x (.; if any(.entries[]; same($x)) then . else
        .entries += [$x + {version: null, found: $how, step: $step, late: false, late_step: null, active: true, given: false, gives: 0, docs: null, pages: [], missing: []} | lateness] end)'
  if [ "$source" = work-tree ]; then change "$UNMEASURED"; rm -f -- "${DIR:?}/measure.md"; fi     # the first command of a step 6
  keep_texts; put_reviewers "$DIR"; write_state
  jq -r 'if any(.entries[]; .active) then empty else "technology: none of those that the profile declares is touched" end,
    (.entries[] | "\(if .active | not then "left out" elif .given then "given" else "to give" end): \(.name) at \(.root)")' <<< "$S"
  jq -e 'any(.entries[]; .active and (.given | not))' <<< "$S" > /dev/null || return 0
  echo "technology: run technology.sh give $DIR before anything else"; exit 4
}

# ---- give --------------------------------------------------------------------------------------------------------------------
installed() { # <name> <root> -> FOUND: {version, docs, pages, missing}
  local name="$1" root="$2" package docs from at dir version page hit n
  package="$(field "$name" package)"; docs="$(field "$name" documentation)"; from="$(field "$name" from)"
  refuse() { die 5 "$name at $root: $*. Nothing was given: install the dependencies as the product says, once, and run the same command again"; }
  [ -d "$TOP/$root" ] || refuse "no such directory, $TOP/$root"
  # As Node.js looks for it: beside the root, then above it, up to the work tree's own root
  at="$(realpath -- "$TOP/$root")"
  while [ ! -e "$at/node_modules/$package/package.json" ]; do
    [ "$at" != "$(realpath -- "$TOP")" ] && [ "$at" != / ] || refuse "$package is not installed, version unknown, no $TOP/$root/node_modules/$package/package.json"
    at="$(dirname "$at")"
  done
  dir="$(realpath -- "$at/node_modules/$package")"
  version="$(jq -er --arg p "$package" 'select(.name == $p) | .version | strings | select(test("^[0-9]+\\.[0-9]+\\.[0-9]+([-+][0-9A-Za-z.+-]+)?$"))' "$dir/package.json" 2> /dev/null)" \
    || refuse "version unknown, $dir/package.json cannot be read as that of $package"
  [ "$(printf '%s\n' "$from" "$(cut -d. -f1,2 <<< "$version")" | sort -V | head -n 1)" = "$from" ] || refuse "$package $version in $dir is older than $from, the first version whose documentation can be used"
  [ -d "$dir/$docs" ] || refuse "$package $version holds no documentation, no $dir/$docs"
  docs="$(realpath -- "$dir/$docs")"
  find -L "$docs" -type f \( -name '*.md' -o -name '*.mdx' \) -printf '%P\n' > "$W/docs" 2> /dev/null && [ -s "$W/docs" ] || refuse "the documentation of $package $version cannot be read, $docs"
  # A page is known by its name, whatever the numbers before its directories and whether it is x.md, x.mdx or x/index.md
  paste <(sed -E 's#(^|/)[0-9]+-#\1#g; s#\.mdx?$##; s#(.)/index$#\1#' "$W/docs") "$W/docs" > "$W/pages"
  : > "$W/found"; : > "$W/missing"
  while IFS= read -r page; do
    hit="$(awk -F '\t' -v p="$(sed -E 's#\.md$##; s#(.)/index$#\1#' <<< "$page")" '$1 == p { print $2 }' "$W/pages")"
    n="$(grep -c . <<< "$hit")"
    if [ "$n" -ne 1 ]; then echo "$page" >> "$W/missing"
    elif [ -r "$docs/$hit" ]; then echo "$hit" >> "$W/found"
    else refuse "the documentation of $package $version cannot be read, $docs/$hit"; fi
  done < <(grep -oE '`[a-z0-9-]+(/[A-Za-z0-9_-]+)+\.md`' "$(guide "$name")" | tr -d '`' | awk '!seen[$0]++')
  FOUND="$(jq -nc --arg v "$version" --arg d "$docs" --rawfile f "$W/found" --rawfile m "$W/missing" 'def l: split("\n") | map(select(. != "")); {version: $v, docs: $d, pages: ($f | l), missing: ($m | l)}')"
}
cmd_give() { # <dir>
  local rc=0 row n text had f said
  [ $# -eq 1 ] || die 2 "$USAGE"
  lookup || return 1
  begin "$1"; W="$(mktemp -d)" || die 2 "no temporary directory"; trap 'rm -rf -- "$W"' EXIT
  read_state || rc=$?
  usable "$rc"
  jq -c '.entries[] | select(.active and (.given | not)) | {name, root}' <<< "$S" > "$W/waiting"
  [ -s "$W/waiting" ] || { echo "technology: nothing to give"; return 0; }
  # Those whose guide is in the conversation already: another installation of them adds its lines alone
  had="$(jq -c '[.entries[] | select(.active and .given) | .name] | unique' <<< "$S")"
  while IFS= read -r row; do
    installed "$(jq -r .name <<< "$row")" "$(jq -r .root <<< "$row")"
    change --argjson x "$row" --argjson f "$FOUND" '.entries |= map(if .name == $x.name and .root == $x.root then . + $f + {given: true, gives: (.gives + 1)} else . end)'
  done < "$W/waiting"
  while IFS= read -r n; do
    text="$(compose "$n")" || die 2 "the text of $n cannot be composed"
    [ "${#text}" -le "$LIMIT" ] || die 7 "the text of $n would have ${#text} characters, and a hook cannot give back more than $LIMIT after a compaction. Nothing was given: README.md, The technology a change is written in, says what the product can do"
  done < <(jq -r .name "$W/waiting" | sort -u)
  # Recorded as given once all of it was printed: whatever fails before leaves it to give
  local before="$S"; keep_texts; put_reviewers "$DIR"
  : > "$W/out"
  while IFS= read -r n; do
    f="$DIR/technology-$n.md"; said=whole
    if jq -e --arg n "$n" 'index($n) != null' <<< "$had" > /dev/null && [ "$(jq -r --arg n "$n" '.texts[$n].guide_sha256' <<< "$before")" = "$(sha < "$(guide "$n")")" ]; then
      echo "technology: $n has one more installation; its guide is the one given earlier in this run"
      installations "$n" > "$W/lines" && cat -- "$W/lines" || die 2 "the text of $n cannot be composed"
      said=lines
    elif [ "$(wc -l < "$f")" -gt "$LONG" ]; then
      echo "technology: the knowledge of $n has $(wc -l < "$f") lines: read all of $f now, before anything else"
    else cat -- "$f" || die 2 "cannot read $f"; fi >> "$W/out"
    [ $said = whole ] || f="$W/lines"
    change --arg n "$n" --slurpfile w "$W/waiting" --argjson b "$(wc -c < "$f")" '.texts[$n].guide_sha256 as $g
      | .entries |= map(. as $e | if .name == $n and any($w[]; .name == $e.name and .root == $e.root)
          then .delivered = {guide_sha256: $g, bytes: $b, restorations: (.delivered.restorations // 0)} else . end)'
  done < <(jq -r .name "$W/waiting" | sort -u)
  cat -- "$W/out" 2> /dev/null || die 2 "what is given could not be printed: run the same command again"
  write_state
}

# ---- the reviewers -------------------------------------------------------------------------------------------------------------
lookup() { # -> KNOWN, whether a state exists for the session, whatever it holds; then the profile, that a state makes necessary
  local rc=0
  KNOWN=0
  if in_session "${CLAUDE_CODE_SESSION_ID:-}"; then [ ! -e "$STATE" ] || KNOWN=1
  # Without a session the state cannot be told from another's, but a product that has one did declare technologies
  elif [ ! -e "$PROFILE" ] && compgen -G "$RUNS/*.technologies.json" > /dev/null; then KNOWN=1; fi
  if [ ! -e "$PROFILE" ]; then
    [ "$KNOWN" -eq 1 ] || { echo "technology: no profile, and nothing was selected: nothing is asked"; return 1; }
    die 3 "the profile of the repository is missing, $PROFILE, in a run that selected technologies: put it back"
  fi
  # Broken or not, a profile that does not even name the key declares nothing: its other faults are not judged here
  if [ "$KNOWN" -eq 0 ] && [ -r "$PROFILE" ] && ! grep -qF '"technologies"' "$PROFILE"; then rc=1; else (declared) > /dev/null || rc=$?; fi
  case "$rc:$KNOWN" in 0:*|1:1) return 0 ;; 1:0) echo "technology: the profile declares none"; return 1 ;; *) die 3 "the profile of the repository cannot be read" ;; esac
}
all_given() { ! jq -e 'any(.entries[]; .active and (.given | not))' <<< "$S" > /dev/null || die 2 "a technology is selected and was not given: technology.sh give $DIR comes first"; }
cmd_reviewers() { # <dir>
  local rc=0
  [ $# -eq 1 ] || die 2 "$USAGE"
  lookup || return 1
  begin "$1"; read_state || rc=$?
  usable "$rc"; all_given; put_reviewers "$DIR"
  if [ -f "$DIR/technology-reviewers.md" ]; then echo "technology: for both inputs, $DIR/technology-reviewers.md"; else echo "technology: nothing for the reviewers"; fi
}
cmd_holds() { # <input>
  local rc=0 text n
  [ $# -eq 1 ] && [ -f "$1" ] || die 2 "$USAGE"
  DIR="$(dirname "$(realpath -- "$1")")"
  (lookup) > /dev/null || rc=$?
  case "$rc" in 0) ;; 1) return 0 ;; *) exit 2 ;; esac
  in_session "${CLAUDE_CODE_SESSION_ID:-}" || die 2 "the profile declares technologies, and there is no session whose selection could be read: CLAUDE_CODE_SESSION_ID is not set"
  find_run; read_state || rc=$?
  usable "$rc" "the profile declares technologies, and "; all_given
  text="$(for_reviewers)" || die 2 "the text of the reviewers cannot be composed"
  [ -z "$text" ] || [[ "$(< "$1")" == *"$text"* ]] || die 9 "$1 does not hold the text of the technologies: technology.sh reviewers $DIR writes it to technology-reviewers.md, and both inputs get it as it is"
  n="$(grep -cxF -- "$TITLE" "$1")"
  [ "$n" -eq "$([ -z "$text" ] && echo 0 || echo 1)" ] || die 9 "$1 holds a text of the technologies that is not the one of now: build it again with what technology.sh reviewers $DIR writes, once"
  # A review of the diff reads the output of the latest step 6, with its table and its line
  if [ -n "$text" ] && [[ "$(basename "$1")" == diff* ]]; then
    in_force; has_table "$1"; n="$(jq -r '.server // empty' <<< "$S")"
    [ -n "$n" ] || die 10 "the output of step 6 was not recorded since the last measure: verified-diff.sh record comes first"
    grep -qxF -- "$n" "$1" || die 9 "$1 does not hold the latest output of step 6: its line on the development server is another one"
  fi
}

# ---- the measure ------------------------------------------------------------------------------------------------------------------
scratch() { [ -n "$W" ] || { W="$(mktemp -d)" || die 2 "no temporary directory"; trap 'rm -rf -- "${W:?}"' EXIT; }; }
tree() { # what the work tree holds, new files included and whatever is committed: a tree of git, written outside of .git
  local index objects
  index="$(git -C "$TOP" rev-parse --path-format=absolute --git-path index)" && objects="$(git -C "$TOP" rev-parse --path-format=absolute --git-path objects)" || return 1
  mkdir -p "$W/objects" && rm -f -- "${W:?}/index" || return 1
  # With its time (-p): from it git knows which files it must read again, those changed in the very instant the index was written
  [ ! -e "$index" ] || cp -p -- "$index" "$W/index" || return 1
  GIT_INDEX_FILE="$W/index" GIT_OBJECT_DIRECTORY="$W/objects" GIT_ALTERNATE_OBJECT_DIRECTORIES="$objects" git -C "$TOP" add -A 2> /dev/null \
    && GIT_INDEX_FILE="$W/index" GIT_OBJECT_DIRECTORY="$W/objects" GIT_ALTERNATE_OBJECT_DIRECTORIES="$objects" git -C "$TOP" write-tree 2> /dev/null
}
between() { # <tree> <tree>: the files that differ
  local objects; objects="$(git -C "$TOP" rev-parse --path-format=absolute --git-path objects)"     # before the variables below, which would answer in its place
  GIT_OBJECT_DIRECTORY="$W/objects" GIT_ALTERNATE_OBJECT_DIRECTORIES="$objects" \
    git -C "$TOP" -c core.quotePath=false diff-tree -r --name-only --no-renames "$1" "$2" 2> /dev/null || echo "(the list could not be read)"
}
machine() { # the paths that say where this computer keeps things, as a list: never a prefix such as /home, which can be a page. One of a single word, as /app
  # in a container, can be a page too, and so can what follows it: what it really holds stands for it
  local p; local -a all=()
  for p in "$TOP" "$(realpath -- "$TOP")" "${HOME:-}" "$DIR" "$(jq -r '.dir // empty' <<< "$S")"; do
    p="${p%/}"
    if [[ "$p" == /*/* ]]; then all+=("$p"); elif [ -n "$p" ]; then all+=("$p"/* "$p"/.[!.]*); fi
  done
  jq -nc '$ARGS.positional | unique' --args -- ${all[@]+"${all[@]}"}
}
# Whether a text holds one of them, whole: /home/dev is not in /home/developers
HOLDS='def holds($paths): . as $t | any($paths[]; . as $p | $t | split($p)[1:] | any(.[]; test("^[\\p{L}\\p{N}_-]") | not));'
one_value() { # <JSON>: its four keys in order, or nothing. Read as a stream, since jq keeps the last of two keys that are the same; each object ends
  # with one event without a value, so that a line of one object, and of nothing else, has a single one
  jq -cn --stream --argjson paths "$(machine)" "$HOLDS"'
    def text($most): type == "string" and length > 0 and length <= $most and (test("^\\s|\\s$|[\\p{C}\\p{Zl}\\p{Zp}|`<>]") | not) and (holds($paths) | not);
    def amount: type == "number" and . >= 0 and . <= 1e15;
    [inputs] | select([.[] | select(length == 1)] | length == 1) | map(select(length == 2))
    | select(all(.[]; (.[0] | length) == 1) and (map(.[0][0]) | sort) == ["ceiling", "unit", "value", "what"])
    | map({key: .[0][0], value: .[1]}) | from_entries
    | select((.what | text(200)) and (.unit | text(20)) and (.value | amount) and (.ceiling | amount)) | {what, value, unit, ceiling}' <<< "$1" 2> /dev/null
}
answer() { # <what the command printed> <its exit code> -> STATUS, WHY, LINES
  local line v none=0 over
  STATUS=failed; WHY=""; LINES="[]"; : > "$W/values"
  case "$2" in 0|1) ;; *) WHY="the command failed, exit $2"; return ;; esac
  while IFS= read -r line || [ -n "$line" ]; do
    line="${line%$'\r'}"; v=""
    case "$line" in
      "measure: no-page") none=$((none + 1)); continue ;;
      "measure: {"*) v="$(one_value "${line#measure: }")" || v="" ;;
    esac
    [ -n "$v" ] || { WHY="a line measure: is not one that the tooling accepts"; return; }
    printf '%s\n' "$v" >> "$W/values"
  done < <(grep -aiE '^[[:space:]]*measure[[:space:]]*:' "$1" | tr '\000' '\001')     # bash drops a null byte: made one that no line accepts
  v="$(jq -sc . "$W/values")"; over="$(jq '[.[] | select(.value > .ceiling)] | length' <<< "$v")"
  if [ "$none" -eq 0 ] && [ "$v" = "[]" ]; then WHY="the command printed no line measure:"
  elif [ "$none" -gt 1 ] || jq -e 'group_by([.what, .unit]) | any(length > 1)' <<< "$v" > /dev/null; then WHY="the command gave the same thing twice"
  elif [ "$none" -eq 1 ] && [ "$v" != "[]" ]; then WHY="the command gave values, and said that there is no page"
  elif [ "$over" -gt 0 ] && [ "$2" -eq 0 ]; then WHY="a ceiling is passed, and the command exited 0"
  elif [ "$over" -eq 0 ] && [ "$2" -eq 1 ]; then WHY="no ceiling is passed, and the command exited 1"
  elif [ "$none" -eq 1 ]; then STATUS=no-page
  else STATUS=measured; LINES="$v"; fi
}
concerned() { # <name> <root> <phase>: those of PATHS that are of this entry; a directory of the plan stands for its files. 1: they cannot be told
  local p rc=0; local -a globs
  p="$(jq -r --arg n "$1" --arg r "$2" '.[] | select(.name == $n and .root == $r) | .paths[]' <<< "$ENTRIES")" || return 1
  [ -n "$p" ] || return 0
  mapfile -t globs <<< "$p"
  bash "$HERE/profile.sh" regex "${globs[@]}" > "$W/regex" && : > "$W/listed" || return 1
  for p in ${PATHS[@]+"${PATHS[@]}"}; do
    if [ "$3" = before ] && [ -d "$TOP/${p%/}" ] && [ ! -L "$TOP/${p%/}" ]; then git -C "$TOP" --literal-pathspecs -c core.quotePath=false ls-files --full-name -- "${p%/}/"; else printf '%s\n' "$p"; fi >> "$W/listed" || return 1
  done
  awk '!seen[$0]++' "$W/listed" > "$W/once" || return 1
  grep -E -f "$W/regex" -- "$W/once" || rc=$?
  [ "$rc" -le 1 ]     # 1: none of them is
}
table() { # what is written of the measures: composed from the state alone, so that it is the same wherever it is asked for
  jq -r --arg title "$MEASURES" '
    def cell($over): if . == null then "not measured" else "\(.value) \(.unit)" + (if $over and .value > .ceiling then ", above" else "" end) end;
    $title, "", "Measure \(.mark). A production build, by the command of the product, against its own ceilings.",
    (.entries[] | select(.active) | .measures as $m | $m.before as $b | $m.after as $a
      | "", "#### \(.name) at `\(.root)`, installed version \(.version)", "",
        (if $b == null then "- Before: not measured, it was not asked for before the first change."
         elif $b.status == "failed" then "- Before: not measured, \($b.reason)."
         else "- Before: commit `\($b.commit[0:12])`, the branch untouched" + ({"no-page": ", no page is affected", "unchanged": ", no file of the plan was of it"}[$b.status] // "") + "."
           + (if $b.base != $a.base then " `main` has moved since: the change now starts from `\($a.base[0:12])`." else "" end) end),
        (if $a.status == "failed" then "- After: NOT MEASURED, \($a.reason)." elif $a.status == "no-page" then "- After: no page is affected."
         elif $a.status == "unchanged" then "- After: no file of it has changed." elif $a.over > 0 then "- After: \($a.over) above the ceiling." else "- After: within the ceilings." end),
        ([$a.lines[] | . as $x | {after: $x, before: (first(($b.lines // [])[] | select(.what == $x.what and .unit == $x.unit)) // null)}]
         + [($b.lines // [])[] | . as $x | select(any($a.lines[]; .what == $x.what and .unit == $x.unit) | not) | {after: null, before: $x}]
         | if . == [] then empty else "", "| What | Before | After | Ceiling |", "| --- | ---: | ---: | ---: |",
             (.[] | (.after // .before) as $x | "| `\($x.what)` | \(.before | cell(false)) | \(.after | cell(true)) | \($x.ceiling) \($x.unit) |") end))' <<< "$S"
}
in_force() { # the measure of now, within its ceilings, of this very work tree; or the exit
  local bad now
  bad="$(jq -r 'if .mark == null then "it was not made since step 6 last began" else first(.entries[] | select(.active) | .name as $n | .measures.after
    | if . == null then "\($n) was not measured" elif .status == "failed" then "\($n): \(.reason)" elif .over > 0 then "\($n): a ceiling is passed" else empty end) // empty end' <<< "$S")"
  [ -z "$bad" ] || die 10 "no measure to rely on, $bad: technology.sh measure after $DIR"
  scratch; now="$(tree)" && [ -n "$now" ] || die 2 "what the work tree holds cannot be read"
  jq -e --arg t "$now" 'all(.entries[] | select(.active); .measures.after.tree == $t)' <<< "$S" > /dev/null || die 10 "the work tree changed since it was measured: do step 6 again"
}
has_table() { # <file>
  local text; text="$(table)" || die 2 "the table of the measures cannot be composed"
  [[ "$(< "$1")" == *"$text"* ]] && [ "$(grep -cxF -- "$MEASURES" "$1")" -eq 1 ] || die 9 "$1 does not hold the table of the last measure, once and as it is: $DIR/measure.md"
}
cmd_measure() { # before|after <dir>
  local phase="${1:-}" rc=0 mark own why="" head base from to file k=0 name root command code result bad=0
  [ $# -eq 2 ] && case "$phase" in before|after) true ;; *) false ;; esac || die 2 "$USAGE"
  begin "$2"; scratch
  read_state || rc=$?; usable "$rc"; all_given
  mark="$(od -An -N6 -tx1 /dev/urandom | tr -d ' \n')"; [ -n "$mark" ] || die 2 "no random mark"
  if [ "$phase" = after ]; then
    # From here on nothing is current; another call that begins puts its own mark, and this one then writes nothing
    change "$UNMEASURED"; change --arg m "$mark" '.mark = $m'; write_state; rm -f -- "${DIR:?}/measure.md"
  fi
  jq -c '.entries[] | select(.active) | {name, root}' <<< "$S" > "$W/measured"
  [ -s "$W/measured" ] || { echo "technology: nothing to measure"; return 0; }
  head="$(git -C "$TOP" rev-parse -q --verify HEAD)" && base="$(git -C "$TOP" merge-base HEAD refs/remotes/origin/main 2> /dev/null || git -C "$TOP" merge-base HEAD main 2> /dev/null)" || die 2 "no main to compare with"
  # What is certified is the tree that frames the list of the files: a file that comes in between would be in the one and not in the other
  from="$(tree)" && [ -n "$from" ] || die 2 "what the work tree holds cannot be read"
  if [ "$phase" = after ]; then changed
  elif [ "$head" != "$base" ] || [ -n "$(git -C "$TOP" status --porcelain --untracked-files=all)" ]; then why="it was asked for once the branch had changed"
  elif [ ! -s "$DIR/plan-files.txt" ]; then why="the list of the files of the plan was not there"
  else places "$DIR/plan-files.txt"; fi
  to="$(tree)" && [ -n "$to" ] || die 2 "what the work tree holds cannot be read"
  if [ "$to" != "$from" ]; then
    [ "$phase" = before ] || die 10 "the work tree changed while the files were listed: nothing is measured, begin step 6 again"
    why="${why:-the work tree changed while the files were listed}"
  fi
  flock -u 9     # a build is long, and what it leaves running must hold nothing
  : > "$W/results"
  while IFS= read -r result <&8; do
    name="$(jq -r .name <<< "$result")"; root="$(jq -r .root <<< "$result")"; k=$((k + 1)); file="$DIR/measure-$phase-$mark-$k"; code=0     # of this call alone: another can be at work
    STATUS=failed; WHY="$why"; LINES="[]"; to="$from"
    if [ -z "$why" ]; then
      command="$(jq -r --arg n "$name" --arg r "$root" 'first(.[] | select(.name == $n and .root == $r) | .measure) // empty' <<< "$ENTRIES")"
      own=0; concerned "$name" "$root" "$phase" > "$W/paths" || { own=1; : > "$W/paths"; }
      if [ -z "$command" ]; then WHY="the profile no longer declares it"
      elif [ "$own" -ne 0 ]; then WHY="the files concerned could not be listed"
      elif [ ! -s "$W/paths" ]; then STATUS=unchanged
      else
        (cd "$TOP" && exec bash -c "$command" < "$W/paths" > "$file.out" 2> "$file.err" 8<&- 9>&-) || code=$?
        cp -- "$file.out" "$W/printed" 2> /dev/null || die 2 "cannot read $file.out"
        answer "$W/printed" "$code"
        to="$(tree)" && [ -n "$to" ] || die 2 "what the work tree holds cannot be read"
        [ "$to" = "$from" ] || { STATUS=failed; LINES="[]"; WHY="the work tree changed while the command ran"; between "$from" "$to" | sed 's/^/changed while the command ran: /' >&2; }
        [ "$STATUS" != failed ] || echo "technology: $name at $root, $phase: $WHY. What it printed is in $file.out and $file.err" >&2
      fi
    fi
    jq -c --arg s "$STATUS" --arg y "$WHY" --arg c "$head" --arg b "$base" --arg t "$from" --argjson l "$LINES" --argjson ran "$([ -n "$why" ] || [ ! -s "$W/paths" ] || [ -z "$command" ] && echo 0 || echo 1)" \
      '. + {ran: $ran, measure: {status: $s, reason: (if $s == "failed" then $y else null end), commit: $c, base: $b, tree: $t, lines: $l, over: ([$l[] | select(.value > .ceiling)] | length)}}' <<< "$result" >> "$W/results"
    # What follows would no longer be measured on an untouched branch
    [ "$phase" = after ] || [ -n "$why" ] || [ "$to" = "$from" ] || why="the command of another technology had changed the work tree"
    from="$to"
  done 8< "$W/measured"
  # The state as it is now, if it is still that of this call
  lock || die 2 "cannot lock $STATE"
  find_run; rc=0; read_state || rc=$?; usable "$rc"
  [ "$phase" = before ] || [ "$(jq -r '.mark // empty' <<< "$S")" = "$mark" ] || die 2 "another step 6 has begun since: this measure is left aside"
  change --slurpfile r "$W/results" --arg p "$phase" '.entries |= map(. as $e | (first($r[] | select(.name == $e.name and .root == $e.root)) // null) as $x
    | if $x == null then . else .measures = ({runs: 0, before: null, after: null} + (.measures // {})) | .measures.runs += $x.ran
        # A baseline made in time is not lost for one that comes too late
        | if $p == "before" and $x.measure.status == "failed" and (.measures.before.status // "failed") != "failed" then . else .measures[$p] = $x.measure end end)'
  write_state
  if [ "$phase" = before ]; then
    jq -r '.entries[] | select(.active) | "technology: before, \(.name) at \(.root): " + (.measures.before | if .status == "failed" then "not measured, \(.reason). It stops nothing" elif .status == "measured" then "\(.lines | length) value(s), \(.over) above the ceiling already" else .status end)' <<< "$S"
    return 0
  fi
  table > "$W/table" && cp -- "$W/table" "$DIR/measure.md" 2> /dev/null || die 2 "cannot write $DIR/measure.md"
  cat -- "$DIR/measure.md"
  bad="$(jq '[.entries[] | select(.active) | .measures.after | select(. == null or .status == "failed" or .over > 0)] | length' <<< "$S")"
  [ "$bad" -eq 0 ] || die 10 "step 6 fails: a ceiling is passed, or what the command answered is not a measure"
}
cmd_measured() { # output|receipt|body <file>: `output` keeps the line of the development server, the two others compare with what was kept and write nothing
  local rc=0 line
  [ $# -eq 2 ] && [ -f "$2" ] && case "$1" in output|receipt|body) true ;; *) false ;; esac || die 2 "$USAGE"
  DIR="$(dirname "$(realpath -- "$2")")"
  (lookup) > /dev/null || rc=$?
  case "$rc" in 0) ;; 1) return 0 ;; *) exit 2 ;; esac
  in_session "${CLAUDE_CODE_SESSION_ID:-}" || die 2 "the profile declares technologies, and there is no session whose measure could be read: CLAUDE_CODE_SESSION_ID is not set"
  find_run; lock || die 2 "cannot lock $STATE"
  read_state || rc=$?
  usable "$rc" "the profile declares technologies, and "; DIR="$(jq -r .dir <<< "$S")"; all_given
  jq -e 'any(.entries[]; .active)' <<< "$S" > /dev/null || return 0
  in_force; has_table "$2"
  line="$(grep -E '^Development server:' "$2")"
  if [ "$1" = output ]; then
    [[ "$line" != *$'\n'* ]] && [[ "$line" =~ $SERVER ]] && [ "${#line}" -le 300 ] && jq -en --arg l "$line" --argjson p "$(machine)" "$HOLDS"'$l | holds($p) | not' > /dev/null \
      || die 9 "$2 does not hold one line \"Development server: errors read, <what was seen>.\" or \"Development server: errors not read, <why>.\", without a path of this computer"
    [ "$(jq -r '.server // empty' <<< "$S")" = "$line" ] || { change --arg l "$line" '.server = $l'; write_state; }
  else
    [ "$(jq -r '.server // empty' <<< "$S")" != "" ] || die 10 "the output of step 6 was not recorded since the last measure: verified-diff.sh record comes first"
    [ "$line" = "$(jq -r .server <<< "$S")" ] || die 9 "$2 does not hold, once, the line on the development server of the latest step 6"
  fi
}
cmd_recorded() { # <state> <run_id>: built key by key, since it is published. 1: the state is of another run; 2: it says nothing sure. An empty list is a
  # selection that was accepted and holds nothing: not one that was refused, nor one whose technology could not be given
  local rc=0
  [ $# -eq 2 ] || die 2 "$USAGE"
  STATE="$1"; RUN="$2"; read_state || rc=$?
  case "$rc" in 0|3) ;; 1) exit 1 ;; *) die 2 "$BROKEN" ;; esac
  jq -ec 'def count: type == "number" and . >= 0 and . == floor;
    def values: if . == null then null elif .status == "measured" then (.lines | length) elif .status == "failed" then null else 0 end;
    select(.partial == null)
    | (.refused == true or any(.entries[]; .active and .gives == 0)) as $unsure
    | [.entries[] | select(.gives > 0) | {name, version, guide_sha256: .delivered.guide_sha256, bytes: .delivered.bytes, step, late, restorations: .delivered.restorations,
        measures: {runs: (.measures.runs // 0), before: (.measures.before | values), after: (.measures.after | values), over: (.measures.after | if values == null then null else .over end)}}]
    | select(. != [] or ($unsure | not))
    | select(all(.[]; (.name | test("^[a-z0-9][a-z0-9-]{0,40}$")) and (.version | test("^[0-9]+\\.[0-9]+\\.[0-9]+([-+][0-9A-Za-z.+-]{1,60})?$"))
        and (.guide_sha256 | test("^[0-9a-f]{64}$")) and (.step | count)))' <<< "$S" || die 2 "the state does not say all that the run was given"
}

# ---- after a compaction ----------------------------------------------------------------------------------------------------------
cmd_restore() { # <name>
  local name="$1" rc=0 file why="" dir="<the scratch directory of the run>" anew=""
  local -r ANEW=1
  RUNS="${RUN_LOG_DIR:-${CLAUDE_PROJECT_DIR:-$(pwd)}/.claude/logs/runs}"
  in_session "$(jq -r '.session_id // empty' 2> /dev/null)" || return 0
  [ -e "$STATE" ] || return 0
  find_run
  if ! lock; then why="its state is locked"
  else
    read_state || rc=$?
    if [ "$rc" -eq 2 ]; then why="its state cannot be read"; anew=$ANEW
    elif [ "$rc" -eq 3 ]; then why="the last list was refused, and nothing is current since. Correct it first"; anew=$ANEW; dir="$(jq -r .dir <<< "$S")"
    elif [ "$rc" -eq 1 ] && [ "$RECORD" != unknown ]; then return 0     # another run, that begins
    elif [ "$rc" -eq 1 ]; then why="this run has no record that can be read, and what is kept is of another one"; anew=$ANEW
    else
      jq -e --arg n "$name" 'any(.entries[]; .name == $n and .active)' <<< "$S" > /dev/null || return 0
      dir="$(jq -r .dir <<< "$S")"; file="$(jq -r --arg n "$name" '.texts[$n].file // empty' <<< "$S")"
      if [ "$RECORD" = unknown ]; then why="this run has no record that can be read, and what is kept could be of an earlier one"; anew=$ANEW
      elif ! jq -e --arg n "$name" 'any(.entries[]; .name == $n and .active and .given)' <<< "$S" > /dev/null; then why="it was selected and is not given yet"
      elif [ "$RECORD" = closed ]; then why="the record of this run was closed while the session goes on"
      elif [ -f "$file" ] && [ -r "$file" ] && [ "$(sha < "$file")" = "$(jq -r --arg n "$name" '.texts[$n].sha256' <<< "$S")" ]; then
        S="$(jq -c --arg n "$name" '.texts[$n].restorations += 1 | .entries |= map(if .name == $n and .active and .given then .delivered.restorations += 1 else . end)' <<< "$S")"; (write_state) 2> /dev/null || true
        cat -- "$file"; return 0
      else why="its text, $file, is missing or was changed"; fi
      S="$(jq -c --arg n "$name" '.entries |= map(if .name == $n and .active then .given = false else . end)' <<< "$S")"; (write_state) 2> /dev/null || true
    fi
  fi
  [ -z "$anew" ] || anew="$HERE/technology.sh select $dir again, then "
  printf '%s\n' "The knowledge of $name that this run relies on is not in the conversation after the compaction: $why. Do no other work without it. Once no review is running, run, from the repository root, ${anew}$HERE/technology.sh give $dir, and read what it gives. If that is refused, follow $HERE/steps/2-plan.md, or declare the stop. If the run has ended, there is nothing to do."
}

[ $# -ge 1 ] || die 2 "$USAGE"
cmd="$1"; shift
if [ "$cmd" = recorded ]; then cmd_recorded "$@"; exit; fi
if [ "$cmd" = restore ]; then [ $# -eq 1 ] || die 2 "$USAGE"; cmd_restore "$1"; exit 0; fi
work_tree
case "$cmd" in
  declared) [ $# -eq 0 ] || die 2 "$USAGE"; declared; jq -r '.[] | "technology: \(.name) at \(.root)"' <<< "$ENTRIES" ;;
  select) [ $# -ge 2 ] || die 2 "$USAGE"; still_declared; cmd_select "$@" ;;
  give) cmd_give "$@" ;;
  reviewers) cmd_reviewers "$@" ;;
  holds) cmd_holds "$@" ;;
  measure) [ $# -eq 2 ] || die 2 "$USAGE"; still_declared; cmd_measure "$@" ;;
  measured) cmd_measured "$@" ;;
  *) die 2 "$USAGE" ;;
esac
