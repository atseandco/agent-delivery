#!/usr/bin/env bash
# The mechanical part of the design-bp skill (issue #12): where a Business Process's design stands,
# what the two explorers are given and may answer, the questions and their answers, what is posted,
# what the reviewers are given and what may be pushed. SKILL.md says when each command runs. No
# model takes part in any of it. check.sh checks the documents.
#
#   bp.sh mode      <issue> <dir>              prints the mode, first line "mode: <mode>", then what
#                                              it rests on, read from GitHub and origin/main; writes
#                                              <dir>/view.json, and <dir>/decisions.md, what was
#                                              posted and answered
#   bp.sh numbers                              the BP numbers held, held once, cited, and the next free
#   bp.sh brief     <issue> <dir> <brief.md>   starts the explorations; the brief holds exactly the
#                                              sections "## Triage", "## Touched", "## Drafts and
#                                              superseded" and "## Commit" (the full SHA of HEAD)
#   bp.sh prepare   <dir>                      the Claude explorer's input: "input:" and "output:"
#   bp.sh accept    <dir> [--model <id>] [--tokens <n>] [--seconds <n>]   checks its output, keeps it
#   bp.sh codex     <dir>                      the Codex explorer, through fix-issue's review.sh ask
#   bp.sh split     <issue> <dir> <split.json> renders the question of a split, Q0
#   bp.sh decisions <issue> <dir> <file.json>  checks and renders a decision file
#   bp.sh open      <issue> <dir> <question.md>   once both series are used: renders the question that
#                                              is still open, for the maintainer's own words
#   bp.sh post      <issue> <dir> <split|decisions|open|trace>   scans and posts what was rendered
#   bp.sh review    <issue> <dir> 1            writes both reviewers' inputs for a cycle
#   bp.sh review    <issue> <dir> 2 <claude.json|invalid> <codex.json|invalid> <changes.md>
#   bp.sh ran       <dir> <cycle> [--model <id>] [--tokens <n>] [--seconds <n>]   the reviewer
#                                              subagent's cost, as Claude Code reported it
#   bp.sh push      <issue> <dir> [--unfinished]   pushes the branch, and prints the first line of
#                                              the pull request's body
#   bp.sh revised   <issue> <dir> <reply.md>   answers on the pull request, and marks as taken the
#                                              requests that `mode` last listed in <dir>
#   bp.sh calls     <dir>                      every call with its model, effort, tokens, seconds
#
# The modes: explore, no decision file is posted, or a split was just answered; waiting, a question
# has no answer, or the pull request is open and nothing was asked; write, every question is
# answered and no pull request is open (a line "open:" then names a question left once both series
# were used, which no comment settles yet: nothing is reviewed before one does); revise, the maintainer asked for something on the pull
# request that no "BP revision" comment took; done, both documents are validated on origin/main.
#
# Bounds: explore, two calls, plus one repeat of a refused output for each; write, two review cycles;
# revise, one. Two series of at most eight questions each.
#
# <dir> is outside the repository and belongs to one run: nothing in it is a state that the next run
# needs. split.json: {processes: [{title, actor, trigger, outcome}], first: <n>, reason}. A decision
# file, first series:
#   { kind: "new"|"change", bp: "BP-nnn", branch, summary, paths: [...],
#     impact: [{path, what}], drafts: [{path, what}],
#     situations: [{title, must: [], must_never: [], from: [id]}], rules: [{rule, source}],
#     questions: [{title, situation, question, options: [{option, consequence}], recommended: "a",
#                  reason, no_source, difference, choice: "business"|"product", cost: null|text, from: [id]}],
#     technical: [text], set_aside: [{id, why}] }
# where an id is one that the kept explorations carry (A-S1, B-Q2). A second series holds questions,
# each with opened_by ("Q<n>", or "review"), and, if any, situations, paths and technical to add.
#
# Exit: 0 done; 2 usage, or GitHub or git failed; 3 the profile lacks something, or a secret-shaped
# value; 4 the work tree changed; 5 refused, with the reason; 6 Codex unavailable; 7 the validator
# failed; 8 the call exceeded its bound; 9 a path of this machine in a text; 10 the brief lacks
# something; 12 not allowed now, with the reason; 13 a text is too long for a comment.

set -euo pipefail

HERE="$(cd "$(dirname "$(realpath "$0")")" && pwd)"
FIX="$HERE/../fix-issue"
REVIEW="$FIX/review.sh"
GUARDS="$HERE/../../hooks/run-guards.sh"
EFFORT=high
COMMENT_MAX=65536 # characters GitHub accepts in one comment
SERIES_MAX=2; QUESTIONS_MAX=8
MISUSE=("someone without the right" "someone from another company" "a repeated action")

die() { echo "bp: $2" >&2; exit "$1"; }
command -v jq > /dev/null 2>&1 || die 2 "jq is required"
REPO="${CLAUDE_PROJECT_DIR:-$(git rev-parse --show-toplevel 2> /dev/null || true)}"
[ -n "$REPO" ] || die 2 "not inside a git work tree"
REPO="$(realpath "$REPO")"; cd "$REPO"
CALL_PREFIX=bp
. "$HERE/../design/calls.sh"

get() { "$FIX/profile.sh" get "$1"; }
setup() { # the profile's values
  "$FIX/profile.sh" check > /dev/null || exit 3
  CONF="$(get business_process 2> /dev/null)" || die 3 "the profile has no business_process key, which design-bp needs: directory, domain, situations, forbidden_terms (the plugin's README gives an example)"
  REPOSITORY="$(get repository)"; AGENT="$(get logins.agent)"; MAINT="$(get logins.maintainer)"
  DIR="$(jq -r '.directory | rtrimstr("/")' <<< "$CONF")"; DOMAIN="$(jq -r '.domain | rtrimstr("/")' <<< "$CONF")"
}
outside() { # <dir> -> D
  D="$(realpath -m -- "$1")"
  case "$D/" in "$REPO"/*) die 2 "refused, inside the repository: $D" ;; esac
}
number() { case "$1" in ''|*[!0-9]*) die 2 "issue must be a number: $1" ;; esac; }
BASE=refs/remotes/origin/main
fetch() { git fetch --quiet --no-tags origin "+refs/heads/main:$BASE" || die 2 "cannot fetch main from origin"; }
list() { # <API path>: every page of a list, as one
  local all; all="$(gh api --paginate "$1")" || die 2 "cannot read $1"
  jq -s 'add // []' <<< "$all"
}
protected() { "$FIX/protected-paths.sh" -; }     # those of stdin that the profile protects

# ---- where the design stands ---------------------------------------------------------------------
status_at_base() { git show "$BASE:$1" 2> /dev/null | awk 'NR == 1 && $0 != "---" { exit } NR > 1 && $0 == "---" { exit } sub(/^status:[ \t]*/, "") { sub(/[ \t\r]+$/, ""); print; exit }'; }

# view <issue>: reads GitHub and origin/main, and prints the view as JSON
view() {
  local n="$1" issue comments v branch="" f prot pull=null requests='[]' kept k on_origin=false valid=true held trace=null
  fetch
  issue="$(gh api "repos/$REPOSITORY/issues/$n")" || die 2 "cannot read issue #$n"
  comments="$(list "repos/$REPOSITORY/issues/$n/comments?per_page=100")" || exit $?
  v="$(jq --arg agent "$AGENT" --arg maintainer "$MAINT" -f "$HERE/view.jq" <<< "$comments")" \
    || die 2 "the comments of #$n cannot be read: a decision file, a split or a trace was edited"
  if jq -e '.bp' <<< "$v" > /dev/null; then
    branch="$(jq -r .bp.branch <<< "$v")"
    while IFS= read -r f; do case "$f" in */process.md|*/acceptance.md) [ "$(status_at_base "$f")" = validated ] || valid=false ;; esac; done < <(jq -r '.bp.paths[]' <<< "$v")
    prot="$(jq -r '.bp.paths[]' <<< "$v" | protected | jq -Rn '[inputs]')" || die 2 "cannot tell the protected paths"
    if git fetch --quiet --no-tags origin "+refs/heads/$branch:refs/remotes/origin/$branch" 2> /dev/null; then on_origin=true; fi
    # Only a branch of the repository itself: a fork's branch may bear the same name.
    pull="$(list "repos/$REPOSITORY/pulls?state=all&head=${REPOSITORY%%/*}:$branch&per_page=100")" || exit $?
    pull="$(jq --arg r "$REPOSITORY" --arg b "$branch" '[.[] | select(.head.ref == $b and .head.repo.full_name == $r)]
      | (map(select(.state == "open")) | first) // (sort_by(.number) | last) // null
      | if . == null then null else {number, url: .html_url, state, merged: (.merged_at != null)} end' <<< "$pull")"
    if jq -e '.state? == "open"' <<< "$pull" > /dev/null; then
      k="$(jq -r .number <<< "$pull")"
      requests="$( { list "repos/$REPOSITORY/issues/$k/comments?per_page=100" | jq '{comments: .}'
                     list "repos/$REPOSITORY/pulls/$k/reviews?per_page=100" | jq '{reviews: .}'
                     list "repos/$REPOSITORY/pulls/$k/comments?per_page=100" | jq '{lines: .}'; } \
        | jq -s --arg agent "$AGENT" --arg m "$MAINT" 'add
          | ([.comments[] | select((.user.login == $agent or .user.login == $m) and (.body | startswith("BP revision: ")))
              | .body | gsub("\r"; "") | split("\n") | last(.[] | select(startswith("<!-- design-bp: "))) | capture("^<!-- design-bp: (?<j>.*) -->$").j | fromjson | .taken[]]) as $taken
          | [ (.comments[] | select(.body | test("^BP [a-z]+: ") | not) | {key: "c\(.id)", login: .user.login, url: .html_url, body}),
              (.reviews[] | select((.body // "") != "") | {key: "r\(.id)", login: .user.login, url: .html_url, body}),
              (.lines[] | {key: "l\(.id)", login: .user.login, url: .html_url, body: "\(.path):\(.line // .original_line // "?"): \(.body)"}) ]
          | map(select(.login == $m and (.key | IN($taken[]) | not)))')" || die 2 "cannot read what was said on pull request #$k"
    fi
    # Does the posted trace belong to the documents the branch holds on origin?
    if [ "$on_origin" = true ] && jq -e .trace <<< "$v" > /dev/null; then
      trace=true
      while IFS=$'\t' read -r f kept; do
        held="$(git show "refs/remotes/origin/$branch:$f" 2> /dev/null | sha256sum | cut -d' ' -f1)"
        [ "$held" = "$kept" ] || trace=false
      done < <(jq -r '.trace.files | to_entries[] | "\(.key)\t\(.value)"' <<< "$v")
    fi
  fi
  jq --argjson issue "$issue" --arg m "$MAINT" --argjson pull "$pull" --argjson requests "$requests" \
     --argjson prot "${prot:-[]}" --argjson on "$on_origin" --argjson valid "$valid" --argjson current "$trace" '
    def open_: select(.answer? == null or (.answer | has("reason")));
    . + {issue: ($issue | {number, title, body: ((.body // "") | gsub("\r"; "")), url: .html_url, trusted: (.user.login == $m)}),
         pull: $pull, requests: $requests, protected: $prot, on_origin: $on, trace_current: $current}
    | .answers as $a
    | .unanswered = (if .bp then [.questions[] | {id, title, url, answer: $a[.id]} | open_]
                     elif .split then [.split | {id: "Q0", title, url, answer} | open_] else [] end
                     | map({id, title, url, why: (.answer.reason // null)}))
    | .approved = (.approval as $ap | (.protected | length) == 0 or ($ap != null and $ap.yes and ((.protected - $ap.paths) | length) == 0))
    | .mode = (if .bp == null then (if (.unanswered | length) > 0 then "waiting" else "explore" end)
        elif $valid and (.bp.kind == "new" or (.pull.merged? // false)) then "done"
        elif (.unanswered | length) > 0 then "waiting"
        elif .pull.state? == "open" then (if (.requests | length) > 0 then "revise" else "waiting" end)
        else "write" end)' <<< "$v"
}
look() { view "$1" > "$D/view.tmp" || exit $?; mv "$D/view.tmp" "$D/view.json"; }  # <issue>
v() { jq -r "$@" "$D/view.json"; }

cmd_mode() { # <issue> <dir>
  number "$1"; setup; outside "$2"; mkdir -p "$D"; look "$1"
  jq -r 'def one: gsub("[[:space:]]+"; " ");
    "# What was posted on #\(.issue.number), and what the maintainer answered", "",
    (if .bp then empty else (.split // empty | .body) end), (.series[], .opens[] | .body, ""),
    "## Answers read by the script", "",
    (if .split.answer? then "- Q0: \([.split.answer.option, .split.answer.text] | map(select(. != null)) | join(": "))" else empty end),
    (.answers | to_entries[] | select(.value | has("reason") | not) | "- \(.key): \([.value.option, .value.text] | map(select(. != null) | one) | join(": ")) (\(.value.url))"),
    "", "## The maintainer'"'"'s comments, as written", "", (.said[] | "\(.url)", "", .body, "")' "$D/view.json" \
    | grep -vE '^<!-- design-bp: ' > "$D/decisions.md"
  v 'def one: gsub("[[:space:]]+"; " ");
    "mode: \(.mode)",
    (if .bp then "process: \(.bp.id), \(.bp.kind), \(.series | length) series of questions" else empty end),
    (if .split and (.split.answer | . != null and (has("reason") | not)) then "split: \([.split.answer.option, .split.answer.text] | map(select(. != null)) | join(": "))" else empty end),
    (.unanswered[] | "unanswered: \(.id), \(.title | one)\(if .why then ": \(.why)" else "" end) (\(.url))"),
    (if .open and .mode != "done" then
       (if .open.settled then "settled: \(.open.question | one): \(.open.settled)"
        else "open: \(.open.question | one) (\(.open.url)): no comment of the maintainer settles it, and nothing is reviewed before one does" end) else empty end),
    (if .bp and .mode != "done" then
       (if (.protected | length) == 0 then "approval: none needed" elif .approved then "approval: \(.approval.url)" else "approval: missing, for \(.protected | join(", "))" end),
       "branch: \(.bp.branch), \(if .on_origin then "on origin" else "not on origin" end)",
       (if .trace then "trace: \(.trace.url), \(if .trace_current then "of the branch'"'"'s documents" else "of other documents than the branch'"'"'s" end)" else empty end)
     else empty end),
    (if .pull == null or .mode == "done" then empty
     elif .pull.state == "open" then "pull request: \(.pull.url), open\(if .mode == "waiting" and (.unanswered | length) == 0 then ", and nothing is asked on it: it waits for the maintainer to read and merge it" else "" end)"
     elif .pull.merged then "pull request: \(.pull.url), merged, and a document is not validated on main"
     else "pull request: \(.pull.url), closed without merge: read why before writing again" end),
    (.requests[] | "request: \(.url): \(.body | one)"),
    (if .mode == "done" then "next: the software contract of \(.bp.id) (contract.md), then its breakdown into issues" else empty end)'
}
in_mode() { # <mode>...: the mode the last look gave
  local m; m="$(v .mode)"
  case " $* " in *" $m "*) ;; *) die 12 "the mode is $m, and this runs in: $*" ;; esac
}

# The numbers, from origin/main: a number held once is never used again, one that a document cites is
# promised to a process.
numbers() { # -> HELD, ONCE, CITED, one per line
  HELD="$(git ls-tree --name-only "$BASE" -- "$DIR/" | sed -nE 's#.*/(BP-[0-9]{3})-[^/]*$#\1#p' | sort -u)"
  ONCE="$(git log --format= --name-only "$BASE" -- "$DIR" | sed -nE "s#^$DIR/(BP-[0-9]{3})-[^/]*/.*#\1#p" | sort -u | grep -vxF -- "${HELD:-none}" || true)"
  CITED="$(git grep -hoE 'BP-[0-9]{3}' "$BASE" -- '*.md' | sort -u | grep -vxF -- "$(printf '%s\n%s' "${HELD:-none}" "${ONCE:-none}")" || true)"
}
cmd_numbers() {
  local i n
  setup; fetch; numbers
  echo "held: $(paste -sd, - <<< "$HELD" | sed 's/,/, /g')"
  echo "held once: $(paste -sd, - <<< "$ONCE" | sed 's/,/, /g')"
  echo "cited: $(paste -sd, - <<< "$CITED" | sed 's/,/, /g')"
  for ((i = 1; i < 1000; i++)); do n="$(printf 'BP-%03d' "$i")"; grep -qxF -- "$n" <<< "$HELD"$'\n'"$ONCE"$'\n'"$CITED" || break; done
  echo "next free: $n"
}

# ---- the two explorations --------------------------------------------------------------------------
open_state() { outside "$1"; [ -f "$D/state.json" ] || die 12 "no brief is accepted in $D: bp.sh brief comes first"; }
section() { awk -v h="## $2" '$0 == h { on = 1; next } /^## / { on = 0 } on' "$1"; }
examined() { jq -r '.situations[]' <<< "$CONF"; printf '%s\n' "${MISUSE[@]}"; }

cmd_brief() { # <issue> <dir> <brief.md>
  local brief="$3" s text missing="" extra head
  number "$1"; setup; outside "$2"; mkdir -p "$D"; look "$1"; in_mode explore
  [ -f "$brief" ] || die 2 "no such brief: $brief"
  [ ! -e "$D/state.json" ] || die 2 "$D already holds explorations: use another directory"
  for s in Triage Touched "Drafts and superseded" Commit; do
    text="$(section "$brief" "$s" | tr -s '[:space:]' ' ' | sed 's/^[ *-]*//; s/[ .]*$//')"
    if [ -z "$text" ] || grep -qixE '\?+|tbd|todo|unknown|n/a|\.+' <<< "$text" || { [ "$s" = Triage ] && grep -qixE 'none( found)?' <<< "$text"; }; then
      missing="$missing${missing:+, }\"## $s\""
    fi
  done
  [ -z "$missing" ] || die 10 "the brief does not give $missing"
  extra="$(grep -E '^## ' "$brief" | grep -vxE '## (Triage|Touched|Drafts and superseded|Commit)' | paste -sd, - || true)"
  [ -z "$extra" ] || die 10 "the brief holds other sections: $extra"
  head="$(git rev-parse HEAD)"
  section "$brief" Commit | grep -qwF -- "$head" || die 10 "\"## Commit\" does not give the full SHA of HEAD, $head"
  bash "$REVIEW" scan "$brief" || exit $?
  bash "$REVIEW" guard "$D/guard.start" || exit $?
  cp -- "$brief" "$D/brief.md"
  jq -n --arg c "$head" --argjson n "$1" '{issue: $n, commit: $c, calls: []}' > "$D/state.json"
  echo "bp: brief accepted, in $D"
}

exploration_input() { # <name> <claude|codex>
  cat <<'TXT'
You explore one feature of the product whose repository is your working directory, for the person who
will write its Business Process. You are read-only and change nothing. You design no solution.

You are not a reviewer. AGENTS.md, at the repository root, is written for reviewers. Its rules on never
writing and never reading secrets apply to you. Its rules about reviewing do not: findings and their
priorities, what blocks, approve or block, and the output format it names.

- Work from this input and from the files in your working directory. Open no other directory, no web
  page, no issue and no pull request.
- Cite files by their path relative to the repository root, with the section or the identifier.
- A behaviour found in the code is a fact, never an approved business rule. A draft or a superseded
  document is not a source.
- This input holds read markers, lines of their own of the form read-marker- and ten digits: copy
  every one into read_markers, in order, and no other.
- Answer with one JSON document that follows the output schema, with no code fence and no text around it.

TASK. Say what this feature will make people live. Return:
- situations: the ordinary ones, the refusals and the misuses, each with who lives it, what must happen
  and what must never happen, in words that somebody could observe. No technology, no mechanism.
- examined: one entry for each line of SITUATIONS below, its text copied, no other. Say where your
  situations treat it, or why it does not apply.
- rules: the business rules that an active source already gives, each with its source.
- questions: what no active source answers, when the answers lead to different behaviour that a person
  would notice, and the choice is one of business or product. Give the situation in which it arises,
  two to four options with the consequence of each, and the one you recommend, with your reason. When a
  requested result makes the solution much more costly, say so and give the cheaper result as an option.
- technical: the questions of technique, which are never asked here.
Never guess a rule: what no source gives is a question.

TXT
  cat "$HERE/derivation-rules.md"
  { v '.issue | "\(.title)", "", .body'
    v 'if .split.answer? then "", "The maintainer split it. The proposed split, then the answer:", "", (.split.body | split("\n") | map(select(startswith("<!-- ") | not)) | join("\n")), "", "Answer: \([.split.answer.option, .split.answer.text] | map(select(. != null)) | join(": "))" else empty end'
  } > "$D/feature.md"
  part FEATURE "$D/feature.md"; part BRIEF "$D/brief.md"
  examined | sed 's/^/- /' > "$D/situations.md"; part SITUATIONS "$D/situations.md"
  [ "$2" = codex ] || part "OUTPUT SCHEMA" "$HERE/exploration.schema.json"
  refusal "$1"
}

keep() { # <name> <output>; 0 kept, 5 refused
  local name="$1" out="$2" problems letter
  validated "$name" "$out" "$HERE/exploration.schema.json" || return $?
  out="$D/$CALL.kept.json"
  problems="$(jq -r --argjson want "$(examined | jq -Rn '[inputs] | unique')" '
    def blank: test("[^[:space:]]") | not;
    ([.situations[].title]) as $titles | ([.examined[].situation]) as $got
    | (if ($titles | length) == 0 then "no situation" else empty end),
      ($titles | group_by(.)[] | select(length > 1) | "two situations are titled \"\(.[0])\""),
      (.situations[] | select((.title | blank) or (.must | length) == 0 or (.must_never | length) == 0) | "situation \"\(.title)\": a title, what must happen and what must never happen are all needed"),
      (($want - $got)[] | "not examined: \(.)"), (($got - $want)[] | "examined, and not asked: \(.)"),
      ($got | group_by(.)[] | select(length > 1) | "examined twice: \(.[0])"),
      (.examined[] | select(.applies and (.where | length) == 0) | "\(.situation): it applies, and no situation treats it"),
      (.examined[] | .situation as $s | .where[] | select(IN($titles[]) | not) | "\($s): no situation is titled \"\(.)\""),
      (.examined[] | select((.applies | not) and (.why | blank)) | "\(.situation): does not apply, without why"),
      (.rules[] | select(.source | blank) | "a rule without its source: \(.rule)"),
      (.questions[] | select((.options | length) < 2 or (.options | length) > 4) | "question \"\(.question)\": \(.options | length) option(s), two to four are needed"),
      (.questions[] | select(any(.options[]; (.option | blank) or (.consequence | blank))) | "question \"\(.question)\": an option without its consequence"),
      (.questions[] | select(.recommended < 1 or .recommended > (.options | length) or (.reason | blank)) | "question \"\(.question)\": no recommendation among its options, with its reason"),
      (.questions[] | select((.question | blank) or (.situation | blank) or (.no_source | blank)) | "question \"\(.question)\": the situation, the question and where the answer was looked for are all needed")' "$out")"
  sendable "$name" "$out" "$problems" || return $?
  letter=A; [ "$name" = explore-claude ] || letter=B
  FILE="$name.json"
  jq --arg l "$letter" '.situations |= (to_entries | map({id: "\($l)-S\(.key + 1)"} + .value)) | .questions |= (to_entries | map({id: "\($l)-Q\(.key + 1)"} + .value))' "$out" > "$D/$FILE"
  echo "bp: $name accepted, $FILE: $(jq '.situations | length' "$D/$FILE") situation(s), $(jq '.questions | length' "$D/$FILE") question(s)"
}
allow() { # <name>
  case "$(last "$1" status)" in accepted) die 12 "$1 is already accepted: a call is made once" ;; failed) die 12 "$1 failed, and is not made again" ;; esac
  ! ended "$1" || die 12 "$1 was refused twice: it is not asked again"
}
announce() { echo "bp: call $(count) of at most 2$([ "$(refusals "$1")" -eq 0 ] || echo ", $1 asked once more after a refusal")"; }

cmd_prepare() { # <dir>
  local box rc=0
  open_state "$1"; setup; unchanged; allow explore-claude; begin explore-claude claude
  # Outside <dir>, whose other files the explorer is not to find.
  box="$(mktemp -d "$(dirname "$D")/bp-input.XXXXXXXX")"
  exploration_input explore-claude claude > "$box/input.md"; mark_input "$box/input.md"
  bash "$REVIEW" scan "$box/input.md" || { rc=$?; unsent explore-claude; exit "$rc"; }
  echo "input: $box/input.md"; echo "output: $D/$CALL.json"; announce explore-claude
}
cmd_accept() { # <dir> [options]
  open_state "$1"; shift; setup; reported "$@"
  [ "$(last explore-claude status)" = started ] || die 12 "no exploration is waiting for its output"
  unchanged; CALL="bp-explore-c$(last explore-claude attempt)-claude"
  settle explore-claude "$D/$CALL.json" "$(measured explore-claude "$D/$CALL.json")" waits
}
cmd_codex() { # <dir>
  open_state "$1"; setup; unchanged; allow explore-codex; begin explore-codex codex
  exploration_input explore-codex codex > "$D/$CALL.in"; mark_input "$D/$CALL.in"; announce explore-codex
  ask_codex explore-codex "$HERE/exploration.schema.json"
}

# ---- the split and the decision file -----------------------------------------------------------------
refuse() { # <problems>
  [ -z "$1" ] || { printf '%s\n' "$1" | sed 's/^/bp: refused, /' >&2; exit 5; }
}
rendered() { sha "$1" > "$1.sha256"; echo "bp: $2, in $1, $(jq -Rs length "$1") characters; read it, then post it"; } # <file> <what>
ONE='def one: tostring | gsub("[[:space:]]+"; " ") | sub("^ "; "") | sub(" $"; ""); def blank: (. // "" | tostring | test("[^[:space:]]")) | not;
  def hidden: "<!-- design-bp: \(tojson | gsub(">"; "\\u003e") | gsub("<"; "\\u003c")) -->";'

cmd_split() { # <issue> <dir> <split.json>
  number "$1"; setup; outside "$2"; mkdir -p "$D"; look "$1"; in_mode explore
  [ "$(v .split)" = null ] || die 12 "a split is already posted and answered: $(v .split.url)"
  jq -e . "$3" > /dev/null 2>&1 || die 2 "not a JSON document: $3"
  refuse "$(jq -r "$ONE"'(if (.processes | type) != "array" or (.processes | length) < 2 then "a split has two processes or more"
      else (.processes | to_entries[] | select(any(.value | .title, .actor, .trigger, .outcome; blank)) | "process \(.key + 1): its title, actor, trigger and outcome are all needed") end),
    (if (.first | type) != "number" or .first < 1 or .first > (.processes // [] | length) then "first is the number of a process of the list" else empty end),
    (if .reason | blank then "no reason for the one to do first" else empty end)' "$3")"
  jq -r "$ONE"'"BP split: \(.processes | length) processes", "",
    "This feature holds several Business Processes. Nothing else is explored before you answer.", "",
    "| | Process | Actor | Trigger | Outcome |", "| --- | --- | --- | --- | --- |",
    (.processes | to_entries[] | "| \(.key + 1) | \(.value.title | one) | \(.value.actor | one) | \(.value.trigger | one) | \(.value.outcome | one) |"),
    "", "**Q0** Do we split it this way, and begin with \(.first), \(.processes[.first - 1].title | one)?", "",
    "- a. Yes: this issue goes on with \(.processes[.first - 1].title | one) alone, and each other process gets an issue of its own.",
    "- b. No: one process for the whole feature. Its documents are longer, and it is validated in one piece.",
    "", "Recommended: a. \(.reason | one)", "",
    "Answer in a comment: `Q0 a`, or `Q0: ` and your own words, for example to begin with another one.", "",
    ({first} | hidden)' "$3" > "$D/split.md"
  rendered "$D/split.md" "the split"
}

cmd_decisions() { # <issue> <dir> <file.json>
  local n offset sit kind bp problems exist folder f extra prot
  number "$1"; setup; outside "$2"; mkdir -p "$D"; look "$1"
  n="$(v '.series | length')"; offset="$(v '.questions | length')"; sit="$(v '.situations | length')"
  jq -e 'type == "object"' "$3" > /dev/null 2>&1 || die 2 "not a JSON object: $3"
  if [ "$n" -ge "$SERIES_MAX" ]; then die 12 "$SERIES_MAX series of questions are posted, and there is no third: leave the question still open with bp.sh open, for the maintainer to settle or to cut the scope"
  elif [ "$n" -eq 0 ]; then
    in_mode explore
    [ -f "$D/state.json" ] && accepted explore-claude && accepted explore-codex || die 12 "the decision file comes after both explorations"
  else
    [ "$(v '.unanswered | length')" -eq 0 ] || die 12 "the first series waits for its answers: $(v '[.unanswered[].id] | join(", ")')"
    in_mode write revise waiting
  fi

  problems="$(jq -r --argjson max "$QUESTIONS_MAX" --argjson offset "$offset" --argjson n "$n" --slurpfile w "$D/view.json" "$ONE"'
    def texts: type == "array" and length > 0 and all(.[]; blank | not);
    (if (.questions | type) != "array" then "questions is not a list"
     elif (.questions | length) > $max then "\(.questions | length) questions: a series holds at most \($max). Keep those that change most what people live, or propose a smaller scope"
     else .questions | to_entries[] | "Q\($offset + .key + 1)" as $q | .value
       | (if any(.title, .situation, .question; blank) then "\($q): its title, its situation and the question are all needed" else empty end),
         (if (.options | type) != "array" or (.options | length) < 2 or (.options | length) > 4 then "\($q): \(.options // [] | length) option(s), two to four are needed"
          else (if any(.options[]; .option | blank) then "\($q): an empty option" else empty end),
               (if any(.options[]; .consequence | blank) then "\($q): an option without its consequence" else empty end),
               (if (.recommended | type) != "string" or ((.recommended | explode | .[0] // 0) - 97 | . < 0) or (.recommended | length) != 1 or ((.recommended | explode | .[0]) - 97) >= (.options | length)
                then "\($q): no recommendation among its options" else empty end) end),
         (if .reason | blank then "\($q): the recommendation has no reason" else empty end),
         (if .no_source | blank then "\($q): it does not say where the answer was looked for: what an active source answers is not asked" else empty end),
         (if .difference | blank then "\($q): it does not say what a person would notice: if nothing, it is not asked" else empty end),
         (if .choice | IN("business", "product") | not then "\($q): not a business or a product choice: a technical question goes to technical, for the contract" else empty end),
         (if $n > 0 and ((.opened_by // "") as $o | $o != "review" and ($w[0].answers | has($o) | not)) then "\($q): a second series holds only what an answer or a review opened: opened_by is Q<n> or \"review\"" else empty end) end),
    (if $n > 0 then (if (.questions | length) == 0 then "a second series without a question" else empty end) else
      (if .kind | IN("new", "change") | not then "kind is \"new\" or \"change\"" else empty end),
      (if .bp // "" | test("^BP-[0-9]{3}$") | not then "bp is not BP-nnn: \(.bp)" else empty end),
      (if .summary | blank then "no summary" else empty end),
      (if .situations | type != "array" or length == 0 then "no situation" else empty end) end),
    (.situations // [] | to_entries[] | select((.value.title | blank) or (.value.must | texts | not) or (.value.must_never | texts | not)) | "situation \(.key + 1): its title, what must happen and what must never happen are all needed")' "$3")" || die 5 "the file does not have the form that the header of bp.sh gives"
  refuse "$problems"

  if [ "$n" -eq 0 ]; then
    # Every situation and question of either exploration is in the file, or set aside with why.
    refuse "$(jq -r --slurpfile a "$D/explore-claude.json" --slurpfile b "$D/explore-codex.json" "$ONE"'
      ([$a[0], $b[0]] | map(.situations[].id, .questions[].id)) as $all
      | ([.situations[].from // [], (.questions[].from // []), [.set_aside // [] | .[].id]] | add) as $used
      | (($all - $used)[] as $id | "\($id) (\([$a[0], $b[0]] | map(.situations[], .questions[]) | map(select(.id == $id))[0] | .title // .question | one)) appears nowhere: put it in a from, or in set_aside with why"),
        (($used - $all) | unique[] | "\(.): no exploration holds it"),
        (.set_aside // [] | .[] | select(.why | blank) | "\(.id): set aside without why")' "$3")"
    kind="$(jq -r .kind "$3")"; bp="$(jq -r .bp "$3")"; numbers
    exist="$(git ls-tree --name-only "$BASE" -- "$DIR/" | grep -E "/$bp-[^/]*$" || true)"
    if [ "$kind" = new ]; then
      [ -z "$exist" ] || refuse "$bp exists already: $exist"
      ! grep -qxF -- "$bp" <<< "$ONCE" || refuse "$bp was held once, and a number is never used again"
      folder="$(jq -r '[.paths[]? | select(endswith("/process.md"))][0] // "" | rtrimstr("/process.md")' "$3")"
    else
      [ -n "$exist" ] || refuse "$bp does not exist on main: there is nothing to change"
      folder="$exist"
    fi
    problems="$(jq -r --arg d "$folder" --arg bp "$bp" --arg dir "$DIR" --arg dom "$DOMAIN" '
      (if $d | startswith("\($dir)/\($bp)-") and (ltrimstr("\($dir)/") | test("^BP-[0-9]{3}-[a-z0-9][a-z0-9-]*$")) then empty else "paths: process.md belongs in \($dir)/\($bp)-<slug>/" end),
      (["\($d)/process.md", "\($d)/acceptance.md"] - (.paths // []) | .[] | "paths: \(.) is missing"),
      (.paths // [] | .[] | select(. != "\($d)/process.md" and . != "\($d)/acceptance.md" and ((startswith("\($dom)/") and endswith(".md") and (contains("..") | not)) | not))
        | "paths: \(.) is neither one of the two documents nor a domain file")' "$3")"
    f="$(jq -r '.branch // ""' "$3")"
    { git check-ref-format --branch "$f" > /dev/null 2>&1 && [[ "$f" =~ ^[A-Za-z0-9._/-]+$ ]] && [ "$f" != main ]; } || problems="$problems${problems:+$'\n'}branch: not a branch the documents can be written on: \"$f\""
    refuse "$problems"
    jq '{kind, bp, branch, paths: (.paths | unique)}' "$3" > "$D/about.json"
  else
    extra="$(jq -r --arg dom "$DOMAIN" '.paths // [] | .[] | select((startswith("\($dom)/") and endswith(".md") and (contains("..") | not)) | not) | "paths: \(.) is not a domain file"' "$3")"; refuse "$extra"
    jq --slurpfile w "$D/view.json" '$w[0].bp as $b | {kind: $b.kind, bp: $b.id, branch: $b.branch, paths: ($b.paths + (.paths // []) | unique)}' "$3" > "$D/about.json"
    ONCE=""; CITED=""
  fi
  prot="$(jq -r '.paths[]' "$D/about.json" | protected | jq -Rn '[inputs]')" || die 2 "cannot tell the protected paths"
  f="$D/decisions-$((n + 1)).md"
  jq -r --slurpfile about "$D/about.json" --argjson prot "$prot" --argjson offset "$offset" --argjson sit "$sit" --argjson n "$n" \
     --argjson cited "$(grep -qxF -- "$(jq -r .bp "$D/about.json")" <<< "$CITED" && echo true || echo false)" "$ONE"'
    def items(f): if length == 0 then "None." else .[] | f end;
    def letter: [97 + .] | implode;
    $about[0] as $a
    | (.situations // [] | to_entries | map(.value + {id: "S\($sit + .key + 1)"})) as $s
    | (.questions | to_entries | map(.value + {id: "Q\($offset + .key + 1)"})) as $q
    | "BP decisions: \($q | length) questions", "",
      (if $n == 0 then "\(.summary | one) \(if $a.kind == "new" then "A new process, \($a.bp)\(if $cited then ", the number that the documents already give it" else "" end)" else "A change to \($a.bp)" end)."
       else "Second and last series for \($a.bp): what your answers, or the review of the documents, opened." end), "",
      "## How to answer", "",
      "In one comment: `\([$q[] | .id][0:2] | map("\(.) a") | if length == 0 then "Paths: yes" else join(", ") end)`, or `\($q[-1].id // "Q1"): ` and your own words. \(if ($prot | length) > 0 then "To approve the paths below, add a line `Paths: yes`. " else "" end)What you leave out stays open: nothing is assumed.", "",
      "## Questions", "",
      (if ($q | length) == 0 then "None: the sources answer everything.", "" else empty end),
      ($q[] | "**\(.id)** \(.title | one)", "", "\(.situation | one) \(.question | one)", "",
        (.options | to_entries[] | "- \(.key | letter). \(.value.option | one): \(.value.consequence | one)"), "",
        "Recommended: \(.recommended). \(.reason | one)",
        (if .cost | blank then empty else "", "Cost: \(.cost | one)" end),
        "", "What you would notice: \(.difference | one) Looked for in: \(.no_source | one)\(if .opened_by then " Opened by: \(.opened_by)." else "" end)\(if (.from // [] | length) > 0 then " (\(.from | join(", ")))" else "" end)", ""),
      "## Protected paths to approve", "",
      (if ($prot | length) == 0 then "None of the paths below is protected." else ($prot[] | "- `\(.)`") end),
      (($a.paths - $prot) | if length > 0 then "", "Written too, not protected: \(map("`\(.)`") | join(", "))." else empty end),
      "", "Branch: `\($a.branch)`. Nothing is pushed without your approval, and only you merge.", "",
      (if ($s | length) > 0 then "## Situations", "", ($s[] | "- **\(.id)** \(.title | one)\(if (.from // [] | length) > 0 then " (\(.from | join(", ")))" else "" end)", "  - Must happen: \(.must | map(one) | join("; "))", "  - Must never happen: \(.must_never | map(one) | join("; "))"), "" else empty end),
      (if $n == 0 then
        "## Rules that a source already gives", "", (.rules // [] | items("- \(.rule | one) (\(.source | one))")), "",
        "## What it touches", "", (.impact // [] | items("- `\(.path | one)`: \(.what | one)")), "",
        "## Drafts and superseded documents, not followed", "", (.drafts // [] | items("- `\(.path | one)`: \(.what | one)")), "",
        "## Merged or set aside", "", "A and B are the two explorations. What is merged bears its origins above.", "", (.set_aside // [] | items("- \(.id): \(.why | one)")), "" else empty end),
      (if $n == 0 or (.technical // [] | length) > 0 then "## Left to the contract", "", (.technical // [] | items("- \(one)")), "" else empty end),
      ($a + {series: ($n + 1), questions: [$q[] | {id, title: (.title | one), options: [range(.options | length) | letter]}], situations: [$s[] | {id, title: (.title | one)}]} | hidden)' "$3" > "$f"
  rendered "$f" "the decision file, $(jq '.questions | length' "$3") question(s)"
}

still_open() { jq -e '.open != null and .open.settled == null' "$D/view.json" > /dev/null; }
cmd_open() { # <issue> <dir> <question.md>
  number "$1"; setup; outside "$2"; mkdir -p "$D"; look "$1"; in_mode write
  [ "$(v '.series | length')" -ge "$SERIES_MAX" ] || die 12 "a series of questions remains: ask with bp.sh decisions"
  ! still_open || die 12 "a question is open already: $(v .open.url)"
  [ -f "$3" ] || die 2 "no such file: $3"
  grep -q '[^[:space:]?].*?' "$3" || refuse "$3 asks no question"
  jq -Rsr "$ONE"'"BP open: a question is left", "",
    "Both series of questions are used, and the documents cannot be finished without this answer.", "", sub("[[:space:]]+$"; ""), "",
    "One comment here, in your own words, settles it, or cuts the scope so that it no longer arises. What you write is the source of the rule, word for word; quoted lines are not read. Then start the command again: nothing is reviewed before.", "",
    ({question: one} | hidden)' "$3" > "$D/open.md"
  rendered "$D/open.md" "the question left"
}

# ---- what is posted ----------------------------------------------------------------------------------
send() { # <issue or pull request> <file>
  local size rc=0 url
  bash "$REVIEW" scan "$2" || { rc=$?; echo "bp: not posted (review.sh scan exit $rc)" >&2; exit "$rc"; }
  size="$(jq -Rs length "$2")"
  [ "$size" -le "$COMMENT_MAX" ] || die 13 "nothing posted: $2 is $size characters long, and a comment holds $COMMENT_MAX at most"
  url="$(gh api "repos/$REPOSITORY/issues/$1/comments" -F "body=@$2" --jq '.html_url')" || die 2 "could not post on #$1. Look at it before posting again: a request that fails may still have arrived"
  echo "bp: posted $url"
}
cmd_post() { # <issue> <dir> <split|decisions|open|trace>
  local f
  number "$1"; setup; outside "$2"
  case "$3" in split|decisions|open|trace) ;; *) die 2 "nothing named $3 is posted: split, decisions, open or trace" ;; esac
  mkdir -p "$D"; look "$1"
  case "$3" in
    split) f="$D/split.md"; in_mode explore; [ "$(v .split)" = null ] || die 12 "the split is already posted: $(v .split.url)" ;;
    decisions) f="$D/decisions-$(($(v '.series | length') + 1)).md"
      [ -f "$f" ] || die 12 "no decision file waits to be posted: bp.sh decisions writes it" ;;
    open) f="$D/open.md"; in_mode write; ! still_open || die 12 "a question is open already: $(v .open.url)" ;;
    trace) f="$D/trace.md"; [ -f "$f" ] && [ -f "$D/checked.json" ] || die 12 "no trace: check.sh writes it once the documents are clean"
      [ "$(sed -n 's/^<!-- design-bp: \(.*\) -->$/\1/p' "$f" | tail -1 | jq -cS .files)" = "$(jq -cS .files "$D/checked.json")" ] || die 5 "the trace is not that of the documents checked: run check.sh again" ;;
  esac
  [ -f "$f" ] || die 12 "nothing to post at $f"
  [ "$3" = trace ] || [ "$(cat "$f.sha256" 2> /dev/null)" = "$(sha "$f")" ] || die 5 "$f changed since it was rendered: change its JSON, and render it again"
  send "$1" "$f"
}
cmd_revised() { # <issue> <dir> <reply.md>
  number "$1"; setup; outside "$2"
  [ -f "$D/view.json" ] && [ "$(v .mode)" = revise ] || die 12 "no request was listed in $D: bp.sh mode comes first"
  [ -s "$3" ] || die 2 "no reply in $3"
  { echo "BP revision: $(v '.requests | length') request(s) read"; echo; cat -- "$3"; echo
    v '"<!-- design-bp: \({taken: [.requests[].key]} | tojson) -->"'; } > "$D/revision.md"
  send "$(v .pull.number)" "$D/revision.md"
}

# ---- the reviews ---------------------------------------------------------------------------------------
as_checked() { # are the documents of the work tree those that check.sh accepted?
  [ -f "$D/checked.json" ] || return 1
  local f h
  while IFS=$'\t' read -r f h; do [ -f "$f" ] && [ "$(sha "$f")" = "$h" ] || return 1; done < <(jq -r '.files | to_entries[] | "\(.key)\t\(.value)"' "$D/checked.json")
}
change_for() { awk -v h="### $2" '$0 == h { on = 1; next } /^### / { on = 0 } on' "$1"; } # <changes.md> <identifier>

cmd_review() { # <issue> <dir> <cycle> [<claude.json|invalid> <codex.json|invalid> <changes.md>]
  local cycle="$3" max mode who letter prev f id branch ids missing=""
  number "$1"; setup; outside "$2"; [ -f "$D/view.json" ] || die 12 "bp.sh mode comes first"
  mode="$(v .mode)"
  case "$mode" in write) max=2 ;; revise) max=1 ;; *) die 12 "nothing is reviewed in mode $mode" ;; esac
  [ "$mode" != write ] || ! still_open || die 12 "nothing is reviewed while a question is open: $(v .open.question) ($(v .open.url))"
  case "$cycle" in ''|*[!0-9]*) die 2 "not a cycle: $cycle" ;; esac
  [ "$cycle" -ge 1 ] && [ "$cycle" -le "$max" ] || die 12 "at most $max review cycle(s) in mode $mode: no cycle $cycle"
  [ ! -e "$D/documents-c$cycle-claude.in" ] || die 12 "the inputs of cycle $cycle are built already, and are not changed"
  as_checked || die 12 "the documents are not those that check.sh accepted: run it first"
  if [ "$cycle" -eq 2 ]; then
    [ -e "$D/documents-c1-claude.in" ] || die 12 "cycle 1 comes first"
    [ $# -eq 6 ] || die 2 "the second cycle takes both first outputs, or invalid, and what was changed for each finding"
    [ -s "$6" ] || die 2 "no such file, or an empty one: $6"
    for f in "C $4" "X $5"; do
      ids="$(bash "$REVIEW" ids "${f%% *}" "${f#* }")" || exit $?
      while IFS=$'\t' read -r id _; do [ -z "$id" ] || change_for "$6" "$id" | grep -q '[^[:space:]]' || missing="$missing${missing:+, }$id"; done <<< "$ids"
    done
    [ -z "$missing" ] || die 5 "$6 does not say, under \"### <identifier>\", what was changed for $missing"
  else
    [ $# -eq 3 ] || die 2 "the first cycle takes no earlier output"
  fi
  branch="$(v .bp.branch)"
  mapfile -t PATHS < <(v '.bp.paths[]')
  git add -N -- "${PATHS[@]}"
  v '.issue | "\(.title)", "", .body' > "$D/feature.md"
  for who in claude codex; do
    letter=C; prev="${4:-}"; [ "$who" = claude ] || { letter=X; prev="${5:-}"; }
    f="$D/documents-c$cycle-$who"
    { cat <<TXT
Review the documents of $(v .bp.id) below against the maintainer's answers, the decision file and the trace, as a diff review.

They are the business documents of a Business Process: process.md says what happens and under which
rules, acceptance.md how one sees it. No code exists for it yet, and none is expected here. Look for:
- a rule that neither its source in the trace nor an answer gives, or that says more than they do;
- an answer, a situation or a refusal that the documents do not carry, or carry otherwise;
- a scenario whose outcome nobody could observe, or that does not say what must not happen;
- a contradiction inside the documents, or with an active decision, a domain file or another process;
- a technology, a mechanism or a plan; and any breach of the rules of derivation below.
A point that only the maintainer can settle carries its escalation, product_choice or
requirement_meaning: neither you nor the author chooses for them. Write no verification obligation.

TXT
      cat "$HERE/derivation-rules.md"
      part ISSUE "$D/feature.md"; part "DECISION FILE AND ANSWERS" "$D/decisions.md"
      part TRACE "$D/trace.md"; part "OUTPUT OF THE CHECK WITHOUT A MODEL" "$D/check.log"
      if [ "$mode" = revise ]; then
        v '.requests[] | "- \(.body)"' > "$D/requests.md"; part "WHAT THE MAINTAINER ASKS TO CHANGE" "$D/requests.md"
        printf '\nReview only what this revision changes, against what the maintainer asked and answered.\n'
        git diff "refs/remotes/origin/$branch" -- "${PATHS[@]}" > "$D/documents.diff"
      else git diff "$BASE" -- "${PATHS[@]}" > "$D/documents.diff"; fi
      part "DIFF OF THE DOCUMENTS" "$D/documents.diff"
      if [ "$cycle" -eq 2 ]; then
        printf '\nThis is the second cycle: verify. Your earlier findings, and what the author changed for each:\n'
        if [ "$prev" = invalid ]; then echo; echo "Your first output was refused by the check of its form, and none of its findings is kept."; change_for "$6" "$letter"
        else
          while IFS=$'\t' read -r id _; do
            [ -n "$id" ] || continue
            jq -r --argjson i "$((${id#"$letter"} - 1))" --arg id "$id" '.blocking_findings[$i] | "\n\($id) (\(.priority)): \(.title)\n\(.detail)\nTo resolve it: \(.recommendation)"' "$prev"
            printf 'Changed: '; change_for "$6" "$id" | sed '/^[[:space:]]*$/d'
          done < <(bash "$REVIEW" ids "$letter" "$prev")
        fi
      fi
    } > "$f.in"
    if [ "$cycle" -eq 2 ]; then bash "$REVIEW" idsfile "$f.ids" "$letter" --previous "$prev"; else bash "$REVIEW" idsfile "$f.ids" "$letter"; fi
    bash "$REVIEW" mark "$f.in"
  done
  echo "bp: review cycle $cycle of at most $max, inputs $D/documents-c$cycle-claude.in and $D/documents-c$cycle-codex.in"
}
cmd_ran() { # <dir> <cycle> [options]
  outside "$1"; [ -e "$D/documents-c$2-claude.in" ] || die 12 "no review cycle $2 in $D"
  local f="$D/documents-c$2-claude.call.json"; shift 2; reported "$@"
  jq -n --arg m "$MODEL" --argjson t "$TOKENS" --argjson s "${SECS:-null}" '{model: (if $m == "" then null else $m end), effort: null, tokens: $t, seconds: $s}' > "$f"
}

cmd_calls() { # <dir>
  local c who f n=0 max=2
  outside "$1"
  echo "| Call | Model | Effort | Tokens | Seconds | Status |"; echo "| --- | --- | --- | --- | --- | --- |"
  if [ -f "$D/state.json" ]; then
    jq -r 'def n: if . == null then "not read" else tostring end; .calls[]
      | "| explore, \(if .by == "codex" then "Codex" else "Claude" end) | \(.model | n) | \(.effort | n) | \(.tokens | n) | \(.seconds | n) | \(.status) |"' "$D/state.json"
  fi
  for c in 1 2; do
    [ ! -e "$D/documents-c$c-claude.in" ] || n=$c
    for who in Claude Codex; do
      f="$D/documents-c$c-${who,,}.call.json"; [ -f "$f" ] || continue
      jq -r --arg w "$who" --arg c "$c" 'def n: if . == null then "not read" else tostring end;
        "| review \($c), \($w) | \(.model | n) | \(.effort | n) | \(.tokens | n) | \(.seconds | n) | \(if (.exit // 0) == 0 then "returned" else "exit \(.exit)" end) |"' "$f"
    done
  done
  [ ! -f "$D/view.json" ] || [ "$(v .mode)" != revise ] || max=1
  echo
  echo "Explorations: $([ -f "$D/state.json" ] && count || echo 0) of at most 2, plus one repeat of a refused output each. Review cycles: $n of at most $max."
}

# ---- the push -------------------------------------------------------------------------------------------
cmd_push() { # <issue> <dir> [--unfinished]
  local branch changed f named bad="" reason rc=0
  number "$1"; setup; outside "$2"; [ $# -eq 2 ] || [ "$3" = --unfinished ] || die 2 "unknown option: $3"
  mkdir -p "$D"; look "$1"; in_mode write revise waiting
  [ "$(v .bp)" != null ] || die 12 "no decision file is posted"
  branch="$(v .bp.branch)"
  [ "$(git symbolic-ref -q --short HEAD)" = "$branch" ] || die 12 "the documents are pushed from their branch, $branch"
  changed="$(git diff --name-only --no-renames "$BASE...HEAD")"
  [ -n "$changed" ] || die 12 "$branch changes nothing"
  named="$(v '.bp.paths[]')"
  while IFS= read -r f; do grep -qxF -- "$f" <<< "$named" || bad="$bad${bad:+, }$f"; done <<< "$changed"
  [ -z "$bad" ] || die 12 "not pushed: the decision file does not name $bad"
  changed="$(protected <<< "$changed")" || die 2 "cannot tell the protected paths"
  while IFS= read -r f; do
    [ -z "$f" ] || jq -e --arg f "$f" '.approval | . != null and .yes and (.paths | index($f) != null)' "$D/view.json" > /dev/null || bad="$bad${bad:+, }$f"
  done <<< "$changed"
  [ -z "$bad" ] || die 12 "not pushed: the maintainer has not approved $bad, with \"Paths: yes\" in a comment of $MAINT on #$1"
  mapfile -t PATHS <<< "$named"
  [ -z "$(git status --porcelain -- "${PATHS[@]}")" ] || die 12 "not pushed: a document is not committed as it stands"
  [ "${3:-}" = --unfinished ] || as_checked || die 12 "not pushed: the documents are not those that check.sh accepted"
  # The run guards see this command, not the push inside it: ask them about the push itself.
  reason="$(jq -n --arg c "git push -u origin $branch" --arg d "$REPO" '{session_id: "design-bp", hook_event_name: "PreToolUse", tool_name: "Bash", cwd: $d, tool_input: {command: $c}}' \
    | CLAUDE_PROJECT_DIR="$REPO" bash "$GUARDS" pre-tool-use)" || rc=$?
  [ "$rc" -eq 0 ] || die 2 "the run guards could not judge the push"
  [ -z "$reason" ] || die 12 "not pushed. $(jq -r '.hookSpecificOutput.permissionDecisionReason // .' <<< "$reason")"
  git push -u origin "$branch" || die 2 "the push failed"
  echo "bp: pushed $branch at $(git rev-parse HEAD)"
  [ -z "$changed" ] || echo "Changes protected paths (ADR-ORG-009 §4): $(sed 's/.*/`&`/' <<< "$changed" | paste -sd, - | sed 's/,/, /g'). Opened by #$1, approved in the maintainer's comment $(v .approval.url)."
}

usage="usage: bp.sh mode <issue> <dir> | numbers | brief <issue> <dir> <brief.md> | prepare <dir> | accept <dir> [--model <id>] [--tokens <n>] [--seconds <n>] | codex <dir> | split <issue> <dir> <split.json> | decisions <issue> <dir> <file.json> | open <issue> <dir> <question.md> | post <issue> <dir> <split|decisions|open|trace> | review <issue> <dir> <1|2> [<claude.json|invalid> <codex.json|invalid> <changes.md>] | ran <dir> <cycle> [options] | push <issue> <dir> [--unfinished] | revised <issue> <dir> <reply.md> | calls <dir>"
cmd="${1:-}"; [ $# -eq 0 ] || shift
case "$cmd:$#" in
  mode:2|numbers:0|brief:3|prepare:1|codex:1|split:3|decisions:3|open:3|post:3|review:3|review:6|push:2|push:3|revised:3|calls:1) "cmd_$cmd" "$@" ;;
  accept:[1-7]) cmd_accept "$@" ;;
  ran:[2-8]) cmd_ran "$@" ;;
  *) die 2 "$usage" ;;
esac
