#!/usr/bin/env bash
# The guards of an agent run (issue #9). Claude Code runs this script as a hook of the
# agent-delivery plugin (hooks/hooks.json), with the hook's JSON input on stdin:
#
#   run-guards.sh pre-tool-use     PreToolUse: refuses, with its reason,
#       - a file edit in the work tree while a review runs (review locks, below) and, then, any
#         Bash command but the declared stop, review.sh, withheld.sh and a few read-only commands;
#       - a git push of a commit that does not contain origin/main, which the hook fetches itself
#         just before deciding;
#       - a bypass of Git hooks: --no-verify, git commit -n, a core.hooksPath override, an include
#         of other configuration, a GIT_CONFIG_* variable, a change under .git/;
#       - once a point is withheld for the repository (skills/fix-issue/withheld.sh, issue #13), a gh
#         command that writes, a commit message or a push that says it, or that cannot be read.
#   run-guards.sh subagent-start   SubagentStart of agent-delivery:reviewer or :security: takes its review lock
#   run-guards.sh subagent-stop    SubagentStop of either: releases it
#   run-guards.sh words            for tests: the words of tool_input.command as the guards read
#                                  them, one JSON array per simple command, markers left out
#   run-guards.sh session-start    SessionStart: on resume, releases the session's own reviewer
#                                  locks, since no subagent outlives its session's process
#
# Review locks are files in .claude/logs/runs/reviews/ of the project, which git ignores:
#   agent.<session_id>.<agent_id>  the reviewer subagent; each of its tool calls refreshes it. It
#                                  lapses after minutes_per_codex_review (run_bounds of the
#                                  repository profile; AGENT_PROFILE overrides it, for tests)
#                                  without a sign of life, since an interrupted subagent may never
#                                  send SubagentStop.
#   codex.<pid>                    review.sh codex: its pid, then its start time as `ps -o lstart=`
#                                  prints it; it ends when that process no longer runs.
# The next tool call removes an ended lock, so that no finished or crashed review leaves the
# session locked.
#
# In a session that nobody watches (AGENT_DELIVERY_DISPATCH, identity/dispatch.sh), the id of each call goes to
# .claude/logs/runs/<session_id>.guards: the dispatcher stops everything when a tool ran without it.
#
# What a guard cannot decide, it refuses, and says why. A shell command can write files or run
# git in ways no hook can fully read: the Bash guards recognise simple commands, and refuse a
# command that hides one from them (a substitution, a shell or wrapper given a string, a git
# alias). One substitution is plain text: a message's value given as $(cat <<'DELIM' ... DELIM),
# its delimiter quoted (quoted_cat, message_values). A refusal that may come from a message's text
# says to pass the message through a file. An unreadable input or a missing tool exits 2, which
# refuses the call.

set -uo pipefail
export LC_ALL=C GIT_TERMINAL_PROMPT=0

ROOT="${CLAUDE_PROJECT_DIR:-$(pwd)}"
BOUNDS="${AGENT_PROFILE:-$ROOT/.claude/agent-profile.json}"
LOCKS="$ROOT/.claude/logs/runs/reviews"
PLUGIN="${CLAUDE_PLUGIN_ROOT:-$(cd "$(dirname "$(realpath "$0")")/.." && pwd)}"
STOP_SCRIPT="$PLUGIN/skills/fix-issue/declare-stop.sh"
REVIEW_SCRIPT="$PLUGIN/skills/fix-issue/review.sh"
WITHHELD="$PLUGIN/skills/fix-issue/withheld.sh"
REVIEWER="agent-delivery:reviewer"
SECURITY="agent-delivery:security"   # the security pass: it reads the work tree, and takes a lock like the reviewer
SEP=$'\x1e'   # separates simple commands in WORDS
TGT=$'\x1f'   # marks a redirection's target in WORDS
DAT=$'\x1c'   # marks a word that holds the text of a quoted here-document, below

fail() { echo "run-guards: $1" >&2; exit 2; }
deny() {
  jq -n --arg r "Run guard: $1" '{hookSpecificOutput: {hookEventName: "PreToolUse", permissionDecision: "deny", permissionDecisionReason: $r}}'
  exit 0
}
is_reader() { case "$(field agent_type)" in "$REVIEWER"|"$SECURITY") return 0 ;; *) return 1 ;; esac; }
safe_name() { [ -n "$1" ] && [[ "$1" != *[!A-Za-z0-9._-]* ]]; }

command -v jq >/dev/null 2>&1 || fail "jq is required by the run guards; install it or stop the run"
input="$(cat)"
jq -e 'type == "object"' >/dev/null 2>&1 <<<"$input" || fail "hook input is not a JSON object"
field() { jq -r --arg k "$1" '.[$k] // empty | if type == "string" then . else tojson end' <<<"$input"; }
session="$(field session_id)"
safe_name "$session" || fail "hook input has no usable session_id: '$session'"

# ---------------------------------------------------------------------------------------------
# Review locks
# ---------------------------------------------------------------------------------------------
agent_lock() { # agent_id -> path, after checking the id
  safe_name "$1" || fail "unexpected agent_id: '$1'"
  printf '%s/agent.%s.%s' "$LOCKS" "$session" "$1"
}
norm() { tr -s '[:space:]' ' ' | sed 's/^ //; s/ $//'; }
started() { # pid -> its start time, empty when no such process
  if command -v ps >/dev/null 2>&1; then ps -o lstart= -p "$1" 2>/dev/null | norm
  elif kill -0 "$1" 2>/dev/null; then echo alive; fi
}

# Sets LIVE to the live locks, one name per line, after removing the ended ones; sets UNDECIDED
# to the reason when a lock cannot be judged.
LIVE=""; UNDECIDED=""
read_locks() {
  [ -d "$LOCKS" ] || return 0
  local f name pid rec cur limit="" lapsed
  for f in "$LOCKS"/* "$LOCKS"/.[!.]*; do
    [ -e "$f" ] || [ -L "$f" ] || continue
    name="${f##*/}"
    case "$name" in
      agent.*)
        if [ -z "$limit" ]; then
          limit="$(jq -er '.run_bounds.minutes_per_codex_review | select(type == "number" and . > 0)' "$BOUNDS" 2>/dev/null)" \
            || { UNDECIDED="cannot read a positive minutes_per_codex_review from $BOUNDS, which bounds a silent review, so whether the review of $name still runs cannot be told"; return; }
        fi
        lapsed="$(find "$f" -maxdepth 0 -type f -mmin "+$limit" 2>/dev/null)"
        if [ -n "$lapsed" ]; then rm -f -- "$f"; else LIVE+="$name"$'\n'; fi ;;
      codex.*)
        pid="${name#codex.}"
        if ! [[ "$pid" =~ ^[0-9]+$ ]] || ! [ -f "$f" ] || [ "$(sed -n 1p "$f")" != "$pid" ]; then
          UNDECIDED="cannot read the review lock $f"; return
        fi
        rec="$(sed -n 2p "$f" | norm)"; cur="$(started "$pid")"
        if [ -z "$cur" ] || { [ "$cur" != alive ] && [ -n "$rec" ] && [ "$cur" != "$rec" ]; }; then
          rm -f -- "$f"
        else
          LIVE+="$name"$'\n'
        fi ;;
      *) UNDECIDED="unexpected file in the review locks: $f"; return ;;
    esac
  done
}

# ---------------------------------------------------------------------------------------------
# Bash commands, read as the shell would split them, as far as a hook can
# ---------------------------------------------------------------------------------------------
# quoted_cat <command> <index>: at <index>, the one substitution read as plain text,
#   $(cat <<'DELIM'      (or <<"DELIM", <<-'DELIM')
#   ...
#   DELIM
#   )
# The delimiter is quoted, so the shell expands nothing in the body: the substitution gives the
# body as it is, trailing newlines removed. Sets QC_TEXT to it and QC_END to the index of the
# closing parenthesis; returns 1 for any other text.
QC_HEAD='^\$\(cat[[:blank:]]+<<(-?)[[:blank:]]*('"'"'([A-Za-z_][A-Za-z0-9_]*)'"'"'|"([A-Za-z_][A-Za-z0-9_]*)")[[:blank:]]*'$'\n'
quoted_cat() {
  local s="$1" i="$2" n=${#1} rest delim strip pos line body="" end
  rest="${s:i}"
  [[ "$rest" =~ $QC_HEAD ]] || return 1
  strip="${BASH_REMATCH[1]}"; delim="${BASH_REMATCH[3]}${BASH_REMATCH[4]}"
  pos=$((i + ${#BASH_REMATCH[0]}))
  while [ "$pos" -lt "$n" ]; do
    rest="${s:pos}"
    [[ "$rest" == *$'\n'* ]] || return 1
    line="${rest%%$'\n'*}"; end=$((pos + ${#line} + 1))
    [ -n "$strip" ] && line="${line#"${line%%[!$'\t']*}"}"
    if [ "$line" = "$delim" ]; then
      while [[ "${s:end:1}" == [\ $'\t'$'\n'] ]]; do end=$((end+1)); done
      [ "${s:end:1}" = ")" ] || return 1
      while [[ "$body" == *$'\n' ]]; do body="${body%$'\n'}"; done
      QC_TEXT="$body"; QC_END=$end
      return 0
    fi
    body+="$line"$'\n'; pos=$end
  done
  return 1
}

# tokenize <command>: WORDS gets the words, with SEP between simple commands, TGT before the
# target of a redirection and DAT before a word that holds a quoted here-document's text
# (quoted_cat); OPAQUE=1 when the command holds text the shell would run that is not split here
# (any other command or process substitution, an unterminated quote); HEREDOCS gets the
# here-documents' text.
tokenize() {
  local s="$1" n=${#1} i=0 c nx w="" inw=0 q="" target=0 data=0 hd_pending="" hd_strip=0 line rest pos body
  WORDS=(); OPAQUE=0; HEREDOCS=""
  flush() {
    if [ "$inw" -eq 1 ]; then
      if [ "$target" -eq 1 ]; then WORDS+=("$TGT$w"); target=0; [ "$data" -eq 1 ] && OPAQUE=1
      elif [ "$data" -eq 1 ]; then WORDS+=("$DAT$w")
      else WORDS+=("$w"); fi
    fi
    w=""; inw=0; data=0
  }
  sep() { flush; [ "${#WORDS[@]}" -gt 0 ] && [ "${WORDS[-1]}" != "$SEP" ] && WORDS+=("$SEP"); return 0; }
  while [ "$i" -lt "$n" ]; do
    c="${s:i:1}"; nx="${s:i+1:1}"
    if [ "$q" = "'" ]; then
      if [ "$c" = "'" ]; then q=""; else w+="$c"; fi
    elif [ "$q" = '"' ]; then
      if [ "$c" = '"' ]; then q=""
      elif [ "$c" = '\' ] && [[ "$nx" == [\"\\\$\`] ]]; then w+="$nx"; i=$((i+1))
      elif [ "$c" = '$' ] && [ "$nx" = "(" ] && quoted_cat "$s" "$i"; then
        w+="$QC_TEXT"; data=1; i=$QC_END
      else
        if [ "$c" = '`' ] || { [ "$c" = '$' ] && [ "$nx" = "(" ]; }; then OPAQUE=1; fi
        w+="$c"
      fi
    else
      case "$c" in
        "'"|'"') q="$c"; inw=1 ;;
        '\') if [ "$nx" = $'\n' ]; then i=$((i+1)); elif [ -n "$nx" ]; then w+="$nx"; inw=1; i=$((i+1)); fi ;;
        ' '|$'\t') flush ;;
        '#') if [ "$inw" -eq 0 ]; then
               rest="${s:i}"; line="${rest%%$'\n'*}"; i=$((i + ${#line} - 1))
             else w+="$c"; fi ;;
        $'\n')
          sep
          if [ -n "$hd_pending" ]; then # the here-document's body, up to its delimiter line
            pos=$((i+1)); i=$n
            while [ "$pos" -lt "$n" ]; do
              rest="${s:pos}"; line="${rest%%$'\n'*}"; body="$line"
              [ "$hd_strip" -eq 1 ] && line="${line#"${line%%[!$'\t']*}"}"
              if [ "$line" = "$hd_pending" ]; then i=$((pos + ${#body} - 1)); break; fi
              HEREDOCS+="$body"$'\n'
              pos=$((pos + ${#body} + 1))
            done
            hd_pending=""; hd_strip=0
          fi ;;
        ';'|'&'|'|'|'('|')') sep ;;
        '<'|'>')
          if [ "$nx" = "(" ]; then OPAQUE=1; flush; w+="$c"; inw=1
          elif [ "$c" = '<' ] && [ "$nx" = '<' ] && [ "${s:i+2:1}" != '<' ]; then
            # here-document: read its delimiter, quotes removed
            flush; i=$((i+2)); hd_strip=0
            [ "${s:i:1}" = "-" ] && { hd_strip=1; i=$((i+1)); }
            while [[ "${s:i:1}" == [\ $'\t'] ]]; do i=$((i+1)); done
            hd_pending=""
            while [ "$i" -lt "$n" ] && [[ "${s:i:1}" != [\ $'\t'$'\n'\;\&\|\<\>] ]]; do
              [[ "${s:i:1}" == [\'\"\\] ]] || hd_pending+="${s:i:1}"
              i=$((i+1))
            done
            [ -n "$hd_pending" ] || OPAQUE=1
            i=$((i-1))
          else
            if [ "$inw" -eq 1 ] && [[ "$w" =~ ^[0-9]+$ ]]; then w=""; inw=0; else flush; fi
            while [[ "${s:i+1:1}" == [\<\>\&\|] ]]; do i=$((i+1)); done
            if [ "${s:i:1}" = "&" ] && [[ "${s:i+1:1}" == [0-9-] ]]; then
              while [[ "${s:i+1:1}" == [0-9-] ]]; do i=$((i+1)); done
            else
              target=1
            fi
          fi ;;
        '`') OPAQUE=1; w+="$c"; inw=1 ;;
        '$') [ "$nx" = "(" ] && OPAQUE=1; w+="$c"; inw=1 ;;
        *) w+="$c"; inw=1 ;;
      esac
    fi
    i=$((i+1))
  done
  [ -n "$q" ] && OPAQUE=1
  [ -n "$hd_pending" ] && OPAQUE=1
  flush
}

# Simple commands, one per element of SEGS, each word followed by 0x1d; seg <k> puts the k-th
# in SEG. A word may hold newlines (a message of several lines): seg splits on 0x1d alone, never
# on a newline, and keeps an empty word. A command holding 0x1c to 0x1f, the bytes these use, is
# refused before it is split.
split_segments() {
  local x cur="" any=0
  NSEG=0; SEGS=()
  for x in "${WORDS[@]}" "$SEP"; do
    if [ "$x" = "$SEP" ]; then
      if [ "$any" -eq 1 ]; then SEGS+=("$cur"); NSEG=$((NSEG+1)); fi
      cur=""; any=0
    else cur+="$x"$'\x1d'; any=1; fi
  done
}
seg() { local x; SEG=(); while IFS= read -r -d $'\x1d' x; do SEG+=("$x"); done <<<"${SEGS[$1]}"; }

# parse_git: in SEG, after leading VAR=value words (ENVS), is the program git? Sets GIT_AT (the
# program's index, -1 if not git), GIT_DIR_OPT (-C directory, joined), GIT_OTHER_REPO=1 for
# --git-dir or --work-tree, GIT_CFG (the -c values), GIT_SUB, GIT_ARGS (words after the
# subcommand, redirection targets left out), GIT_BADOPT (a global option not known here).
parse_git() {
  local k=0 n=${#SEG[@]} a
  PROG=""; ENVS=(); GIT_AT=-1; GIT_DIR_OPT=""; GIT_OTHER_REPO=0; GIT_CFG=(); GIT_SUB=""; GIT_ARGS=(); GIT_BADOPT=""
  while [ "$k" -lt "$n" ] && [[ "${SEG[k]}" =~ ^[A-Za-z_][A-Za-z0-9_]*= ]]; do ENVS+=("${SEG[k]}"); k=$((k+1)); done
  [ "$k" -lt "$n" ] || return 0
  PROG="${SEG[k]##*/}"
  [ "$PROG" = git ] || return 0
  GIT_AT=$k; k=$((k+1))
  while [ "$k" -lt "$n" ]; do
    a="${SEG[k]}"
    case "$a" in
      "$TGT"*) k=$((k+1)) ;;
      -C) GIT_DIR_OPT="${GIT_DIR_OPT:+$GIT_DIR_OPT/}${SEG[k+1]:-}"; k=$((k+2)) ;;
      -c) GIT_CFG+=("${SEG[k+1]:-}"); k=$((k+2)) ;;
      --config-env=*) GIT_CFG+=("${a#--config-env=}"); k=$((k+1)) ;;
      --config-env) GIT_CFG+=("${SEG[k+1]:-}"); k=$((k+2)) ;;
      --git-dir=*|--work-tree=*) GIT_OTHER_REPO=1; k=$((k+1)) ;;
      --git-dir|--work-tree) GIT_OTHER_REPO=1; k=$((k+2)) ;;
      -p|-P|--paginate|--no-pager|--no-replace-objects|--literal-pathspecs|--glob-pathspecs|--noglob-pathspecs|--icase-pathspecs|--no-optional-locks|--no-advice|--bare)
        k=$((k+1)) ;;
      --version|-v|--help|-h) k=$n ;;
      -*) GIT_BADOPT="$a"; k=$((k+1)) ;;
      *) break ;;
    esac
  done
  [ "$k" -lt "$n" ] || return 0
  GIT_SUB="${SEG[k]}"; k=$((k+1))
  while [ "$k" -lt "$n" ]; do
    [[ "${SEG[k]}" == "$TGT"* ]] || GIT_ARGS+=("${SEG[k]}")
    k=$((k+1))
  done
}

# The directory a git command runs in: the hook's cwd, then -C.
git_dir() {
  local base; base="$(field cwd)"; [ -n "$base" ] || base="$ROOT"
  if [ -n "$GIT_DIR_OPT" ]; then
    case "$GIT_DIR_OPT" in /*) base="$GIT_DIR_OPT" ;; *) base="$base/$GIT_DIR_OPT" ;; esac
  fi
  printf '%s' "$base"
}

# message_values: in SEG, the indexes of the words that are a message's text, " i j ", in MSGV:
# the value of -m or --message of git commit, tag, merge or notes, and of --body, -b, --title or
# -t of gh. Such a word is data, never run: the word checks below leave it out, and it is the
# only place a quoted here-document's text is read as plain text. MSG_HINT=1 when there is one.
message_values() {
  local k opts=""
  MSGV=" "
  parse_git
  if [ "$GIT_AT" -ge 0 ]; then
    case "$GIT_SUB" in commit|tag|merge|notes) opts=" -m --message " ;; esac
  elif [ "$PROG" = gh ]; then
    opts=" --body -b --title -t "
  fi
  [ -n "$opts" ] || return 0
  for ((k = 1; k < ${#SEG[@]}; k++)); do
    if [[ "$opts" == *" ${SEG[k-1]} "* ]]; then MSGV+="$k "; MSG_HINT=1; fi
  done
}
MSG_FILE="If that text is a message, write it to a file in the scratch directory and pass the file instead (git commit -F <file>, gh pr create --body-file <file>): a retry, not a stop."

RUNNERS=' bash sh zsh dash ksh fish eval source . xargs env command exec nohup time timeout nice ionice stdbuf sudo doas watch ssh parallel find '
MAY_PUSH='(^|[^[:alnum:]_.-])git[^[:alnum:]_.-](.*[^[:alnum:]_-])?push([^[:alnum:]_-]|$)'

# ---------------------------------------------------------------------------------------------
# Guard: no bypass of Git hooks
# ---------------------------------------------------------------------------------------------
HOOKS_WHY="Git hooks run on every commit and push of a run; they are not bypassed, disabled or replaced"
is_no_verify() { [[ "$1" =~ ^--no-veri(f|fy)?$ ]]; }

check_commit_args() { # GIT_ARGS of git commit: -n alone or in a cluster of short options
  local j=0 n=${#GIT_ARGS[@]} a ch x
  while [ "$j" -lt "$n" ]; do
    a="${GIT_ARGS[j]}"
    case "$a" in
      --) return 0 ;;
      -m|-F|-c|-C|-t|--message|--file|--reuse-message|--reedit-message|--template|--author|--date|--fixup|--squash|--trailer|--cleanup|--pathspec-from-file)
        j=$((j+2)); continue ;;
      --*) ;;
      -?*)
        for ((x = 1; x < ${#a}; x++)); do
          ch="${a:x:1}"
          case "$ch" in
            n) deny "Git hooks. \`git commit -n\` skips the commit hooks. $HOOKS_WHY: commit without -n, and fix what a hook reports." ;;
            m|F|c|C|t) [ "$x" -eq $((${#a} - 1)) ] && j=$((j+1)); break ;;
            S|u) break ;;
          esac
        done ;;
    esac
    j=$((j+1))
  done
}

check_config_args() { # GIT_ARGS of git config that touch hooksPath or an include
  local a pos=() reading=0 touches=0
  for a in "${GIT_ARGS[@]}"; do
    shopt -s nocasematch
    [[ "$a" == *hookspath* || "$a" == include.* || "$a" == includeif.* ]] && touches=1
    shopt -u nocasematch
    case "$a" in
      -e|--edit|edit) deny "Git hooks. \`git config --edit\` can set core.hooksPath unseen. $HOOKS_WHY." ;;
      --get|--get-all|get) reading=1 ;;
      --local|--global|--system|--worktree|--show-origin|--show-scope|--includes|--no-includes|-z|--null|--type=*) ;;
      -*) pos+=("$a") ;;
      *) pos+=("$a") ;;
    esac
  done
  [ "$touches" -eq 1 ] || return 0
  { [ "$reading" -eq 1 ] && [ "${#pos[@]}" -eq 1 ]; } && return 0
  { [ "$reading" -eq 0 ] && [ "${#pos[@]}" -eq 1 ] && [[ "${pos[0]}" != -* ]]; } && return 0
  deny "Git hooks. \`git config ${GIT_ARGS[*]}\` changes core.hooksPath or includes other configuration. $HOOKS_WHY."
}

guard_hooks_bash() {
  local k w x low config_read
  for ((k = 0; k < NSEG; k++)); do
    seg "$k"; parse_git
    config_read=0
    if [ "$GIT_AT" -ge 0 ]; then
      for w in "${GIT_CFG[@]}"; do
        low="${w,,}"
        case "$low" in
          core.hookspath*|include.*|includeif.*) deny "Git hooks. \`-c ${w}\` overrides the hooks or includes other configuration. $HOOKS_WHY." ;;
        esac
      done
      if [ -n "$GIT_SUB" ] && [ -n "$(git -C "$(git_dir)" config --get "alias.$GIT_SUB" 2>/dev/null)" ]; then
        deny "Git hooks and push. \`git $GIT_SUB\` runs a git alias, which this guard cannot read through: run the git command it stands for, without the alias."
      fi
      for w in "${GIT_ARGS[@]}"; do
        [ "$w" = "--" ] && break
        is_no_verify "$w" && deny "Git hooks. \`$w\` skips the hooks of \`git $GIT_SUB\`. $HOOKS_WHY: run it without $w, and fix what a hook reports."
      done
      case "$GIT_SUB" in
        commit) check_commit_args ;;
        config) check_config_args; config_read=1 ;;
      esac
    fi
    message_values
    for ((x = 0; x < ${#SEG[@]}; x++)); do
      [[ "$MSGV" == *" $x "* ]] && continue
      w="${SEG[x]}"; low="${w,,}"
      case "$low" in
        *hookspath*) [ "$config_read" -eq 1 ] || deny "Git hooks. The command names core.hooksPath (\`${w#"$TGT"}\`) outside a read through \`git config\`. $HOOKS_WHY." ;;
      esac
      if [[ "$w" =~ ^${TGT}?GIT_CONFIG[A-Za-z0-9_]*= ]]; then
        deny "Git hooks. \`${w%%=*}\` gives git configuration this guard cannot read, core.hooksPath included. $HOOKS_WHY."
      fi
      if [[ "$w" == *.git/hooks* || "$w" == *.git/config* ]]; then
        if [[ "$w" == "$TGT"* ]] || ! [[ " cat head tail grep ls wc " == *" ${PROG:-} "* ]] || [ "$GIT_AT" -ge 0 ]; then
          deny "Git hooks. The command reaches \`${w#"$TGT"}\`, which holds the hooks or their configuration. $HOOKS_WHY."
        fi
      fi
    done
  done
  # Text that a shell, a wrapper or a substitution runs is not split here: it may not name
  # what a git command would bypass the hooks with.
  if [ "$RUNS_TEXT" -eq 1 ] || [ "$OPAQUE" -eq 1 ]; then
    local text="${CMD,,}"$'\n'"${HEREDOCS,,}"
    [[ "$text" == *--no-veri* || "$text" == *hookspath* ]] \
      && deny "Git hooks. The command runs text this guard cannot read as git commands (a shell, a wrapper or a substitution), and that text names --no-verify or core.hooksPath. $HOOKS_WHY.${MSG_HINT:+ $MSG_FILE}"
  fi
}

# ---------------------------------------------------------------------------------------------
# Guard: no push of a commit that does not contain a freshly fetched origin/main
# ---------------------------------------------------------------------------------------------
PUSH_ALONE="Run the push alone, as one command: \`git push [-u] [--force-with-lease] origin <branch>\`."
push_undecided() { deny "push. $1, so this guard cannot tell what is pushed. $PUSH_ALONE"; }

guard_push() {
  local k found=-1
  for ((k = 0; k < NSEG; k++)); do
    seg "$k"; parse_git
    if [ "$GIT_AT" -ge 0 ] && [ "$GIT_SUB" = push ]; then found=$k; continue; fi
  done
  # A shell, a wrapper or a substitution may run git push from text that is not split here.
  if [ "$RUNS_TEXT" -eq 1 ] || [ "$OPAQUE" -eq 1 ]; then
    local text="$CMD"$'\n'"$HEREDOCS"
    [[ "$text" =~ $MAY_PUSH ]] && deny "push. The command runs text through a shell, a wrapper or a substitution, and that text holds git and push, so this guard cannot tell what is pushed.${MSG_HINT:+ $MSG_FILE} Otherwise: $PUSH_ALONE"
  fi
  [ "$found" -ge 0 ] || return 0
  [ "$NSEG" -eq 1 ] || push_undecided "\`git push\` is chained with other commands"
  [ "$OPAQUE" -eq 0 ] || push_undecided "The command holds a substitution or an unterminated quote"
  seg "$found"; parse_git
  [ "${#ENVS[@]}" -eq 0 ] || push_undecided "\`${ENVS[0]%%=*}\` is set for the push"
  [ -z "$GIT_BADOPT" ] || push_undecided "git's option \`$GIT_BADOPT\` is not one this guard knows"
  [ "$GIT_OTHER_REPO" -eq 0 ] || push_undecided "\`--git-dir\` or \`--work-tree\` names another repository"

  local a j=0 pos=()
  while [ "$j" -lt "${#GIT_ARGS[@]}" ]; do
    a="${GIT_ARGS[j]}"
    case "$a" in
      -u|--set-upstream|-v|--verbose|-q|--quiet|--progress|--no-progress|--porcelain|-f|--force|--force-with-lease|--force-with-lease=*|--no-force-with-lease|--force-if-includes|--no-force-if-includes|--atomic|--no-atomic|--signed|--signed=*|--no-signed|--thin|--no-thin|-4|-6|--ipv4|--ipv6|-n|--dry-run|--verify)
        ;;
      -o|--push-option) j=$((j+1)) ;;
      --push-option=*) ;;
      --all|--branches|--mirror|--tags|--follow-tags|--delete|-d|--prune)
        push_undecided "\`$a\` pushes or deletes several refs" ;;
      --) ;;
      -*) push_undecided "\`$a\` is not an option this guard knows" ;;
      *) pos+=("$a") ;;
    esac
    j=$((j+1))
  done
  [ "${#pos[@]}" -le 2 ] || push_undecided "Several refs are pushed at once"

  local dir src ref commit what out
  dir="$(git_dir)"
  git -C "$dir" rev-parse --git-dir >/dev/null 2>&1 || push_undecided "\`$dir\` is not in a git work tree"
  if [ "${#pos[@]}" -lt 2 ]; then
    [ "$(git -C "$dir" config --get push.default 2>/dev/null)" != matching ] || push_undecided "push.default is \`matching\`"
    [ -z "$(git -C "$dir" config --get-regexp '^remote\..*\.push$' 2>/dev/null)" ] || push_undecided "A remote has configured push refspecs"
    src="$(git -C "$dir" symbolic-ref -q --short HEAD)" || push_undecided "HEAD is detached and no branch is named"
  else
    ref="${pos[1]#+}"
    case "$ref" in :*) push_undecided "\`${pos[1]}\` deletes a ref" ;; esac
    src="${ref%%:*}"
  fi
  commit="$(git -C "$dir" rev-parse -q --verify "$src^{commit}" 2>/dev/null)" || push_undecided "\`$src\` names no commit here"
  what="\`$src\` ($(git -C "$dir" rev-parse --short "$commit"))"

  local fetch=(git -C "$dir" fetch --quiet --no-tags origin "+refs/heads/main:refs/remotes/origin/main")
  command -v timeout >/dev/null 2>&1 && fetch=(timeout 60 "${fetch[@]}")
  out="$("${fetch[@]}" 2>&1)" \
    || deny "push. The guard could not fetch main from origin to check $what against it: $(head -n 1 <<<"$out"). Nothing is pushed while origin/main cannot be read."
  local rc=0; git -C "$dir" merge-base --is-ancestor refs/remotes/origin/main "$commit" 2>/dev/null || rc=$?
  case "$rc" in
    0) guard_withheld_push "$dir" "$commit" "$what"; return 0 ;;
    1) deny "push. $what does not contain origin/main ($(git -C "$dir" rev-parse --short refs/remotes/origin/main), fetched just now). Rebase the branch onto origin/main, run the verification again, then push; on a conflict, abort the rebase and stop for the maintainer (fix-issue step 9)." ;;
    *) push_undecided "\`git merge-base\` could not compare $what with origin/main" ;;
  esac
}

# ---------------------------------------------------------------------------------------------
# Guard: nothing that is withheld is published (issue #13)
# ---------------------------------------------------------------------------------------------
WITHHELD_FILE="Write the text to a file in the scratch directory, then run the command alone with it (gh pr create --body-file <file>, gh api ... -F body=@<file>, git commit -F <file>)."
withheld() { CLAUDE_CODE_SESSION_ID="$session" bash "$WITHHELD" "$@"; }
withheld_verdict() { # <what> <withheld.sh arguments>...: refuses unless the script lets it pass
  local what="$1" out rc=0; shift
  out="$(cd "$ROOT" && withheld "$@" 2>&1)" || rc=$?
  case "$rc" in
    0) return 0 ;;
    15) deny "withheld. $what: ${out#withheld: }" ;;
    *) deny "withheld. $what could not be checked against what is withheld ($out). Nothing is published until it can: say so to the maintainer." ;;
  esac
}
guard_withheld_push() { # <directory> <commit> <what>
  (cd "$ROOT" && withheld any) || return 0
  local out rc=0
  out="$(cd "$1" && withheld commits refs/remotes/origin/main "$2" 2>&1)" || rc=$?
  case "$rc" in
    0) return 0 ;;
    15) deny "withheld. The push of $3: ${out#withheld: } Rewrite the commit without it, then push." ;;
    *) deny "withheld. The push of $3: ${out#withheld: } Nothing is pushed until it is checked: say so to the maintainer." ;;
  esac
}

# Does the text hold a gh command that writes? For text this guard does not split.
GH_WRITES='(^|[^[:alnum:]_.-])gh[[:space:]](.*[[:space:]])?(create|new|edit|comment|review|close|merge|upload|-X|--method|-f|-F|--field|--raw-field|--input)'
FIELD_FILE='^(-F|--field=)?[]A-Za-z0-9_.[-]+=@(.+)$'
gh_writes() { # SEG, a gh command: does it send anything?
  local w
  for w in "${SEG[@]}"; do
    case "$w" in create|new|edit|comment|review|close|reopen|merge|upload|-X*|--method*|-f*|-F*|--field*|--raw-field*|--input*) return 0 ;; esac
  done
  return 1
}
guard_withheld() {
  [[ "$CMD" =~ (^|[^[:alnum:]_-])(gh|git)([^[:alnum:]_-]|$) ]] || return 0
  (cd "$ROOT" && withheld any) || return 0
  local k i w prev file base own args text
  if { [ "$RUNS_TEXT" -eq 1 ] || [ "$OPAQUE" -eq 1 ]; } && [[ "$CMD"$'\n'"$HEREDOCS" =~ $GH_WRITES ]]; then
    deny "withheld. A point is withheld, and this gh command holds a substitution, a shell or a wrapper, so what it publishes cannot be read. $WITHHELD_FILE"
  fi
  own="$(jq -r '.repository // empty' "$BOUNDS" 2>/dev/null)"
  for ((k = 0; k < NSEG; k++)); do
    seg "$k"; parse_git; args=(check)
    if [ "$GIT_AT" -ge 0 ]; then
      case "$GIT_SUB" in commit|tag|merge|notes) SEG=("${GIT_ARGS[@]}") ;; *) continue ;; esac
    elif [ "$PROG" = gh ]; then
      gh_writes || continue
      [[ " ${ENVS[*]}" != *" GH_REPO="* ]] || args=(check --public)
    else continue; fi
    text=""; prev=""
    base="$(git_dir)"
    for ((i = 0; i < ${#SEG[@]}; i++)); do
      w="${SEG[i]}"; file=""
      case "$prev" in
        --body-file|--input|--file|--notes-file) file="$w" ;;
        -F) if [ "$GIT_AT" -ge 0 ] || [[ "$w" != *=* ]]; then file="$w"; fi ;;
      esac
      case "$w" in
        --body-file=*|--input=*|--file=*|--notes-file=*) file="${w#*=}" ;;
        -F?*) if [[ "$w" != *=* ]]; then file="${w#-F}"; fi ;;
        -R*|--repo|--repo=*) [ "$PROG" != gh ] || args=(check --public) ;;
      esac
      [ -n "$file" ] || [[ ! "$w" =~ $FIELD_FILE ]] || file="${BASH_REMATCH[2]}"
      if [ "$PROG" = gh ] && [[ "$w" =~ repos/([^/{]+/[^/]+) ]] && [ "${BASH_REMATCH[1]}" != "$own" ]; then args=(check --public); fi
      if [ -n "$file" ]; then
        [ "$NSEG" -eq 1 ] || deny "withheld. A point is withheld, and \`$file\` may change before this command reads it. Run the command that publishes alone."
        case "$file" in /*) ;; *) file="$base/$file" ;; esac
        if [ "$file" != /dev/null ]; then
          [ -f "$file" ] && [ -r "$file" ] || deny "withheld. A point is withheld, and the text at \`${file##*/}\` cannot be read before it is published. $WITHHELD_FILE"
          text+="$(cat -- "$file")"$'\n'
        fi
      elif [[ "$w" != "$DAT"* ]] && [[ "$prev" != --jq && "$prev" != -q ]] && [[ "$w" =~ \$[A-Za-z_{] ]]; then
        deny "withheld. A point is withheld, and this command publishes a variable, which cannot be read. $WITHHELD_FILE"
      fi
      text+="${w#"$DAT"}"$'\n'; prev="$w"
    done
    PUBLISHED="$(mktemp)" || deny "withheld. No temporary file: the text cannot be checked."
    trap 'rm -f -- "$PUBLISHED"' EXIT
    printf '%s%s\n' "$text" "$HEREDOCS" > "$PUBLISHED"
    withheld_verdict "This text is not published" "${args[@]}" "$PUBLISHED"
    rm -f -- "$PUBLISHED"
  done
}

# ---------------------------------------------------------------------------------------------
# Guard: no edit while a review runs
# ---------------------------------------------------------------------------------------------
in_tree() { # path -> 0 when inside the work tree
  local p="$1" base top
  base="$(field cwd)"; [ -n "$base" ] || base="$ROOT"
  case "$p" in /*) ;; *) p="$base/$p" ;; esac
  p="$(realpath -m -- "$p")"
  top="$(git -C "$ROOT" rev-parse --show-toplevel 2>/dev/null)" || top="$ROOT"
  top="$(realpath -m -- "$top")"
  case "$p/" in "$top"/*) return 0 ;; *) return 1 ;; esac
}

review_reason() {
  local who
  who="$(sed -e 's/^agent\..*/the reviewer subagent/' -e 's/^codex\..*/review.sh codex/' <<<"${LIVE%$'\n'}" | sort -u | paste -sd, - | sed 's/,/, /g')"
  printf 'review in progress (%s). The work tree must not change while a reviewer reads it (fix-issue, Agreement review). Wait for the review to finish; this refusal ends with it, and a review that stopped without a word lapses after minutes_per_codex_review without a sign of life.' "$who"
}

# A Bash command allowed while a review runs: one simple command, no operator, that is the
# declared stop, review.sh, withheld.sh, which writes outside the work tree, or a read-only command.
review_bash_ok() {
  [[ "$CMD" != *[\;\&\|\`\<\>$'\n']* && "$CMD" != *'$('* ]] || return 1
  [ "$OPAQUE" -eq 0 ] && [ "$NSEG" -eq 1 ] || return 1
  seg 0
  local first="${SEG[0]}" w
  if [ "$first" = bash ] && [ "${#SEG[@]}" -gt 1 ]; then first="${SEG[1]}"
    case "$first" in "$STOP_SCRIPT"|"$REVIEW_SCRIPT"|"$WITHHELD") return 0 ;; *) return 1 ;; esac
  fi
  case "$first" in
    "$STOP_SCRIPT"|"$REVIEW_SCRIPT"|"$WITHHELD"|agent-delivery-review|agent-delivery-withheld) return 0 ;;
    cat|head|tail|wc|ls|grep|sleep|pwd|date) return 0 ;;
    git)
      case "${SEG[1]:-}" in
        status|diff|log|show|rev-parse|ls-files)
          for w in "${SEG[@]}"; do [[ "$w" == --output* ]] && return 1; done
          return 0 ;;
      esac ;;
  esac
  return 1
}

# ---------------------------------------------------------------------------------------------
case "${1:-}" in
  session-start)
    if [ "$(field source)" = resume ]; then rm -f -- "$LOCKS/agent.$session."*; fi
    exit 0 ;;
  subagent-start)
    is_reader || exit 0
    lock="$(agent_lock "$(field agent_id)")" || exit 2
    mkdir -p "$LOCKS" || fail "cannot create $LOCKS"
    : > "$lock" || fail "cannot write $lock"
    exit 0 ;;
  subagent-stop)
    is_reader || exit 0
    lock="$(agent_lock "$(field agent_id)")" || exit 2
    rm -f -- "$lock"
    exit 0 ;;
  words)
    CMD="$(jq -r '.tool_input.command // empty' <<<"$input")"
    tokenize "$CMD"; split_segments
    for ((k = 0; k < NSEG; k++)); do
      seg "$k"; out=()
      for w in "${SEG[@]}"; do out+=("${w#["$TGT$DAT"]}"); done
      jq -cn '$ARGS.positional' --args -- "${out[@]}"
    done
    exit 0 ;;
  pre-tool-use) ;;
  *) fail "usage: run-guards.sh session-start|pre-tool-use|subagent-start|subagent-stop|words" ;;
esac

if [ -n "${AGENT_DELIVERY_DISPATCH:-}" ]; then
  mkdir -p "$ROOT/.claude/logs/runs" && field tool_use_id >> "$ROOT/.claude/logs/runs/$session.guards" || fail "cannot note this call in .claude/logs/runs"
fi
tool="$(field tool_name)"
# The reviewer's own tool calls are its sign of life.
if is_reader; then
  lock="$(agent_lock "$(field agent_id)")" || exit 2
  [ -f "$lock" ] && touch -- "$lock"
fi

EDIT_PATH=""; IS_EDIT=0
case "$tool" in
  Edit|Write|MultiEdit|NotebookEdit)
    IS_EDIT=1
    EDIT_PATH="$(jq -r '.tool_input | (.file_path // .notebook_path // .path // empty)' <<<"$input")" ;;
esac

# Git hooks: no edit under a .git directory, whatever runs.
if [ "$IS_EDIT" -eq 1 ] && [[ "/$EDIT_PATH/" == */.git/* ]]; then
  deny "Git hooks. \`$EDIT_PATH\` is under a .git directory, which holds the hooks and their configuration. $HOOKS_WHY."
fi

if [ "$tool" = Bash ]; then
  CMD="$(jq -r '.tool_input.command // empty' <<<"$input")"
  if [[ "$CMD" == *[$'\x1c'$'\x1d'$'\x1e'$'\x1f']* ]]; then
    deny "unreadable command. It holds a control byte from 0x1c to 0x1f, which the guards use to split a command, so they cannot read it: write the command without that byte."
  fi
  tokenize "$CMD"; split_segments
  RUNS_TEXT=0; MSG_HINT=""
  for ((k = 0; k < NSEG; k++)); do
    seg "$k"; message_values
    [ -n "$PROG" ] && [[ "$RUNNERS" == *" $PROG "* ]] && RUNS_TEXT=1
    # A quoted here-document's text is plain text only as a message's value; anywhere else it
    # may be run, as any other substitution.
    for ((x = 0; x < ${#SEG[@]}; x++)); do
      [[ "${SEG[x]}" == "$DAT"* ]] && ! [[ "$MSGV" == *" $x "* ]] && OPAQUE=1
    done
  done
  guard_hooks_bash
fi

if [ "$IS_EDIT" -eq 1 ] || [ "$tool" = Bash ]; then
  read_locks
  if [ -n "$UNDECIDED" ]; then
    if { [ "$IS_EDIT" -eq 1 ] && { [ -z "$EDIT_PATH" ] || in_tree "$EDIT_PATH"; }; } || { [ "$tool" = Bash ] && ! review_bash_ok; }; then
      deny "review in progress, perhaps: $UNDECIDED. Edits in the work tree are refused until it can be told; say so to the maintainer."
    fi
  elif [ -n "$LIVE" ]; then
    if [ "$IS_EDIT" -eq 1 ] && { [ -z "$EDIT_PATH" ] || in_tree "$EDIT_PATH"; }; then deny "$(review_reason)"; fi
    if [ "$tool" = Bash ] && ! review_bash_ok; then
      deny "$(review_reason) Meanwhile only the declared stop, review.sh, withheld.sh and read-only commands run (git status, diff, log, show; cat, head, tail, grep, ls, wc, sleep), alone, with no shell operator."
    fi
  fi
fi

[ "$tool" = Bash ] && guard_push && guard_withheld
exit 0
