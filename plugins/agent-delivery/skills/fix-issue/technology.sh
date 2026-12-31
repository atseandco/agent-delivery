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
#   technology.sh select <dir> rebased          the same after the rebase of step 9, when no review is left to read what it brings: changes nothing
#   technology.sh give <dir>                    prints what is selected and was not given: each installation, its pages, the guide once a name
#   technology.sh reviewers <dir>               writes <dir>/technology-reviewers.md, what both reviewers get, or removes it when nothing is selected
#   technology.sh holds <input>                 whether the input of a reviewer holds that text, composed again from the state of the run (review.sh mark)
#   technology.sh restore <name>                SessionStart hook, matcher "compact": prints again what was given, from the hook's input on stdin
#
# A place is a path from the root: a file, there or to come, is matched itself; a directory, one that exists or a path ended by "/", only when all its
# tracked files answer alike to each technology. <dir> is the scratch directory of the run, outside the work tree.
#
# The state of a session's run is .claude/logs/runs/<session>.technologies.json, removed when another run begins (hooks/run-record.sh):
#   { schema: "technologies/1", run_id, dir, entries: [ {name, root, version, found: how, step, late, late_step, active, given, gives, docs, pages, missing} ],
# texts: { <name>: {file, sha256, guide_sha256, bytes, restorations} }, refused: true from the moment a list is read until it is accepted }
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
# nothing, each named; 7 (give) a text over LIMIT; 8 (select rebased) a technology that no review can read any more; 9 (holds) the text is not there.
# After 5, 6 or 7 nothing is delivered. restore always exits 0: it says in the context what it could not give back.

set -uo pipefail
export LC_ALL=C.UTF-8

HERE="$(dirname "$(realpath "$0")")"
LIMIT=9900        # characters; Claude Code cuts what a hook prints at 10,000 (https://code.claude.com/docs/en/hooks)
LONG=100          # lines; a longer output goes through a file (SKILL.md, What enters the conversation)
SECTION='## For the reviewers'
TITLE='# The technologies of this change'   # second-input.sh knows it too

die() { local code="$1"; shift; echo "technology: $*" >&2; exit "$code"; }
command -v jq > /dev/null || die 2 "jq is required"
USAGE="usage: technology.sh declared | select <dir> places <file> | plan <file> | edit <path> | work-tree | rebased | give <dir> | reviewers <dir> | holds <input> | restore <name>"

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
  S="$(jq -c 'select(.schema == "technologies/1" and (.run_id | type) == "string" and (.dir | type) == "string" and (.refused | IN(null, true))
    and (.texts | type) == "object" and all(.texts[]; type == "object" and all(.file, .sha256, .guide_sha256; type == "string") and (.restorations | type) == "number")
    and (.entries | type) == "array" and (.texts as $t | all(.entries[]; type == "object" and all(.name, .root, .found; type == "string")
      and all(.late, .active, .given; type == "boolean") and (.gives | type) == "number" and all(.step, .late_step; type | IN("null", "number"))
      and all(.pages, .missing; type == "array" and all(.[]; type == "string"))
      and (if .gives > 0 then all(.version, .docs; type == "string") else (.given | not) end)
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
  local rc=0 row n text had f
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
  while IFS= read -r n; do
    f="$DIR/technology-$n.md"
    if jq -e --arg n "$n" 'index($n) != null' <<< "$had" > /dev/null && [ "$(jq -r --arg n "$n" '.texts[$n].guide_sha256' <<< "$before")" = "$(sha < "$(guide "$n")")" ]; then
      echo "technology: $n has one more installation; its guide is the one given earlier in this run"
      installations "$n" || die 2 "the text of $n cannot be composed"
    elif [ "$(wc -l < "$f")" -gt "$LONG" ]; then
      echo "technology: the knowledge of $n has $(wc -l < "$f") lines: read all of $f now, before anything else"
    else cat -- "$f" || die 2 "cannot read $f"; fi
  done < <(jq -r .name "$W/waiting" | sort -u) > "$W/out"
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
        S="$(jq -c --arg n "$name" '.texts[$n].restorations += 1' <<< "$S")"; (write_state) 2> /dev/null || true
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
if [ "$cmd" = restore ]; then [ $# -eq 1 ] || die 2 "$USAGE"; cmd_restore "$1"; exit 0; fi
work_tree
case "$cmd" in
  declared) [ $# -eq 0 ] || die 2 "$USAGE"; declared; jq -r '.[] | "technology: \(.name) at \(.root)"' <<< "$ENTRIES" ;;
  select) [ $# -ge 2 ] || die 2 "$USAGE"; still_declared; cmd_select "$@" ;;
  give) cmd_give "$@" ;;
  reviewers) cmd_reviewers "$@" ;;
  holds) cmd_holds "$@" ;;
  *) die 2 "$USAGE" ;;
esac
