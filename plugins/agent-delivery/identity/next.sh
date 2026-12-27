# Sourced by claude-agent.sh for `claude-agent next <name> [--issue <n>]` (atseandco/agent-delivery#48): starts the next piece of work in a free
# workspace of a product, after a yes typed in a terminal. No model takes part before the session opens.
#
# 1. The workspace: the first one of the table's line that is free, which is then brought to an up-to-date default branch. Free: its work tree is
#    clean, on the default branch, without a commit of its own; no Claude Code session is open in it (sessions.sh) and no launch holds it; none of its
#    branches has an open pull request. Why each other one is not is said.
# 2. The item: the first that the board says can start (board.sh), or the one of --issue. It is refused, or passed over for the next one:
#    - blocked, at its attempts, closed by an open pull request: what the board says;
#    - taken: a launch holds its lock, or a run of it is open in a workspace of this computer where a session is;
#    - its forecast (issue-areas.sh) names a protected path that the maintainer has not opened (protected-paths.sh approved). A directory
#      whose every path is protected needs one of them open; one that holds others too is said, and left to the check of the plan, as is an issue without
#      a forecast;
#    - beyond the profile's `launch_limits`: as many issues under way as `in_progress` says, or an issue under way that names a same resource of `exclusive`.
#      Under way: taken, as above, or closed by an open pull request, by its text or by a link made by hand.
#    Then what is left of the second reviewer's quota is shown, for five hours and for the week, with when each comes back (codex-quota.sh of
#    skills/fix-issue, atseandco/agent-delivery#72): every command of the board calls that reviewer. Below a threshold it warns, and names the
#    work under way; below a lower one nothing starts, unless the person asks for it with --low-quota. A quota that is not known is said, and refuses nothing.
# 3. The question. Then, under one guard for the product (flock): the workspace, the item and the limits are read again, on GitHub
#    too, and the issue's lock is written. The workspace is checked and updated under it as well, so that main never moves beneath a session.
# 4. The session, with the item's command as its first prompt; the lock is removed when it ends.
#
# A lock is a file, <state>/agent-delivery/locks/<owner>--<name>/<issue>.json, <state> being $XDG_STATE_HOME or ~/.local/state: the process of this
# command, with its start time and the boot, since a number is used again. When that process is no more, and no session is open in the lock's
# workspace, the session died: it is said before the question, and only the yes takes its place. A lock that cannot be read holds its issue.
#
# What it does not see: a session on another computer; a session opened by hand that has not started a run; the paths that the forecast forgets.
#
# dispatch.sh shares all of it but the question: product, choose, show and take. ALONE=1 when nobody is there to answer: `alone` and `asks`, which
# dispatch.sh defines, then refuse what only a person may start. BACK is the record of a session that is taken up again: its workspace is
# the only one, and `as_left`, of dispatch.sh too, takes the place of the checks of a free one. DRY=1 when it only simulates: no lock is made, and no clone is changed.
#
# From the caller: ID_DIR, the table, die, usage, identity (sets AS, the command that runs another with the identity of a workspace, or ERR).

. "$ID_DIR/sessions.sh" || die 1 "missing: $ID_DIR/sessions.sh"
. "$ID_DIR/clone.sh" || die 1 "missing: $ID_DIR/clone.sh"
ALONE=0 DRY=0 BACK="" LOW=0
BOARD="$ID_DIR/../skills/board/board.sh" FIX="$ID_DIR/../skills/fix-issue"

as() { (cd "$DIR" && "${AS[@]}" "$@"); }
pages() { as gh api --method GET --paginate --slurp "$1" | jq 'add // []'; }
shown() { echo "${1##*/}"; }

# ---- the locks ---------------------------------------------------------------------------------------------------------
# lock_state <file>: STATE is live, dead or unreadable, and SAYS tells it; L_DIR is its workspace
lock_state() {
  local pid started boot at
  L_DIR=""
  if ! { read -r pid && read -r started && read -r boot && read -r L_DIR && read -r at; } \
    < <(jq -er 'select(all(.pid, .started, .boot, .workspace, .at; . != null)) | .pid, .started, .boot, .workspace, .at' "$1" 2> /dev/null); then
    STATE=unreadable SAYS="its lock cannot be read: look at $1"; return
  fi
  SAYS="started in $(shown "$L_DIR") at $at"
  if alive "$pid" "$started" "$boot"; then STATE=live
  elif [ ! -d "$L_DIR" ]; then STATE=dead
  elif ! open_sessions "$L_DIR"; then STATE=live SAYS="$SAYS, and whether its session is still open cannot be told: $ERR"
  elif [ -n "$SESSIONS" ]; then STATE=live SAYS="$SAYS; its launcher is gone, a session is open there (process $SESSIONS)"
  else STATE=dead; fi
}

# read_locks: TAKEN[issue] and DEAD[issue], why; HELD[workspace], the issue
read_locks() {
  local f n
  TAKEN=() DEAD=() HELD=()
  for f in "$LOCKS"/*.json; do
    [ -e "$f" ] || continue
    n="${f##*/}"; n="${n%.json}"
    lock_state "$f"
    if [ "$STATE" = dead ]; then DEAD[$n]="$SAYS"; else TAKEN[$n]="$SAYS"; [ -z "$L_DIR" ] || HELD[$L_DIR]="$n"; fi
  done
  for n in "${!RUNS[@]}"; do [ -n "${TAKEN[$n]:-}" ] || TAKEN[$n]="${RUNS[$n]}"; done
}

# One launch at a time, for the product: what is read under the guard holds until it is left
guard() { [ "$DRY" -eq 1 ] || { mkdir -p "$LOCKS" && exec 9> "$LOCKS/.guard" && flock -w 120 9; }; }
unguard() { exec 9>&-; }

release() { # the lock of this very process, and no other
  [ -n "$MINE" ] || return 0
  [ "$(jq -r '"\(.pid) \(.started)"' "$MINE" 2> /dev/null)" != "$$ $(started_of $$)" ] || rm -f "$MINE"
}

# ---- the workspace -----------------------------------------------------------------------------------------------------
# read_session <clone>: OPEN[clone], why it is not free, and RUNS[issue] of the runs that are open there
read_session() {
  local f n
  OPEN[$1]=""
  if ! open_sessions "$1"; then OPEN[$1]="whether a session is open cannot be told: $ERR"; return; fi
  [ -n "$SESSIONS" ] || return 0
  OPEN[$1]="a Claude Code session is open in it (process $SESSIONS)"
  for f in "$1"/.claude/logs/runs/run-*.json; do
    n="$(jq -r 'select(.status == "open") | .issue | numbers' "$f" 2> /dev/null)"
    [ -z "$n" ] || RUNS[$n]="a run is open in $(shown "$1")"
  done
}

read_pulls() { pages "repos/$1/pulls?state=open&per_page=100" > "$TMP/pulls"; }

# free <clone>: fails, with ERR, when it is not. The first clone whose identity is right gives the repository, its default branch and its pull requests
free() {
  local n
  DIR="$1"
  [ "$(git -C "$1" rev-parse --show-toplevel 2> /dev/null)" = "$(cd "$1" && pwd -P)" ] || { ERR="it is not a git clone"; return 1; }
  [ "${OPEN[$1]}" = "" ] || { ERR="${OPEN[$1]}"; return 1; }
  identity "$I" "$1" || return 1
  if [ -z "$REPO" ]; then
    n="$(jq -er .repository "$1/.claude/agent-profile.json" 2> /dev/null)" && [[ "$n" =~ ^[A-Za-z0-9-]+/[A-Za-z0-9._-]+$ ]] || { ERR="it holds no profile that names its repository"; return 1; }
    DEFAULT="$(as gh api --method GET "repos/$n" --jq .default_branch)" && [ -n "$DEFAULT" ] && read_pulls "$n" \
      || { ERR="GitHub cannot be read with its identity"; return 1; }
    REPO="$n" LOCKS="${XDG_STATE_HOME:-$HOME/.local/state}/agent-delivery/locks/${n/\//--}"
  fi
  # From here to the update, no other launch may take it: main would move beneath its session
  guard || { ERR="the locks in $LOCKS cannot be taken"; return 1; }
  read_locks; read_session "$1"
  if [ -n "${OPEN[$1]}" ]; then ERR="${OPEN[$1]}"; elif unused "$1" && { [ "$DRY" -eq 1 ] || [ -n "$BACK" ] || update "$1"; }; then unguard; return 0; fi
  unguard; return 1
}

# unused <clone>: whether nothing is under way in it, by what was read of the locks and of the pull requests, and by its own state now
unused() {
  local at changes branch n
  [ -z "${HELD[$1]:-}" ] || { ERR="the launch of #${HELD[$1]} holds it"; return 1; }
  waits() { jq -r --arg b "$1" --arg r "$REPO" 'first(.[] | select(.head.ref == $b and (.head.repo.full_name // "" | ascii_downcase) == ($r | ascii_downcase)) | "#\(.number)") // empty' "$TMP/pulls"; }
  if [ -z "$BACK" ]; then
    at="$(git -C "$1" symbolic-ref -q --short HEAD)" || { ERR="it is on no branch, not on $DEFAULT"; return 1; }
    if [ "$at" != "$DEFAULT" ]; then
      n="$(waits "$at")"; ERR="it is on $at, ${n:+whose pull request $n is open}"; [ -n "$n" ] || ERR="${ERR}not on $DEFAULT"; return 1
    fi
    changes="$(git -C "$1" status --porcelain --untracked-files=normal)" || { ERR="git status failed"; return 1; }
    [ -z "$changes" ] || { ERR="its work tree is not clean: $(cut -c 4- <<< "$changes" | head -n 8 | paste -sd ' ' -)"; return 1; }
  fi
  while IFS= read -r branch; do
    n="$(waits "$branch")"; [ -z "$n" ] || { ERR="its branch $branch has an open pull request, $n"; return 1; }
  done < <(if [ -n "$BACK" ]; then git -C "$1" symbolic-ref -q --short HEAD; else git -C "$1" for-each-ref --format='%(refname:short)' refs/heads; fi)
  [ -z "$BACK" ] || as_left "$1"
}
update() { # <clone>
  to_default "$1" "$DEFAULT" "$TMP" "${AS[@]}" || return 1
  [ "$(git -C "$1" rev-parse HEAD)" = "$(git -C "$1" rev-parse "refs/remotes/origin/$DEFAULT")" ] || { ERR="its $DEFAULT holds commits of its own"; return 1; }
}

# ---- the item ----------------------------------------------------------------------------------------------------------
issue_file() { # <n>: the issue, read once
  [ ! -s "$TMP/issue.$1" ] || return 0
  as gh api --method GET "repos/$REPO/issues/$1" > "$TMP/issue.new" && mv "$TMP/issue.new" "$TMP/issue.$1"
}
forecast() { issue_file "$1" && jq -L "$FIX" 'include "issue-areas"; .body | parsed' "$TMP/issue.$1"; }   # {areas, resources, wrong}

# The open pull requests that close an issue, those linked by hand included, which no word of their text shows to the board
LINKS='query($owner: String!, $repo: String!, $endCursor: String) { repository(owner: $owner, name: $repo) { pullRequests(states: OPEN, first: 100, after: $endCursor) {
  pageInfo { hasNextPage endCursor } nodes { number closingIssuesReferences(first: 100) { pageInfo { hasNextPage } nodes { number repository { nameWithOwner } } } } } } }'
read_links() { # LINKED[issue], the pull request
  local n by
  as gh api graphql --paginate --slurp -f owner="${REPO%%/*}" -f repo="${REPO#*/}" -f query="$LINKS" > "$TMP/links" \
    && jq -r --arg r "$REPO" 'if (.[-1].data.repository.pullRequests.pageInfo.hasNextPage) or any(.[].data.repository.pullRequests.nodes[]; .closingIssuesReferences.pageInfo.hasNextPage) then error("not whole") else
      .[].data.repository.pullRequests.nodes[] | .number as $by | .closingIssuesReferences.nodes[] | select((.repository.nameWithOwner | ascii_downcase) == ($r | ascii_downcase)) | "\(.number) \($by)" end' "$TMP/links" > "$TMP/linked" 2> /dev/null \
    || { ERR="the issues that the open pull requests close cannot be read"; return 1; }
  LINKED=(); while read -r n by; do LINKED[$n]="$by"; done < "$TMP/linked"
}

under_way() { # the issues under way, one a line; <n> is left out
  { printf '%s\n' ${TAKEN[@]+"${!TAKEN[@]}"} ${LINKED[@]+"${!LINKED[@]}"}; jq -r '.closing | keys[]' "$TMP/board"; } | grep -vx "$1" | grep . | sort -nu
}

# within_limits <n>: fails, with ERR, beyond the profile's launch_limits
within_limits() {
  local max others mine r m
  max="$(jq -r '.launch_limits.in_progress // empty' "$PROFILE")"
  others="$(under_way "$1")"
  if [ -n "$max" ] && [ "$(grep -c . <<< "$others")" -ge "$max" ]; then
    ERR="$(grep -c . <<< "$others") of $max under way: $(sed 's/^/#/' <<< "$others" | paste -sd ' ' -) (launch_limits.in_progress of the profile)"; FULL=1; return 1
  fi
  jq -e '.launch_limits.exclusive' "$PROFILE" > /dev/null || return 0
  mine="$(forecast "$1")" || { ERR="#$1 cannot be read"; return 1; }
  mine="$(jq -c --slurpfile p "$PROFILE" '[.resources[] | select(IN($p[0].launch_limits.exclusive[]))]' <<< "$mine")"
  [ "$mine" != "[]" ] || return 0
  for m in $others; do
    r="$(forecast "$m")" || { ERR="#$m is under way, and the resources that it takes cannot be read"; return 1; }
    r="$(jq -r --argjson mine "$mine" 'if .wrong.resources then "?" else [.resources[] | select(IN($mine[]))] | join(", ") end' <<< "$r")"
    if [ "$r" = "?" ]; then note "#$m is under way and does not say its resources: whether it takes $(jq -r 'join(", ")' <<< "$mine") is not known"
    elif [ -n "$r" ]; then ERR="$r is taken by #$m (launch_limits.exclusive of the profile)"; return 1; fi
  done
}

in_clone() { (cd "$DIR" && AGENT_PROFILE="$PROFILE" CLAUDE_PROJECT_DIR="$DIR" "$@"); }
approved() { (cd "$DIR" && "${AS[@]}" env AGENT_PROFILE="$PROFILE" CLAUDE_PROJECT_DIR="$DIR" bash "$FIX/protected-paths.sh" approved "$@"); }

# paths_open <n>: fails, with ERR, when the forecast names a protected path that nothing opens
paths_open() {
  local said area re total rc
  said="$(forecast "$1")" || { ERR="#$1 cannot be read"; return 1; }
  if jq -e '.wrong.areas' <<< "$said" > /dev/null; then note "the issue does not say its code areas as issue-areas.sh reads them: its protected paths are checked at its plan"; return 0; fi
  git -C "$DIR" -c core.quotePath=false ls-files > "$TMP/tracked"; : > "$TMP/files"
  while IFS= read -r area; do
    [ -n "$area" ] || continue
    if [[ "$area" != *"*"* ]]; then
      # A file, as issue-areas.sh reads it: tracked, or not there yet with a point in its last name
      if grep -qxF -- "$area" "$TMP/tracked" || { [ ! -d "$DIR/$area" ] && [[ "${area##*/}" == *.* ]]; }; then echo "$area" >> "$TMP/files"; continue; fi
      area="$area/**"
    fi
    re="$(in_clone bash "$FIX/profile.sh" regex "$area")"
    # What it holds, and a new file of it, at its first level and below: a pattern may protect one and not the other
    { cat "$TMP/tracked"; sed 's#\*\*/##g; s#\*\*#x#g; s#\*#x#g' <<< "$area"; sed 's#\*\*#x/x#g; s#\*#x#g' <<< "$area"; } | { grep -E -- "$re" || true; } | sort -u > "$TMP/holds"
    in_clone bash "$FIX/protected-paths.sh" - < "$TMP/holds" > "$TMP/protected" || { ERR="the protected paths cannot be told"; return 1; }
    [ -s "$TMP/protected" ] || continue
    total="$(grep -c . "$TMP/holds")"
    if [ "$(grep -c . "$TMP/protected")" -lt "$total" ]; then note "$area holds protected paths too: they are checked at its plan"; continue; fi
    # All of it is protected: one path that the maintainer has opened is enough, a file that is not there yet included, whose name is in their words
    [ -s "$TMP/comments" ] || pages "repos/$REPO/issues/$1/comments?per_page=100" > "$TMP/comments" || { ERR="the comments of #$1 cannot be read"; return 1; }
    jq -r --slurpfile i "$TMP/issue.$1" '($i[0].body, .[].body) // "" | scan("`([^`\n]+)`")[0] | gsub("<[^<>/]+>"; "x") | select(test("^[A-Za-z0-9._/-]*[A-Za-z0-9._-]$"))' "$TMP/comments" \
      | { grep -E -- "$re" || true; } | while IFS= read -r p; do [ -d "$DIR/$p" ] || echo "$p"; done >> "$TMP/protected"
    sort -u -o "$TMP/protected" "$TMP/protected"
    rc=0; approved "$1" --file "$TMP/protected" > "$TMP/answer" 2> "$TMP/err" || rc=$?
    case "$rc" in 0) continue ;; 13) ;; *) ERR="what the maintainer has opened cannot be told: $(head -n 1 "$TMP/err")"; return 1 ;; esac
    [ "$(grep -c '^not open: ' "$TMP/answer")" -ge "$(grep -c . "$TMP/protected")" ] || continue
    ASKS=1 ERR="all of $area is protected, and nothing of it is approved. The maintainer names what the issue may change in a comment that begins with \"Approved\", each path in backticks"; return 1
  done < <(jq -r '.areas[].path' <<< "$said")
  [ -s "$TMP/files" ] || return 0
  rc=0; approved "$1" --file "$TMP/files" > "$TMP/answer" 2> "$TMP/err" || rc=$?
  case "$rc" in
    0) ;;
    13) ASKS=1 ERR="a protected path of its forecast is not approved"$'\n'"$(sed 's/^/  /' "$TMP/answer")"; return 1 ;;
    *) ERR="what the maintainer has opened cannot be told: $(head -n 1 "$TMP/err")"; return 1 ;;
  esac
}
note() { NOTES+=("$1"); }

# quota [<seconds>]: says what is left of the second reviewer's quota; fails, with ERR, when it is too low for the item N to start. With seconds, a
# reading of this computer that is no older serves
quota() {
  local rc=0 beside low=()
  beside="$(under_way "$N" | sed 's/^/#/' | paste -sd ' ' -)"
  [ "$LOW" -eq 0 ] || low=(--low-quota)
  bash "$FIX/codex-quota.sh" check ${low[@]+"${low[@]}"} ${beside:+--beside "$beside"} ${1:+--max-age "$1"} > "$TMP/quota" 2> "$TMP/err" || rc=$?
  case "$rc" in
    0) sed 's/^/Quota     : /' "$TMP/quota" ;;
    16) sed 's/^/Quota     : /' "$TMP/quota"; ERR="$(sed -n 's/^REFUSED: \(.*\) To start all the same.*/\1/p' "$TMP/quota")"; ERR="${ERR%.}"; ERR="${ERR:-the quota of the second reviewer is too low}"; return 1 ;;
    *) echo "Quota     : the quota of the second reviewer could not be looked at: $(head -n 1 "$TMP/err"). Nothing is refused on it" ;;
  esac
}

can_start() { # <row>: fails, with ERR, when the item is not to be started. Sets N, COMMAND_OF and NOTES
  N="$(jq -r .number <<< "$1")" COMMAND_OF="$(jq -r .next <<< "$1")"; NOTES=() ASKS=0; rm -f "$TMP/comments"
  [ -z "${TAKEN[$N]:-}" ] || { ERR="#$N is taken: ${TAKEN[$N]}"; return 1; }
  [ -z "${LINKED[$N]:-}" ] || { ERR="#$N is taken: the open pull request #${LINKED[$N]} closes it"; return 1; }
  [ "$(jq -r .group <<< "$1")" = ready ] || { ERR="#$N cannot start: $(jq -r '.why + "; next: " + .next' <<< "$1")"; return 1; }
  [[ "$COMMAND_OF" =~ ^/[a-z][a-z:-]*\ [A-Za-z0-9-]+$ ]] || { ERR="#$N has no command to start with: $COMMAND_OF"; return 1; }
  [ "$ALONE" -eq 0 ] || alone "$N" || { ERR="#$N is not started: $ERR"; return 1; }
  within_limits "$N" || { ERR="#$N cannot start: $ERR"; return 1; }
  [[ "$COMMAND_OF" != */agent-delivery:fix-issue\ * ]] || paths_open "$N" || { ERR="#$N cannot start: $ERR"; return 1; }
}

# ---- the parts that `next` and the dispatcher share ----------------------------------------------------------------------
line_of() { local n; I=""; for n in "${!NAMES[@]}"; do [ "${NAMES[$n]}" != "$1" ] || I="$n"; done; [ -n "$I" ]; }   # <name>: I, its line of the table

product() { # <name>, whose line is I: its workspaces, and what is open in them
  local d n
  for n in claude jq flock; do command -v "$n" > /dev/null 2>&1 || die 1 "$n not found"; done
  stable_copy
  mapfile -t CLONES < <(clones_of "$I")
  [ "${#CLONES[@]}" -gt 0 ] || die 1 "no workspace of $1 on this computer: ${DIRS[$I]}"

  declare -gA LINKED=() TAKEN=() DEAD=() HELD=() RUNS=() OPEN=()
  REPO="" DEFAULT="" LOCKS="" MINE="" FULL=0 NOTES=()
  TMP="$(mktemp -d)" || die 1 "no temporary directory"
  trap 'release; rm -rf "$TMP"' EXIT

  # The sessions of every workspace, and the runs that are open where there is one
  for d in "${CLONES[@]}"; do read_session "$d"; done
}

choose() { # <name> [<issue>]: the workspace DIR and the item ROW, or nothing starts
  local d f rc chosen="${2:-}" found="" rows=(); ERR=""
  for d in "${CLONES[@]}"; do
    [ -z "$BACK" ] || [ "$d" = "$(jq -r .workspace "$BACK")" ] || continue
    if free "$d"; then found="$d"; break; fi
    echo "$(shown "$d") is not free: $ERR"
  done
  [ -n "$found" ] || [ -z "$BACK" ] || die 1 "its workspace cannot be used: ${ERR:-it is no longer in the table}"
  [ -n "$found" ] || die 1 "no workspace of $1 is free"
  DIR="$found" PROFILE="$found/.claude/agent-profile.json"

  rc=0
  if [ -n "$chosen" ]; then as bash "$BOARD" item --json "$chosen" > "$TMP/board" || rc=$?
  else as bash "$BOARD" --json > "$TMP/board" || rc=$?; fi
  [ "$rc" -eq 0 ] || die 1 "nothing started${chosen:+: #$chosen cannot start}"
  read_links || die 1 "$ERR"
  mapfile -t rows < <(jq -c --arg n "$chosen" '.rows[] | select($n != "" or .group == "ready")' "$TMP/board")
  ROW="" TIP="$(git -C "$DIR" rev-parse HEAD)"
  for f in ${rows[@]+"${rows[@]}"}; do
    if can_start "$f"; then ROW="$f"; break; fi
    [ -z "$chosen" ] || die 1 "$ERR"
    echo "$ERR"; [ "$ALONE" -eq 0 ] || asks
    [ "$FULL" -eq 0 ] || die 1 "nothing started: the work in progress is at its limit"
  done
  [ -n "$ROW" ] || die 1 "the board has nothing that can start"
}

show() {
  local n
  echo
  echo "Workspace : $(shown "$DIR"), on $(git -C "$DIR" symbolic-ref -q --short HEAD || echo "no branch") at $(git -C "$DIR" rev-parse --short=7 HEAD)"
  jq -r '"Item      : #\(.number) \(.title)\(if .priority then "  [\(.priority)]" else "" end)\nWhy       : \(.why)\nCommand   : \(.next)"' <<< "$ROW" | tr -d '\000-\011\013-\037\177'
  for n in ${NOTES[@]+"${NOTES[@]}"}; do echo "Note      : $n"; done
}

take() { # all that was said is read again, on GitHub too, and the lock written, by one launch at a time
  local d again was="${DEAD[$N]:-}" command="$COMMAND_OF"
  guard || die 1 "the locks in $LOCKS cannot be taken"
  RUNS=(); for d in "${CLONES[@]}"; do read_session "$d"; done
  read_locks; rm -f "$TMP"/issue.*
  [ -z "${TAKEN[$N]:-}" ] || die 1 "#$N is taken: ${TAKEN[$N]}"
  [ "${DEAD[$N]:-}" = "$was" ] || die 1 "the lock of #$N has changed: run this command again"
  as bash "$BOARD" item --json "$N" > "$TMP/board" || die 1 "nothing started: #$N can no longer start"
  read_links || die 1 "$ERR"
  again="$(jq -c '.rows[0]' "$TMP/board")"
  can_start "$again" || die 1 "$ERR"
  [ "$COMMAND_OF" = "$command" ] || die 1 "the next command of #$N is now $COMMAND_OF: run this command again"
  read_pulls "$REPO" || die 1 "the open pull requests cannot be read"
  # The workspace last, since the guard holds no command of git that a person types meanwhile
  read_session "$DIR"; ERR="${OPEN[$DIR]}"
  [ -z "$ERR" ] && unused "$DIR" || die 1 "$(shown "$DIR") is no longer free: $ERR. Run this command again"
  [ "$(git -C "$DIR" rev-parse HEAD)" = "$TIP" ] || die 1 "$(shown "$DIR") is no longer free: its $DEFAULT has moved since it was shown. Run this command again"
  jq -n --arg r "$REPO" --argjson i "$N" --arg w "$DIR" --argjson p "$$" --arg s "$(started_of $$)" --arg b "$(cat /proc/sys/kernel/random/boot_id)" --arg at "$(date -u +%FT%TZ)" \
    '{repository: $r, issue: $i, workspace: $w, pid: $p, started: $s, boot: $b, at: $at}' > "$LOCKS/.$N.new" && mv -f "$LOCKS/.$N.new" "$LOCKS/$N.json" || die 1 "the lock of #$N cannot be written"
  MINE="$LOCKS/$N.json"
  unguard
}

# ---- the command -------------------------------------------------------------------------------------------------------
next() {
  local name="" chosen="" rc answer
  while [ $# -gt 0 ]; do case "$1" in
    --issue) [[ "${2:-}" =~ ^[1-9][0-9]*$ ]] || usage; chosen="$2"; shift 2 ;;
    --low-quota) LOW=1; shift ;;
    -*) usage ;;
    *) [ -z "$name" ] || usage; name="$1"; shift ;;
  esac; done
  line_of "$name" || usage
  [ -t 0 ] || die 1 "next asks before it starts anything: run it from a terminal"
  product "$name"; choose "$name" "$chosen"; show
  [ -z "${DEAD[$N]:-}" ] || echo "Note      : its lock was left by a session that died, ${DEAD[$N]}: look there for work that was not pushed. A yes takes its place"
  dispatched "$REPO" "$N"; [ -z "$DISPATCHED" ] || echo "Note      : $DISPATCHED"
  quota || die 1 "nothing started: $ERR. To start all the same: claude-agent next $name --issue $N --low-quota"
  read -r -p "Start it? (yes/no) " answer || answer=""
  case "$answer" in y|yes|Y|Yes|YES) ;; *) die 1 "nothing started" ;; esac

  # The person may have taken their time
  echo "Checking again..."
  take; taken_up "$REPO" "$N"

  # A signal that reaches this command alone must not free the lock of a session that goes on: with a handler, bash waits for the session first
  trap : HUP INT TERM
  rc=0; (cd "$DIR" && exec "${AS[@]}" claude "$COMMAND_OF") || rc=$?
  exit "$rc"
}
