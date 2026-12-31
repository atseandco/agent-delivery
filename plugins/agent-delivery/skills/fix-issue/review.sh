#!/usr/bin/env bash
# Mechanical checks of the fix-issue agreement review (ADR-ORG-004 section 1, and the
# agreement rule of ADR-ORG-010). SKILL.md says when each one runs; this file only says
# what each one does.
#
#   review.sh scan    <input>                  0 clean, 3 secret-shaped value found,
#                                              9 a path of the repository found
#   review.sh guard   <record>                 writes the working-tree fingerprint
#   review.sh compare <before> <after>         0 identical, 4 different
#   review.sh check   <output.json> [<ids>] [--markers <input.markers>]
#       0 valid and consistent, 5 invalid or inconsistent, 7 the validator itself failed;
#       <ids>: the identifiers the input asked this reviewer to resolve, one per line
#       (identifier, then optionally a tab and a title); without it, none.
#       --markers: the markers file `mark` wrote for the input; the output's read_markers
#       must be every one of them, in order, and nothing else (ADR-ORG-013). It then says, on
#       "evidence:" lines, whether the words that each blocking finding quotes are where the finding
#       says, in <input> or in a file of the work tree, white space apart (issue #10). That changes
#       neither the exit code nor a decision. Without --markers, an output that a version before 1.10.0
#       saved is accepted in its own form, without exact locations nor quotes.
#   review.sh repeat  <dir>/<step>-c<n>-<claude|codex> | <dir>/plan-targeted-<claude|codex>
#       asks once more for an output that check refused (ADR-ORG-017 section 5, issue #23), under the
#       names every review gives a call's files: <call>.in, .in.markers, .ids, .json ... It checks the
#       output itself, writes a new <call>.in, the same input and then the check's error, scans it and
#       marks it afresh, and keeps the refused output and the call's other files as <call>.refused.*.
#       <call>.ids stays. The call is then made as the first one was, and its output takes the usual
#       name. 0; 12 when this call was repeated already: its output is invalid; 2 on usage, on an
#       output that is missing or passes its checks; 3, 7 or 9 as scan and check. Anything but 0
#       leaves every file as it was.
#   review.sh ids     <prefix> <output.json|invalid>
#       the identifiers of a first cycle's blocking findings: <prefix>1, <prefix>2 ...,
#       each followed by a tab, the finding's priority, a tab and its title; nothing for an
#       invalid output.
#   review.sh pending <obligations.json> <output.json|invalid>
#       the obligations of step 2 that this first-cycle diff-review output did not resolve,
#       in the format of ids, for that reviewer's second cycle (ADR-ORG-011, issue #423);
#       every obligation after an invalid output. 0, or 2 on usage.
#   review.sh mark    <input>
#       marks a reviewer's input in place (ADR-ORG-013): a line of its own,
#       read-marker-<ten random digits>, after every 200 lines and after the last one,
#       and the markers in order in <input>.markers. 0, or 2 on usage, a missing input, an
#       input inside the repository, or one already marked (a markers file or a marker
#       line), which is left as it was.
#   review.sh idsfile <ids> <prefix> [--obligations <obligations.json>]
#                     [--previous <output.json|invalid>]
#       writes one reviewer's identifiers file for one cycle (issue #445): the obligations
#       not resolved in its previous output (every one without --previous), as pending
#       prints them, then its previous output's blocking findings under <prefix>, as ids
#       prints them; an empty file when there is none. 0, or 2 on usage, a missing file or
#       an existing <ids>, which is never overwritten.
#   review.sh obligations <output.json>...
#       the verification obligations of step 2's outputs, as one JSON array, numbered
#       O1, O2 ... in the order of the files given.
#   review.sh obligations [<output.json>...] [--carry <plan-cycle-2 output.json>...]
#       with --carry, also the new P1s of the plan review's second cycle that are neither
#       regressions nor escalated, numbered after the obligations, each with
#       "origin": "plan-c2" and its finding's recommendation as criterion (ADR-ORG-012).
#   review.sh obligations ... --design <design-checks.json>
#       also the checks of the design records the issue implements, as design-checks.sh printed
#       them (issue #11), numbered last, each with its criterion and origin.
#   review.sh obligations ... --settled <plan-settled.json>
#       also what `settle` wrote (ADR-ORG-017 section 4), numbered before the design's checks. Without it, 2
#       when that file is beside one of the plan's outputs given, or when a second-cycle one (plan-c2-*)
#       leaves a point unresolved: a disagreement is never dropped in silence.
#   review.sh obligations ... --out <file>
#       writes the array to <file>, outside the repository, instead of stdout (issue #17).
#   review.sh noids   <file>...                0 none, 10 a finding identifier found
#       a plan (or breakdown file) given to the reviewers names no finding identifier, C<n>,
#       X<n> or O<n> as a whole word (issue #422); each one found is named with its lines.
#   review.sh decide  <plan|diff|breakdown> <1|2> <claude.json|invalid> <codex.json|invalid>
#                     [<claude.ids> <codex.ids>]
#       the decision of a cycle on two outputs that passed check: one line
#       "decide: continue|revise|draft|settle|stop", then its reasons. 0, or 2 on usage. The
#       identifiers files the second cycle gave each reviewer give the priority of an
#       earlier identifier it left unresolved: at the diff review's second cycle, an open P1
#       opens a draft, and one whose priority they do not give as P1 stops (ADR-ORG-011).
#       At the plan review's second cycle, a new P1 that is neither a regression nor
#       escalated is carried to step 7 as an obligation ("carried: " lines); an escalated
#       finding stops the plan and the diff at either cycle (ADR-ORG-012).
#       At the diff review's second cycle, <dir>/diff-c1-codex.json stands for the second reviewer's when `second` answered `same`; 2 otherwise.
#       "settle", at the plan review's second cycle only: nothing stops but earlier P1s left unresolved,
#       one "open: " line each (ADR-ORG-017 section 4, issue #25).
#   review.sh targeted <dir> <claude|codex> <issue file> <plan file> <points.json>
#       after "settle": builds the input of the one targeted check of a reviewer, as
#       <dir>/plan-targeted-<reviewer>.in, scanned and marked, with its .ids: the issue, the revised plan, and
#       the points of that reviewer which the author revised for, no other. <points.json> is the author's, one
#       object for each open point: {id, choice: "revise", change} or {id, choice: "dispute", evidence}, and
#       the answers that `settle` reads. 0; 12 when that reviewer's check was built already; 2 on usage, a
#       review that has nothing to settle or no such point; 3 or 9 as scan; 10 when the plan names a finding
#       identifier, or a change one that this input does not ask. Anything but 0 leaves no file.
#   review.sh settle  <dir> <points.json>
#       what becomes of each open point, once the targeted checks are in: one line
#       "settle: continue|stop", then "closed: ", "carried: ", "disagreement: ", "held: " and "reason: " lines,
#       and for each disagreement carried, a "pull request: " line. A point unresolved or disputed is a
#       disagreement. It is carried when the author answers that the choice is local and reversible, and held
#       otherwise: files (paths from the root, none protected), revert_is_enough true with revert_because,
#       reused_elsewhere false with reuse_because, reviewer_says and author_says. After `continue`,
#       <dir>/plan-settled.json holds the obligations left, each with its origin, the criterion of a
#       disagreement copied from the finding's own first-cycle output. 0; 5 when a targeted output is refused
#       and was not asked for once more; 7 as check; 2 on usage or a check that was not made.
#   review.sh version <dir>/diff-c1
#       when the inputs of the diff review's first cycle are built: keeps the version that the second reviewer reads, in
#       <dir>/diff-c1.version (second-input.sh, issue #43). 0; 12 once that reviewer has answered; 2 when it cannot be kept, and the
#       second cycle then gets the whole diff. The work tree, the index and the repository are left as they were.
#   review.sh second  <dir>/diff-c2 <issue number> --issue <file> --output <file> [--changes <changes.json>] [--direction <file>]
#       the input of the second reviewer in the second cycle of the diff review. It compares that version with the work tree, prints
#       "second: same|correction|whole; rule: ...; decided by: ..." (the rules are in second-input.sh), and builds
#       <dir>/diff-c2-codex.in from that answer, scanned and marked, with its .ids and its .input.json; no input after `same`. <file>s: the
#       issue's body, the latest output of step 6, what the maintainer directed. <changes.json>: {"X1": "what the author changed"}, one
#       text for each identifier that is asked, and no other. 0; 2 on usage or a missing file; 3, 7 or 9 as scan and check; 10 when a
#       change names an identifier that is not asked; 12 once the call was made. Anything but 0 leaves no input.
#   review.sh codex   <input> <output.json> <prefix> [<ids>]
#       scan, review lock, copy of the working tree, auth record, guard, codex exec on the copy
#       under a permission profile that denies the repository, with the model and the reasoning
#       effort of the level that codex-level.sh finds, guard, lock released, check (with <ids>, and
#       with --markers <input>.markers when `mark` marked the input).
#       0 approve or block (read the verdict), 2 refused (a .codex/ entry, an unusable
#       path, unreadable run bounds), 3 secret, 4 write, 5 invalid, 6 second reviewer
#       unavailable, 7 validator failed, 8 the call exceeded minutes_per_codex_review
#       (run_bounds of the repository profile, issues #370 and #460; AGENT_PROFILE overrides it, for tests),
#       9 the input holds a path of the repository (issue #381), 12 the call was made already: its
#       output is there, and a refused one is asked for through `repeat` (issue #23). 2 for the second cycle of the diff
#       review when `second` did not build its input, or when it changed since.
#       6 too, before Codex is called, when a path to deny is a mount whose folder was deleted, which
#       the sandbox cannot start over: it is named (issue #23). After 4, 6 or 8 an output, if any, is
#       set aside as <output.json>.partial, so that the same call can be made again.
#       The level, its model and its effort, the rule and the first path that decided it are on one
#       line, "codex: level ...". 2 when the file of levels, codex-levels.json, cannot be read. After a
#       call that answered, "codex: MODEL DIFFERS" or "codex: MODEL NOT PRINTED" says that the model
#       Codex printed is not the one asked, or that it printed none; neither refuses the output.
#   review.sh ask     <input> <output.json> <prefix> <schema.json>
#       the same call to Codex for another skill (skills/design, issue #11), with that skill's
#       output schema, at the level critical, web search disabled, and the directory of
#       <prefix> denied too; the output is not checked here. Exit codes of codex, 5 and 12 excepted.
#   review.sh validate <output.json> <schema.json> [--markers <input.markers>]
#       the output against a schema, then against the input's read markers: 0, 5 or 7 as check.
#
# Paths are resolved once, from the caller's directory. Every path this script writes or
# validates (guard records, outputs, codex prefixes and inputs, identifiers files) must be
# outside the repository (exit 2 otherwise). Two exceptions, both in .claude/logs/runs/, which
# git ignores (RUN_LOG_DIR overrides the directory, for tests): after the guard comparison,
# `codex` and `ask` append one line per call to codex-calls.jsonl, for the run record of issue #371,
# written to <prefix>.call.json too; and while they run, they hold its review lock, reviews/codex.<pid>, which the run guards read
# (hooks/run-guards.sh, issue #9).

set -euo pipefail

# The repository is the work tree the review runs in, not the plugin's, which may be installed
# elsewhere; the schema ships with the plugin, next to this script (issue #460).
HERE="$(cd "$(dirname "$(realpath "$0")")" && pwd)"
REPO="${CLAUDE_PROJECT_DIR:-$(git rev-parse --show-toplevel 2>/dev/null || true)}"  # empty outside one: refused below
[ -n "$REPO" ] || { echo "review.sh: not inside a git work tree" >&2; exit 2; }
SCHEMA="$HERE/review-output.schema.json"
BOUNDS="${AGENT_PROFILE:-$REPO/.claude/agent-profile.json}"
RUN_LOG="${RUN_LOG_DIR:-$REPO/.claude/logs/runs}/codex-calls.jsonl"

die() { echo "review.sh: $2" >&2; exit "$1"; }
. "$HERE/codex-level.sh"
. "$HERE/second-input.sh"

# Resolve a path once, from the caller's directory; every later use is absolute.
abs() { realpath -m -- "$1"; }

outside_repo() {
  local p
  p="$(realpath -m -- "$1")"
  case "$p/" in "$REPO"/*) die 2 "refused, inside the repository: $p" ;; esac
}

# Shapes of secret values. Each pattern is written so that it does not match its own
# text: the character right after each literal prefix is a bracket or a parenthesis,
# which the pattern itself does not accept there. The OpenAI prefix must start a word,
# so that kebab-case words ending in "sk-" ("risk-assessment-...") do not match.
SECRET_PATTERNS=(
  'openai-key|(^|[^A-Za-z0-9_-])sk-(proj-|svcacct-|admin-)?[A-Za-z0-9_-]{20,}'
  'github-token|gh[pousr]_[A-Za-z0-9]{36,}'
  'github-app-token|ghs_[0-9]+_[A-Za-z0-9_-]+[.][A-Za-z0-9_-]+[.][A-Za-z0-9_-]+'
  'github-pat|github_pat_[A-Za-z0-9_]{22,}'
  'private-key|-----BEGIN ([A-Z0-9]+ )*PRIVATE KEY-----'
  'jwt|eyJ[A-Za-z0-9_-]{10,}[.]eyJ[A-Za-z0-9_-]{10,}[.][A-Za-z0-9_-]{10,}'
)

cmd_scan() {
  local input="$1" found=0 entry name re lines
  [ -f "$input" ] || die 2 "no such input: $input"
  for entry in "${SECRET_PATTERNS[@]}"; do
    name="${entry%%|*}"; re="${entry#*|}"
    # Print the pattern name and line numbers only, never the matched value.
    lines="$(grep -n -E -e "$re" -- "$input" | cut -d: -f1 | paste -sd, -)" || true
    if [ -n "$lines" ]; then
      echo "scan: $name shape at line(s) $lines of $input"
      found=1
    fi
  done
  if [ "$found" -eq 1 ]; then
    echo "scan: STOP, input not sent"
    return 3
  fi
  scan_repo_paths "$input" || return 9
  echo "scan: clean ($input)"
}

# The repository's paths reach Codex only as the keys of the profile that denies them
# (issue #381): an input holding one, typically in test or build output, is refused. The
# paths are those the profile denies (repo_paths, below). A path counts when it is followed
# by a character that cannot continue a file name, so that a sibling such as <root>-dv2
# is not taken for the root.
scan_repo_paths() {
  local input="$1" paths p lines hits=""
  paths="$(repo_paths)" || die 2 "could not list the paths to deny for $REPO"
  [ -n "$paths" ] || die 2 "no path to deny for $REPO"
  while IFS= read -r p; do
    # A literal search (index), never a pattern: the path is passed through the
    # environment, which awk does not unescape.
    lines="$(P="$p" awk '{ s = $0; p = ENVIRON["P"]
        while ((i = index(s, p)) > 0) {
          if (substr(s, i + length(p), 1) !~ /[A-Za-z0-9._-]/) { print NR; break }
          s = substr(s, i + 1) } }' "$input" | paste -sd, -)" || true
    if [ -n "$lines" ]; then hits="$hits${hits:+,}$lines"; fi
  done <<< "$paths"
  [ -n "$hits" ] || return 0
  hits="$(tr ',' '\n' <<< "$hits" | sort -nu | paste -sd, -)"
  echo "scan: repository path at line(s) $hits of $input"
  echo "scan: input not sent; rebuild it with the repository root replaced by ."
  return 1
}

# Fingerprint: git status of tracked and untracked files, and the sha256 of every file
# git does not ignore. Ignored files are not hashed: they include the secret files that
# .claude/settings.json denies to Claude.
cmd_guard() {
  local record="$1"
  outside_repo "$record"
  {
    echo "# git status --porcelain=v1 --untracked-files=all"
    git -C "$REPO" status --porcelain=v1 --untracked-files=all
    echo "# sha256 of tracked and untracked, non-ignored files"
    (cd "$REPO" && git ls-files -z --cached --others --exclude-standard --deduplicate \
      | xargs -0 -r sh -c 'for f; do [ -f "$f" ] && printf "%s\0" "$f"; done; true' _ \
      | xargs -0 -r sha256sum --)
  } > "$record"
  echo "guard: $(basename "$record") files=$(grep -c '^[0-9a-f]\{64\} ' "$record" || true) digest=$(sha256sum "$record" | cut -c1-16)"
}

cmd_compare() {
  local before="$1" after="$2"
  if diff -u "$before" "$after" > /dev/null; then
    echo "guard: unchanged ($(basename "$before") = $(basename "$after"))"
  else
    echo "guard: CHANGED during the review, STOP"
    diff -u "$before" "$after" | grep -E '^[+-][^+-]' || true
    return 4
  fi
}

# An output against a schema: 0, 5 when it is not JSON or the schema rejects it, 7 when the
# validator itself cannot run.
check_schema() {
  local out="$1" schema="$2" rc=0 log arc=0
  [ -s "$out" ] || { echo "check: no output at $out"; return 5; }
  case "$out" in *.json) ;; *) die 2 "output must end in .json: $out" ;; esac
  echo "check: $(basename "$out") sha256 $(sha256sum "$out" | cut -c1-16)"
  if ! jq -e . "$out" > /dev/null 2>&1; then
    echo "check: INVALID, not a JSON document"
    return 5
  fi
  echo "check: pnpm $(pnpm --version 2>/dev/null || echo unavailable), ajv-cli 5.0.0"
  log="$(cd "$REPO" && pnpm dlx ajv-cli@5.0.0 validate --spec=draft2020 --strict=true \
        -s "$schema" -d "$out" 2>&1)" || arc=$?
  printf '%s\n' "$log"
  if [ "$arc" -eq 0 ] && grep -qxF "$out valid" <<< "$log"; then
    :
  elif grep -qxF "$out invalid" <<< "$log"; then
    echo "check: INVALID against $schema"
    rc=5
  else
    echo "check: VALIDATOR FAILED (exit $arc), not the reviewer's output, STOP"
    return 7
  fi
  return "$rc"
}

# The form of a blocking finding before 1.10.0: no quote, and a place that could be missing or vague
# (issue #10). Prints the schema with that form, for an output that no call of this version gave.
earlier_schema() {
  jq '."$defs".blocking_finding |= (.required -= ["evidence"] | del(.properties.evidence) | .properties.location = {"$ref": "#/$defs/location"})' "$SCHEMA"
}

check_markers() {
  local out="$1" markers="$2" nwant ngot
  nwant="$(grep -c . "$markers" || true)"; ngot="$(jq '.read_markers | length' "$out")"
  if ! jq -e --argjson want "$(grep . "$markers" | jq -R . | jq -s .)" \
       '.read_markers == $want' "$out" > /dev/null; then
    echo "check: INVALID read markers: $ngot returned, $nwant in the input, not every one in order (ADR-ORG-013)"
    return 5
  fi
  echo "check: read markers: $ngot of $nwant"
}

cmd_validate() {
  local out="$1" schema="$2" markers="$3"
  outside_repo "$out"
  [ -f "$schema" ] || die 2 "no such schema: $schema"
  [ -z "$markers" ] || [ -f "$markers" ] || die 2 "no such markers file: $markers"
  check_schema "$out" "$schema" || return $?
  [ -z "$markers" ] || check_markers "$out" "$markers"
}

# A reviewer's output that is not JSON, or that the schema rejects, is the reviewer's
# (5). A validator that cannot run at all is not (7): the step stops for the maintainer.
# Beyond the schema (ADR-ORG-010): the verdict agrees with the blocking findings and the
# resolutions, a P0 is never an obligation, and the resolutions answer exactly the
# identifiers the input listed.
# After a refusal of a call's output, the last line says what comes next: a repeat, or `invalid`.
CALL_INPUT=""   # the input of the call that cmd_codex just made
CALL_NAME='^(.+-c[0-9]+|plan-targeted)-(claude|codex)$'
cmd_check() {
  local rc=0 call="${1%.json}" input="${3:-}"
  check_output "$@" || rc=$?
  if [ "$rc" -eq 0 ]; then report_evidence "$1" "${CALL_INPUT:-${input%.markers}}" || echo "evidence: could not be checked"; fi
  if [ "$rc" -eq 5 ] && [[ "$(basename "$call")" =~ $CALL_NAME ]]; then
    if [ -e "$call.refused.json" ]; then echo "check: refused twice, this output is invalid: it counts as one blocking finding"
    else echo "check: refused, asked for once more through: review.sh repeat $call"; fi
  fi
  return "$rc"
}
check_output() {
  local out="$1" ids="${2:-}" markers="${3:-}" want got missing extra p0
  outside_repo "$out"
  if [ -n "$ids" ]; then [ -f "$ids" ] || die 2 "no such identifiers file: $ids"; fi
  if [ -n "$markers" ]; then [ -f "$markers" ] || die 2 "no such markers file: $markers"; fi
  if [ -z "$markers$CALL_INPUT" ] && jq -e '.blocking_findings | length > 0 and all(.[]; type == "object" and (has("evidence") | not))' "$out" > /dev/null 2>&1; then
    local earlier rc=0
    earlier="$(mktemp --suffix=.json)"; earlier_schema > "$earlier"
    check_schema "$out" "$earlier" || rc=$?
    rm -f -- "$earlier"; [ "$rc" -eq 0 ] || return "$rc"
    echo "check: a saved output, in the form of a version before 1.10.0: no exact location, no quote"
  else
    check_schema "$out" "$SCHEMA" || return $?
  fi
  if ! jq -e '(.verdict == "block") == ((.blocking_findings | length) > 0 or any(.resolutions[]; .status == "unresolved"))' "$out" > /dev/null; then
    echo "check: INCONSISTENT, verdict $(jq -r .verdict "$out") with $(jq '.blocking_findings | length' "$out") blocking finding(s) and $(jq '[.resolutions[] | select(.status == "unresolved")] | length' "$out") unresolved"
    return 5
  fi
  p0="$(jq -r '.verification_obligations[] | select(.priority == "P0") | .title' "$out")"
  if [ -n "$p0" ]; then
    echo "check: INVALID, a P0 is always blocking, never an obligation (ADR-ORG-010): $(paste -sd';' <<< "$p0")"
    return 5
  fi
  [ -z "$markers" ] || check_markers "$out" "$markers" || return $?
  want="$( { [ -z "$ids" ] || cut -f1 "$ids"; } | sed '/^[[:space:]]*$/d' | sort)"
  got="$(jq -r '.resolutions[].finding_id' "$out" | sort)"
  missing="$(comm -23 <(printf '%s\n' "$want" | sed '/^$/d') <(printf '%s\n' "$got" | sed '/^$/d') | paste -sd, -)"
  extra="$(comm -13 <(printf '%s\n' "$want" | sed '/^$/d' | sort -u) <(printf '%s\n' "$got" | sed '/^$/d') | paste -sd, -)"
  if [ -n "$missing" ] || [ -n "$extra" ]; then
    echo "check: INVALID resolutions:${missing:+ not answered $missing}${missing:+${extra:+;}}${extra:+ not asked or answered twice $extra}"
    return 5
  fi
  echo "check: verdict $(jq -r .verdict "$out"), blocking $(jq '.blocking_findings | length' "$out"), obligations $(jq '.verification_obligations | length' "$out"), resolved $(jq '[.resolutions[] | select(.status == "resolved")] | length' "$out") of $(jq '.resolutions | length' "$out"), non-blocking $(jq '.non_blocking_findings | length' "$out")"
}

# The words a blocking finding quotes, looked for where it says they are (issue #10). A quote under
# QUOTE_MIN characters, or with fewer than QUOTE_SIGNS letters or digits, is in most inputs by chance; one over
# QUOTE_MAX points at nothing, since a copy of the input would pass. The schema tells the reviewers
# the same bounds. The report changes no exit code and no decision: a finding blocks all the same.
QUOTE_MIN=15; QUOTE_SIGNS=10; QUOTE_MAX=600

shape_of() { # <text>: the name of the first secret shape in it, or nothing
  local entry
  for entry in "${SECRET_PATTERNS[@]}"; do
    if grep -qE -e "${entry#*|}" <<< "$1"; then echo "${entry%%|*}"; return 0; fi
  done
}
shown() { # <text>: on one line, or its shape in place of a secret-shaped value
  local shape; shape="$(shape_of "$1")"
  if [ -n "$shape" ]; then echo "(not printed: $shape shape)"; else printf '"%s"' "$(squeeze <<< "$1")"; fi
}
squeeze() { LC_ALL=C tr -s '[:space:]' ' ' | sed 's/^ //; s/ $//'; }

# A path as a reviewer gives it, from the root: it may add ./, or the root it read from
from_root() {
  local f="$1" copy
  copy="$(realpath -m -- "${TMPDIR:-/tmp}")/fix-issue-review."
  case "$f" in "$REPO"/*) f="${f#"$REPO"/}" ;; "$copy"????????/*) f="${f#"$copy"????????/}" ;; esac
  printf '%s\n' "${f#./}"
}

# The file a source names: a file that git does not ignore, as in the copy that Codex reads, and no
# link, so that the search reaches nothing else. A reviewer may add a line to it.
source_file() { # <source> -> its path from the root, or 1
  local f; f="$(from_root "$1")"
  [ -f "$REPO/$f" ] || { [[ "$f" =~ ^(.+):[0-9]+(-[0-9]+)?$ ]] && f="${BASH_REMATCH[1]}"; }
  [ -n "$f" ] && [ -f "$REPO/$f" ] && [ ! -L "$REPO/$f" ] || return 1
  git -C "$REPO" --literal-pathspecs ls-files --cached --others --exclude-standard -- "$f" 2>/dev/null | grep -qxF -e "$f" || return 1
  printf '%s\n' "$f"
}

# The line of a file where a quote starts, or 1: a literal search in the file's words on one line, its
# read markers left out. A reviewer that reads its input on stdin cannot always count its lines.
quote_line() { # <quote, squeezed> <file>
  { grep -avnxE -e "$MARKER_RE" -- "$2" || true; } | LC_ALL=C Q="$1" awk '
    { n = $0; sub(/:.*/, "", n); l = substr($0, length(n) + 2)
      gsub(/[[:space:]]+/, " ", l); sub(/^ /, "", l); sub(/ $/, "", l)
      if (l == "") next
      at[++k] = length(all) + (k > 1 ? 2 : 1); no[k] = n; all = all (k > 1 ? " " : "") l }
    END { p = index(all, ENVIRON["Q"]); if (!p) exit 1
      while (at[k] > p) k--
      print no[k] }'
}

report_evidence() { # <output.json> <input, or empty>
  local out="$1" input="$2" n=0 total bad=0 row title quote src where text file said head at
  total="$(jq '[.blocking_findings[] | select(has("evidence"))] | length' "$out")"
  [ "$total" -gt 0 ] || return 0
  while IFS= read -r row; do
    n=$((n + 1))
    title="$(jq -r .title <<< "$row")"; src="$(jq -r .evidence.source <<< "$row")"
    quote="$(jq -r .evidence.quote <<< "$row" | squeeze)"
    head="evidence: finding $n ($(jq -r .priority <<< "$row"), $(shown "$(jq -r .location <<< "$row")")) $(shown "$title"):"
    said=""; text=""; where=""
    if [ -z "$quote" ]; then said="its quote proves nothing: it is empty"
    elif [ "$(jq -Rs 'rtrimstr("\n") | length' <<< "$quote")" -lt "$QUOTE_MIN" ]; then said="its quote proves nothing: under $QUOTE_MIN characters"
    elif [ "$(jq -Rs '[match("[\\p{L}\\p{N}]"; "g")] | length' <<< "$quote")" -lt "$QUOTE_SIGNS" ]; then said="its quote proves nothing: under $QUOTE_SIGNS letters or digits"
    elif [ "$(jq -Rs 'rtrimstr("\n") | length' <<< "$quote")" -gt "$QUOTE_MAX" ]; then said="its quote proves nothing: over $QUOTE_MAX characters"
    elif [[ "$src" =~ ^input(:[0-9]+(-[0-9]+)?)?$ ]] || { [ -n "$input" ] && [ "$src" = "$input" ]; }; then
      where="the input"; [ -z "$input" ] || text="$input"
      [ -n "$text" ] || said="its quote was not looked for: no input was given"
    elif file="$(source_file "$src")"; then where="$file"; text="$REPO/$file"
    else said="its quote was not looked for: $(shown "$src") is no such file of the work tree"
    fi
    if [ -n "$text" ]; then
      if at="$(quote_line "$quote" "$text")"; then said="quote found in $where, line $at"
      else said="quote NOT FOUND in $where: $(shown "$quote")"; fi
    fi
    case "$said" in "quote found"*) ;; *) bad=$((bad + 1)) ;; esac
    echo "$head $said"
  done < <(jq -c '.blocking_findings[] | select(has("evidence"))' "$out")
  echo "evidence: $total blocking finding(s), $bad without a quote that was found"
}

# The repeat of a refused output (ADR-ORG-017 section 5). The reason is the check's own, without the
# validator's preamble and without a path of this machine, since the next input may hold none.
refusal() { # <call>, on stdin what check said: its reason
  local log dir; dir="$(dirname "$1")"
  # The schema's error is what the validator prints between its verdict on the file and pnpm's own last line
  log="$(F="$1.json invalid" awk '$0 == ENVIRON["F"] { on = 1; next } /^Done in .* using pnpm / { next }
    on || /^check: (INVALID|INCONSISTENT)/')"
  log="${log//"$dir/"/}"; log="${log//"$HERE/"/}"; printf '%s\n' "${log//"$REPO"/.}"
}
cmd_repeat() {
  local call="$1" name rc=0 log next f built=""
  name="$(basename "$call")"
  outside_repo "$call"
  [[ "$name" =~ $CALL_NAME ]] || die 2 "not the name of a call, <step>-c<n>-<claude|codex> or plan-targeted-<claude|codex>: $name"
  [ ! -e "$call.refused.json" ] || die 12 "$name was asked for once more already, and there is no third call: its output, if refused, is invalid"
  for f in in in.markers ids; do [ -f "$call.$f" ] || die 2 "no such file: $call.$f"; done
  [ -s "$call.json" ] || die 2 "no output at $call.json: a review that did not come back is not a refused output"
  log="$(check_output "$call.json" "$call.ids" "$call.in.markers" 2>&1)" || rc=$?
  case "$rc" in
    5) ;;
    0) die 2 "$name passes its checks: nothing to ask for once more" ;;
    *) printf '%s\n' "$log"; return "$rc" ;;
  esac
  log="$(refusal "$call" <<< "$log")"
  is_built "$call" "$call.in" correction whole && built=1
  next="$call.next.in"
  { grep -vxE -e "$MARKER_RE" -- "$call.in" || true
    printf '\nAn earlier answer to this input was refused by the script that checks it, for this reason. Do not repeat it.\n%s\n' "$log"
  } > "$next"
  cmd_scan "$next" || { rc=$?; rm -f -- "$next"; echo "repeat: not made, nothing changed"; return "$rc"; }
  rm -f -- "$next.markers"; cmd_mark "$next" > /dev/null
  for f in json in in.markers before after stdout stderr call.json; do
    [ ! -e "$call.$f" ] || mv -- "$call.$f" "$call.refused.$f"
  done
  mv -- "$next" "$call.in"; mv -- "$next.markers" "$call.in.markers"
  if [ -n "$built" ]; then   # the same kind of input, for the same call
    f="$(jq --arg s "$(sha_of "$call.in")" '.sha256 = $s' "$call.input.json")"; printf '%s\n' "$f" > "$call.input.json"
  fi
  echo "repeat: $name is asked for once more, in the same cycle: $call.in, $(grep -c . "$call.in.markers") new read marker(s); the refused output is $call.refused.json"
}

# The identifiers of a first cycle's blocking findings, which the second cycle's input
# gives that reviewer and its output must resolve (ADR-ORG-010). An invalid output has
# none: its check error goes to the reviewer as its earlier finding, without one.
cmd_ids() {
  local prefix="$1" out="$2"
  case "$prefix" in ""|*[!A-Z]*) die 2 "prefix must be capital letters: $prefix" ;; esac
  [ "$out" = invalid ] && return 0
  [ -f "$out" ] || die 2 "no such output: $out"
  jq -r --arg p "$prefix" '.blocking_findings | to_entries[] | "\($p)\(.key + 1)\t\(.value.priority)\t\(.value.title)"' "$out"
}

# The obligations step 2 hands to step 7, from every step-2 output that passed check.
cmd_obligations() {
  local f into=plain obl='[]' car='[]' set='[]' des='[]' to=""
  local -a plain=() carried=() settled=() design=()
  while [ $# -gt 0 ]; do
    f="$1"; shift
    case "$f" in
      --carry) into=carried; continue ;;
      --settled) into=settled; continue ;;
      --design) into=design; continue ;;
      --out) [ $# -ge 1 ] || die 2 "--out needs a file"
             to="$(abs "$1")"; shift; outside_repo "$to"; continue ;;
    esac
    [ -f "$f" ] || die 2 "no such output: $f"
    case "$into" in plain) plain+=("$f") ;; carried) carried+=("$f") ;; settled) settled+=("$f") ;; design) design+=("$f") ;; esac
  done
  if [ ${#settled[@]} -eq 0 ]; then
    for f in "${plain[@]}" "${carried[@]}"; do
      case "$(basename "$f")" in plan-c*) [ ! -e "$(dirname "$f")/plan-settled.json" ] || die 2 "give --settled $(dirname "$f")/plan-settled.json too: what was settled is an obligation" ;; esac
    done
    # settle not run, or stopped: after a `continue` of decide, the second cycle leaves nothing unresolved
    for f in "${plain[@]}" "${carried[@]}"; do
      case "$(basename "$f")" in plan-c2-*) ;; *) continue ;; esac
      ! jq -e 'any(.resolutions[]?; .status == "unresolved")' "$f" > /dev/null 2>&1 \
        || die 2 "$f leaves a point unresolved: run review.sh settle, then give its plan-settled.json with --settled"
    done
  fi
  [ ${#plain[@]} -eq 0 ] || obl="$(jq -s '[.[].verification_obligations[]]' "${plain[@]}")"
  # ADR-ORG-012: a new P1 of the plan review's second cycle, neither a regression nor
  # escalated, carried to step 7 as an obligation; its criterion is its recommendation
  [ ${#carried[@]} -eq 0 ] || car="$(jq -s '[.[].blocking_findings[]
      | select(.priority == "P1" and (.regression | not) and .escalation == null)
      | {title, detail, location, basis, priority, criterion: .recommendation, origin: "plan-c2"}]' "${carried[@]}")"
  # issue #11: the checks of the design records the issue implements, from design-checks.sh; issue #25: what
  # `settle` left to the diff review
  local whole='add | if all(.[]; (.title | type) == "string" and (.criterion | type) == "string" and (.origin | type) == "string")
        then . else error("incomplete") end'
  [ ${#design[@]} -eq 0 ] || des="$(jq -es "$whole" "${design[@]}" 2>/dev/null)" || die 2 "not the output of design-checks.sh: ${design[*]}"
  [ ${#settled[@]} -eq 0 ] || set="$(jq -es "$whole" "${settled[@]}" 2>/dev/null)" || die 2 "not what settle wrote: ${settled[*]}"
  obl="$(jq -n --argjson a "$obl" --argjson b "$car" --argjson s "$set" --argjson c "$des" '$a + $b + $s + $c | to_entries | map({id: "O\(.key + 1)"} + .value)')"
  if [ -z "$to" ]; then printf '%s\n' "$obl"; return; fi
  printf '%s\n' "$obl" > "$to" || die 2 "cannot write $to"
  echo "obligations: $(jq length <<< "$obl") in $to"
}

# The obligations a reviewer did not resolve at the diff review's first cycle, which its
# second cycle is asked again; one it resolved then is not asked again, and a revision that
# breaks it is a regression (ADR-ORG-011). An invalid output resolved nothing.
cmd_pending() {
  local obl="$1" out="$2" resolved='[]'
  [ -f "$obl" ] || die 2 "no such obligations file: $obl"
  if [ "$out" != invalid ]; then
    [ -f "$out" ] || die 2 "no such output: $out"
    resolved="$(jq -c '[.resolutions[] | select(.status == "resolved") | .finding_id]' "$out")"
  fi
  jq -r --argjson done "$resolved" '.[] | select(.id as $i | $done | index($i) | not)
    | "\(.id)\t\(.priority)\t\(.title)"' "$obl"
}

# What the run was given of the technologies it writes (atseandco/agent-delivery#82, ADR-ORG-021). Both reviewers get it, and what is required comes
# from the state of the run (technology.sh), never from a scratch file: an input that a script builds has it composed again here, and one that is
# built by hand is refused without it, when it is marked and before any reviewer runs. The inputs of the other skills are not concerned.
TECHNOLOGY_INPUT='^(plan-c[0-9]+|diff[0-9]?-c[0-9]+|plan-targeted)-(claude|codex)\.in$'
read_guidance() { # <directory of the run> -> GUIDANCE, the file of that text, or empty
  local rc=0; GUIDANCE=""
  (cd "$REPO" && bash "$HERE/technology.sh" reviewers "$1") > /dev/null || rc=$?
  case "$rc" in 0) [ ! -s "$1/technology-reviewers.md" ] || GUIDANCE="$1/technology-reviewers.md" ;; 1) ;; *) die 2 "the text of the technologies could not be composed, and no input is built without it" ;; esac
}

# Read markers (ADR-ORG-013): the reviewer subagent reads its input from a file, and nothing
# but these markers shows that it read all of it. A marker is a line of its own, random,
# that only reading the file gives: one after every MARK_EVERY lines, one after the last.
MARK_EVERY=200
MARKER_RE='read-marker-[0-9]{10}'
cmd_mark() {
  local input="$1" markers="$1.markers" lines count i m tmp mtmp
  outside_repo "$input"
  [ -f "$input" ] || die 2 "no such input: $input"
  [ -e "$markers" ] && die 2 "already marked, not marked again: $markers exists"
  grep -qxE -e "$MARKER_RE" -- "$input" && die 2 "already marked, not marked again: $input holds read markers"
  if [[ "$(basename "$input")" =~ $TECHNOLOGY_INPUT ]]; then
    (cd "$REPO" && bash "$HERE/technology.sh" holds "$input") || die 2 "not marked: what both reviewers must get of the technologies of this change is not verified in $input"
  fi
  lines="$(awk 'END { print NR }' "$input")"
  count=$(( lines / MARK_EVERY + 1 ))
  mtmp="$(mktemp)"; tmp="$(mktemp)"
  i=0
  while [ "$i" -lt "$count" ]; do
    m="read-marker-$(od -An -N8 -tu8 /dev/urandom | tr -dc '0-9' | tail -c 10)"
    [ "${#m}" -eq 22 ] || continue
    grep -qxF -e "$m" -- "$mtmp" "$input" && continue
    printf '%s\n' "$m" >> "$mtmp"; i=$((i + 1))
  done
  if ! awk -v every="$MARK_EVERY" -v mfile="$mtmp" '
        BEGIN { while ((getline m < mfile) > 0) mk[++n] = m }
        { print; if (NR % every == 0) print mk[++k] }
        END { print mk[++k]; if (k != n) exit 1 }' "$input" > "$tmp"; then
    rm -f "$tmp" "$mtmp"; die 2 "cannot mark $input"
  fi
  mv "$tmp" "$input"; mv "$mtmp" "$markers"
  echo "mark: $count read marker(s) in $input, listed in $markers"
}

# The identifiers file of one reviewer for one cycle, written by the tooling rather than by
# the agent, which left it empty at the diff review's first cycle (issue #445): the
# obligations it has not resolved, then its own earlier blocking findings.
cmd_idsfile() {
  local ids="$1" prefix="$2" obl="" prev="" tmp
  shift 2
  case "$prefix" in ""|*[!A-Z]*) die 2 "prefix must be capital letters: $prefix" ;; esac
  while [ $# -gt 0 ]; do
    case "$1" in
      --obligations) [ $# -ge 2 ] || die 2 "--obligations needs a file"; obl="$2"; shift 2 ;;
      --previous)    [ $# -ge 2 ] || die 2 "--previous needs a file or invalid"; prev="$2"; shift 2 ;;
      *) die 2 "unknown option: $1" ;;
    esac
  done
  outside_repo "$ids"
  [ -e "$ids" ] && die 2 "$ids exists, not overwritten"
  [ -z "$obl" ] || [ -f "$obl" ] || die 2 "no such obligations file: $obl"
  [ -z "$prev" ] || [ "$prev" = invalid ] || [ -f "$prev" ] || die 2 "no such output: $prev"
  tmp="$(mktemp)"
  if [ -n "$obl" ] && ! cmd_pending "$obl" "${prev:-invalid}" >> "$tmp"; then
    rm -f "$tmp"; die 2 "cannot read the obligations in $obl"
  fi
  if [ -n "$prev" ] && ! cmd_ids "$prefix" "$prev" >> "$tmp"; then
    rm -f "$tmp"; die 2 "cannot read the blocking findings in $prev"
  fi
  mv "$tmp" "$ids"
  echo "idsfile: $(grep -c . "$ids") identifier(s) in $ids"
}

# A finding identifier in the plan leads a reviewer to answer it in its resolutions, although
# its input did not list it for that reviewer, and check refuses the output (issue #422). What
# the author changed for each finding goes only in that reviewer's own section of its input.
FINDING_ID='[CXO][0-9]+'
cmd_noids() {
  local f found=0 ids lines
  for f in "$@"; do [ -f "$f" ] || die 2 "no such file: $f"; done
  for f in "$@"; do
    ids="$(grep -owE -e "$FINDING_ID" -- "$f" | sort -uV | paste -sd, -)" || true
    if [ -n "$ids" ]; then
      lines="$(grep -nwE -e "$FINDING_ID" -- "$f" | cut -d: -f1 | paste -sd, -)" || true
      echo "noids: finding identifier(s) $ids at line(s) $lines of $f"
      found=1
    else
      echo "noids: clean ($f)"
    fi
  done
  [ "$found" -eq 0 ] && return 0
  echo "noids: rebuild it without them; what was changed for a finding goes only in its reviewer's own section"
  return 10
}

# The decision of a cycle (ADR-ORG-010, rules 3 to 8), on outputs that passed check; an
# output that did not is given as "invalid" and counts as one blocking finding. An
# obligation outside step 2 counts as a blocking P1 that is not a regression.
cmd_decide() {
  local step="$1" cycle="$2" f all n stop="" draft="" revise="" settle="" obl=0 ids pri
  local usage="usage: decide <plan|diff|breakdown> <1|2> <claude.json|invalid> <codex.json|invalid> [<claude.ids> <codex.ids>]"
  case "$step" in plan|diff|breakdown) ;; *) die 2 "$usage" ;; esac
  case "$cycle" in 1|2) ;; *) die 2 "a step has two cycles at most (ADR-ORG-010): $cycle" ;; esac
  case $# in 4|6) ;; *) die 2 "$usage" ;; esac
  local -a idsf=("" "")
  if [ $# -eq 6 ]; then
    for f in "$5" "$6"; do [ -f "$f" ] || die 2 "no such identifiers file: $f"; done
    idsf=("$5" "$6")
  fi
  [ "$cycle" != 2 ] || check_same "$4"
  all='[]'
  for n in claude codex; do
    f="$3"; shift
    if [ "$n" = claude ]; then ids="${idsf[0]}"; else ids="${idsf[1]}"; fi
    # each identifier the cycle listed, with its priority when the file gives one
    pri='{}'
    [ -z "$ids" ] || pri="$(jq -Rn '[inputs | split("\t") | select(length >= 2)
        | if (.[1] | test("^P[01]$")) then {(.[0]): {priority: .[1], title: (.[2:] | join("\t"))}}
          else {(.[0]): {priority: null, title: (.[1:] | join("\t"))}} end] | add // {}' < "$ids")"
    if [ "$f" = invalid ]; then
      all="$(jq -c --arg n "$n" '. + [{who: $n, kind: "invalid", title: "(check exit 5)"}]' <<< "$all")"
      continue
    fi
    [ -f "$f" ] || die 2 "no such output: $f"
    all="$(jq -c --arg n "$n" --arg step "$step" --slurpfile o "$f" '. +
      [$o[0].blocking_findings[] | {who: $n, kind: "blocking", priority, regression, title,
         escalation: (.escalation // null)}] +
      [$o[0].verification_obligations[] | if $step == "plan"
         then {who: $n, kind: "obligation", priority, title}
         else {who: $n, kind: "blocking", priority, regression: false, title} end] +
      [$o[0].resolutions[] | select(.status == "unresolved") | .finding_id as $id
         | {who: $n, kind: "unresolved", priority: ($pri[$id].priority // null),
            title: ([$id, ($pri[$id].title // empty)] | join(" "))}]' --argjson pri "$pri" <<< "$all")"
  done
  obl="$(jq '[.[] | select(.kind == "obligation")] | length' <<< "$all")"
  local carried=""
  # ADR-ORG-012: an escalated finding stops the plan and the diff at either cycle, since no
  # revision answers it
  if [ "$step" != breakdown ]; then
    stop="$(jq -r '.[] | select(.kind == "blocking" and .escalation != null)
      | "\(.who): escalated \(.escalation) \(.priority) \(.title)"' <<< "$all")"
  fi
  if [ "$cycle" = 1 ]; then
    revise="$(jq -r '.[] | select(.kind != "obligation") | "\(.who): \(.kind) \(.priority // "") \(.title)"' <<< "$all")"
  else
    # ADR-ORG-011: at the diff review, a P1 left open (new, earlier or an obligation) goes
    # to a draft; a P0, a regression, an invalid output, or an unresolved identifier whose
    # priority is not given as P1 stops. The plan and the breakdown keep ADR-ORG-010.
    # ADR-ORG-012: at the plan review, a new P1 that is neither a regression nor escalated
    # is carried to step 7 as an obligation; the breakdown keeps ADR-ORG-010.
    stop="$stop${stop:+$'\n'}$(jq -r --arg step "$step" '.[] | select(.kind == "invalid"
        or (.kind == "unresolved" and ($step != "diff" or .priority != "P1"))
        or (.kind == "blocking" and (.priority == "P0" or .regression or $step == "breakdown")))
      | "\(.who): \(.kind) \(.priority // "") \(.title)"' <<< "$all")"
    draft="$(jq -r --arg step "$step" '.[] | select($step == "diff" and .priority == "P1"
        and ((.kind == "blocking" and (.regression | not) and .escalation == null) or .kind == "unresolved"))
      | "\(.who): \(if .kind == "unresolved" then "unresolved P1" else "open P1" end) \(.title)"' <<< "$all")"
    carried="$(jq -r --arg step "$step" '.[] | select($step == "plan" and .kind == "blocking"
        and .priority == "P1" and (.regression | not) and .escalation == null)
      | "\(.who): P1 \(.title)"' <<< "$all")"
  fi
  stop="$(sed '/^$/d' <<< "$stop")"
  # ADR-ORG-017 section 4 (issue #25): at the plan review's second cycle, earlier P1s left unresolved by
  # their own reviewer, and nothing else that stops, are settled. The diff and the breakdown keep their rules.
  if [ "$step" = plan ] && [ "$cycle" = 2 ] && [ -n "$stop" ] && ! grep -qvE '^(claude|codex): unresolved P1 ' <<< "$stop"; then
    settle="$stop"; stop=""
  fi
  if [ -n "$stop" ]; then echo "decide: stop"; printf '%s\n' "$stop" | sed 's/  */ /g; s/^/reason: /'
  elif [ -n "$revise" ]; then echo "decide: revise"; printf '%s\n' "$revise" | sed 's/  */ /g; s/^/reason: /'
  elif [ -n "$draft" ]; then echo "decide: draft"; printf '%s\n' "$draft" | sed 's/^/reason: /'
  else
       if [ -n "$settle" ]; then echo "decide: settle"; printf '%s\n' "$settle" | sed 's/  */ /g; s/^/open: /'; else echo "decide: continue"; fi
       [ -z "$carried" ] || printf '%s\n' "$carried" | sed 's/^/carried: /'
       obl=$((obl + $(grep -c . <<< "$carried" || true))); fi
  echo "obligations: $obl"
}

# An earlier P1 left open at the plan review (ADR-ORG-017 section 4, issue #25). Everything is read from the
# files of the two cycles in <dir>, under their usual names, so that the points, their criteria and what may
# be asked come from the reviewers' outputs and never from the author, whose words are in <points.json>.
plan_file() { printf '%s/plan-%s-%s' "$D" "$1" "$2"; }   # <c1|c2|targeted> <claude|codex>

# Sets OPEN: the open points as an array of {id, who, title, detail, criterion, missing} and the author's words
read_open() { # <dir> <points.json>
  local r p said ids bad
  D="$1"; POINTS="$2"; OPEN='[]'
  outside_repo "$D"
  for r in claude codex; do
    for p in c2.json c2.ids; do
      [ -f "$(plan_file "${p%.*}" "$r").${p#*.}" ] || die 2 "no such file: $(plan_file "${p%.*}" "$r").${p#*.}"
    done
  done
  said="$(cmd_decide plan 2 "$(plan_file c2 claude).json" "$(plan_file c2 codex).json" "$(plan_file c2 claude).ids" "$(plan_file c2 codex).ids")" || die 2 "cannot read the decision of the second cycle"
  [ "${said%%$'\n'*}" = "decide: settle" ] || die 2 "nothing to settle: ${said%%$'\n'*}"
  for r in claude codex; do
    # a first cycle refused twice, or missing, matters only to the reviewer whose own point is open
    jq -e 'any(.resolutions[]; .status == "unresolved")' "$(plan_file c2 "$r").json" > /dev/null || continue
    [ -f "$(plan_file c1 "$r").json" ] || die 2 "no such file: $(plan_file c1 "$r").json"
    if [ "$r" = claude ]; then p=C; else p=X; fi
    OPEN="$(jq -c --arg r "$r" --arg p "$p" --slurpfile a "$(plan_file c1 "$r").json" --slurpfile b "$(plan_file c2 "$r").json" '. +
      [ $b[0].resolutions[] | select(.status == "unresolved") | . as $o
        | ($o.finding_id | capture("^" + $p + "(?<n>[1-9][0-9]*)$").n | tonumber) as $n
        | $a[0].blocking_findings[$n - 1] | if .priority == "P1" then . else error("not a P1") end
        | {id: $o.finding_id, who: $r, title, detail, location, basis, priority, criterion: .recommendation, missing: $o.evidence} ]' <<< "$OPEN" 2>/dev/null)" \
      || die 2 "the open points of $r are not among the P1s of $(plan_file c1 "$r").json"
  done
  jq -e 'type == "array" and all(.[]; type == "object")' "$POINTS" > /dev/null 2>&1 || die 2 "not an array of points: $POINTS"
  bad="$(jq -r --argjson open "$OPEN" 'def text: type == "string" and test("[^[:space:]]");
    ([$open[].id]) as $ids | ([.[].id]) as $got
    | ($ids - $got | map("\(.) has no choice")), ($got - $ids | map("\(.) is not an open point")),
      ($got | group_by(.) | map(select(length > 1) | "\(.[0]) has more than one choice")),
      [.[] | if .choice == "revise" then (select(.change | text | not) | "\(.id) is revised, without its change")
             elif .choice == "dispute" then (select(.evidence | text | not) | "\(.id) is disputed, without its evidence")
             else "\(.id): choice is revise or dispute" end] | .[]' "$POINTS")" || die 2 "unreadable points: $POINTS"
  [ -z "$bad" ] || die 2 "$POINTS: $(paste -sd';' <<< "$bad")"
  OPEN="$(jq -c --slurpfile w "$POINTS" 'map(. as $o | . + {author: ($w[0][] | select(.id == $o.id))})' <<< "$OPEN")"
}
revised() { jq -c --arg r "$1" '[.[] | select(.who == $r and .author.choice == "revise")]' <<< "$OPEN"; }

cmd_targeted() { # <dir> <claude|codex> <issue file> <plan file> <points.json>
  local r="$2" issue="$3" plan="$4" call mine asked other next rc=0 f
  case "$r" in claude|codex) ;; *) die 2 "the reviewer is claude or codex: $r" ;; esac
  for f in "$issue" "$plan" "$5"; do [ -f "$f" ] || die 2 "no such file: $f"; done
  read_open "$1" "$5"
  call="$(plan_file targeted "$r")"
  for f in "$call".*; do [ ! -e "$f" ] || die 12 "the targeted check of $r was built already, and each reviewer has one: $f"; done
  mine="$(revised "$r")"
  [ "$(jq length <<< "$mine")" -gt 0 ] || die 2 "no open point of $r that the author revised the plan for: there is no targeted check"
  cmd_noids "$plan" || return $?
  asked="$(jq -r '.[].id' <<< "$mine")"
  other="$(jq -r '.[].author.change' <<< "$mine" | { grep -owE -e "$FINDING_ID" || true; } | { grep -vxF -e "$asked" || true; } | sort -u | paste -sd, -)"
  [ -z "$other" ] || { echo "targeted: what changed names $other, which this input does not ask: say it without the identifier"; return 10; }
  read_guidance "$(dirname "$call")"
  next="$call.in"
  { printf '%s\n' "Review the revised plan below against the issue, for the points listed after it and nothing else: a targeted check." "" \
      "This is neither the first nor the second cycle of the plan review, but the one targeted check that follows them (ADR-ORG-017 section 4). In \`resolutions\`, answer each identifier listed after the plan exactly once, and no other: resolved when the revised plan meets its criterion, unresolved otherwise, with the evidence. Do not review the rest of the plan again. A defect that the revision introduced is a regression. Another material defect that you meet while checking these points is reported with its priority, and is not a regression." \
      "" "# The issue" ""
    cat "$issue"; printf '\n# The revised plan\n\n'; cat "$plan"
    if [ -n "$GUIDANCE" ]; then echo; cat "$GUIDANCE"; fi
    printf '\n# The points to check\n'
    jq -r '.[] | "\n## \(.id) (\(.priority)): \(.title)\n\nYour finding, in the first cycle:\n\(.detail)\n\nIts criterion:\n\(.criterion)\n\nYour evidence in the second cycle, on the plan before this revision:\n\(.missing)\n\nWhat the author changed since:\n\(.author.change)"' <<< "$mine"
  } > "$next"
  cmd_scan "$next" || { rc=$?; rm -f -- "$next"; return "$rc"; }
  (cmd_mark "$next") > /dev/null || { rc=$?; rm -f -- "$next" "$next.markers"; return "$rc"; }
  jq -r '.[] | "\(.id)\t\(.priority)\t\(.title)"' <<< "$mine" > "$call.ids"
  echo "targeted: $(paste -sd, - <<< "$asked") for $r, in $next, scanned and marked"
}

# Why a disagreement is not carried, one reason per line; nothing when the author's answers make the choice
# local and reversible. A script reads the answers, no model does: a missing one, or a doubt, holds the point.
not_local() { # <point>
  local files f why=""
  jq -r '.author | def text: type == "string" and test("[^[:space:]]"); def line: gsub("[[:space:]]+"; " ");
    (if (.files | type) == "array" and (.files | length) > 0 and all(.files[]; text) then empty else "no answer to files" end),
    (if (.revert_is_enough | type) != "boolean" then "no answer to revert_is_enough" elif (.revert_because | text | not) then "no answer to revert_because"
     elif .revert_is_enough then empty else "reverting the commit is not enough: \(.revert_because | line)" end),
    (if (.reused_elsewhere | type) != "boolean" then "no answer to reused_elsewhere" elif (.reuse_because | text | not) then "no answer to reuse_because"
     elif .reused_elsewhere then "the choice is reused elsewhere: \(.reuse_because | line)" else empty end),
    (if .reviewer_says | text then empty else "no answer to reviewer_says" end), (if .author_says | text then empty else "no answer to author_says" end)' <<< "$1" || return 1
  files="$(jq -r '.author.files | select(type == "array") | .[] | strings' <<< "$1")" || return 1
  [ -n "$files" ] || return 0
  while IFS= read -r f; do
    case "/$f/" in /[[:space:]]*|*[[:space:]]/|*//*|*/./*|*/../*|*[*?{}\\]*) echo "files: not the plain path of a file from the root: $f"; continue ;; esac
    [ ! -d "$REPO/$f" ] || echo "files: a directory, not a file: $f"
  done <<< "$files"
  why="$(cd "$REPO" && bash "$HERE/protected-paths.sh" - <<< "$files")" || return 1
  [ -z "$why" ] || echo "protected by the profile: $(paste -sd' ' <<< "$why")"
}

cmd_settle() { # <dir> <points.json>
  local r call mine out log rc stop="" lines="" left='[]' p why id into
  [ -f "$2" ] || die 2 "no such file: $2"
  read_open "$1" "$2"
  into="$D/plan-settled.json"; rm -f -- "$into"
  local unresolved='[]'
  for r in claude codex; do
    call="$(plan_file targeted "$r")"; mine="$(revised "$r")"; out="$call.json"
    if [ ! -e "$call.ids" ]; then
      [ "$mine" = '[]' ] || die 2 "the targeted check of $r is not made: review.sh targeted"
      continue
    fi
    [ "$(cut -f1 "$call.ids")" = "$(jq -r '.[].id' <<< "$mine")" ] || die 2 "the choices changed since the targeted check of $r, which asked $(cut -f1 "$call.ids" | paste -sd, -)"
    [ -e "$out" ] || die 2 "the targeted check of $r has no output: $out"
    rc=0; log="$(check_output "$out" "$call.ids" "$call.in.markers" 2>&1)" || rc=$?
    case "$rc" in
      0) ;;
      5) [ -e "$call.refused.json" ] || { printf '%s\n' "$log"; echo "settle: the targeted output of $r is refused, asked for once more through: review.sh repeat $call"; return 5; }
         stop="$stop$r: invalid (check exit 5, twice)"$'\n'; continue ;;
      *) printf '%s\n' "$log"; return "$rc" ;;
    esac
    stop="$stop$(jq -r --arg r "$r" '.blocking_findings[] | select(.priority != "P1" or .regression or .escalation != null)
      | "\($r): \(if .escalation != null then "escalated \(.escalation)" elif .regression then "regression" else "blocking" end) \(.priority) \(.title)"' "$out")"$'\n'
    lines="$lines$(jq -r --arg r "$r" '(.resolutions[] | select(.status == "resolved") | "closed: \($r): \(.finding_id)"),
      (.blocking_findings[] | select(.priority == "P1" and (.regression | not) and .escalation == null) | "carried: \($r): P1 \(.title)"),
      (.verification_obligations[] | "carried: \($r): obligation \(.title)")' "$out")"$'\n'
    # as at the second cycle (ADR-ORG-012), with an origin of their own
    left="$(jq -c --slurpfile o "$out" '. + [$o[0].verification_obligations[] | . + {origin: "plan-targeted"}] + [$o[0].blocking_findings[]
      | select(.priority == "P1" and (.regression | not) and .escalation == null)
      | {title, detail, location, basis, priority, criterion: .recommendation, origin: "plan-targeted"}]' <<< "$left")"
    unresolved="$(jq -c --slurpfile o "$out" '. + [$o[0].resolutions[] | select(.status == "unresolved") | .finding_id]' <<< "$unresolved")"
  done
  while IFS= read -r p; do
    [ -n "$p" ] || continue
    id="$(jq -r '"\(.who): \(.id) \(.title)"' <<< "$p")"
    why="$(not_local "$p")" || die 2 "cannot tell whether the choice of $id touches a protected path"
    if [ -n "$why" ]; then lines="${lines}held: $id: $(paste -sd'|' <<< "$why" | sed 's/|/; /g')"$'\n'; stop="$stop$id: a disagreement that is not local and reversible"$'\n'; continue; fi
    lines="${lines}disagreement: $id"$'\n'"$(jq -r 'def line: gsub("[[:space:]]+"; " ");
      "pull request: Disagreement carried (ADR-ORG-017 §4): \(.title | line). The reviewer: \(.author.reviewer_says | line) The author: \(.author.author_says | line) Step 7: <what it found>."' <<< "$p")"$'\n'
    left="$(jq -c --argjson p "$p" '. + [$p | {title, detail, location, basis, priority, criterion, origin: "disagreement at the plan review: \(.title)"}]' <<< "$left")"
  done < <(jq -c --argjson u "$unresolved" '.[] | select(.author.choice == "dispute" or (.id as $i | $u | index($i)))' <<< "$OPEN")
  stop="$(sed '/^$/d' <<< "$stop")"
  if [ -n "$stop" ]; then echo "settle: stop"; sed 's/^/reason: /' <<< "$stop"; else echo "settle: continue"; printf '%s\n' "$left" > "$into" || die 2 "cannot write $into"; fi
  sed '/^$/d' <<< "$lines"
  [ -n "$stop" ] || echo "obligations: $(jq length <<< "$left") left to the diff review, in $into"
}

# Which authentication the run uses. `codex login status` prints the active mode
# (Codex docs, developer commands); it is reduced to a label so that no part of a
# credential reaches the record. Environment variables are reported by name only.
auth_record() {
  local status rc label v names=""
  status="$(codex login status 2>&1)" && rc=0 || rc=$?
  if   grep -qi 'not logged in' <<< "$status"; then label="not logged in"
  elif grep -qi 'chatgpt'       <<< "$status"; then label="ChatGPT login"
  elif grep -qi 'api key'       <<< "$status"; then label="API key"
  elif grep -qi 'access token'  <<< "$status"; then label="access token"
  else label="unrecognised"; fi
  for v in OPENAI_API_KEY CODEX_API_KEY CODEX_ACCESS_TOKEN; do
    [ -n "${!v:-}" ] && names="$names $v"
  done
  echo "auth: login status '$label' (exit $rc); CODEX_HOME=${CODEX_HOME:-default ~/.codex}; credential variables set:${names:- none}"
}

# The second reviewer reads the repository through a copy, never the repository itself
# (issue #192). Codex's legacy read-only sandbox reads the whole file system, so the copy
# alone would leave the git-ignored files readable by absolute path: the run also selects a
# permission profile that extends :read-only and denies every path reaching the repository.
# Permission profiles are dropped when --sandbox or sandbox_mode is given (Codex docs,
# Permissions), so the call passes neither.
PROFILE="fix-issue-review"
COPY=""; LIST=""
cleanup_copy() { rm -rf -- ${COPY:+"$COPY"} ${LIST:+"$LIST"}; COPY=""; LIST=""; }

# The review lock of the run guards (hooks/run-guards.sh, issue #9): while this file exists and
# this process runs, the hook refuses edits in the work tree. It holds the pid, then the process's
# start time, so that a pid taken again by another process is not this review. It is removed on
# every exit; one left by a killed process ends with that process.
LOCK=""
release_lock() { rm -f -- ${LOCK:+"$LOCK"}; LOCK=""; }
on_exit() { cleanup_copy; release_lock; }
take_lock() {
  local dir="${RUN_LOG_DIR:-$REPO/.claude/logs/runs}/reviews"
  mkdir -p "$dir" || die 2 "cannot create the review lock directory $dir"
  LOCK="$dir/codex.$$"
  trap on_exit EXIT
  { echo "$$"; ps -o lstart= -p "$$" 2>/dev/null | tr -s '[:space:]' ' ' | sed 's/^ //; s/ $//'; } > "$LOCK" \
    || die 2 "cannot write the review lock $LOCK"
  echo "lock: review lock taken ($(basename "$LOCK"))"
}

unescape() { printf '%b' "${1//\\/\\0}"; }            # mountinfo octal escapes (\040)
under() { [ "$2" = / ] || [ "$1" = "$2" ] || case "$1" in "$2"/*) true ;; *) false ;; esac; }
strip() { if [ "$2" = / ]; then [ "$1" = / ] || printf '%s' "$1"; else printf '%s' "${1#"$2"}"; fi; }
pjoin() { local p; if [ "$1" = / ]; then p="$2"; else p="$1$2"; fi; printf '%s\n' "${p:-/}"; }

# The directories to deny: this worktree, every other worktree of the same repository (a
# run from a linked worktree must not reach the main checkout's ignored files), and the
# common git directory when it lies outside them all. It runs on the left of `|| die`,
# where bash turns set -e off: each git output is captured on its own and checked, so that
# a failing git call stops the run instead of shortening the list.
repo_roots() {
  local worktrees roots common r inside_one=0
  worktrees="$(git -C "$REPO" worktree list --porcelain)" || return 1
  roots="$( { printf '%s\n' "$REPO"; sed -n 's/^worktree //p' <<< "$worktrees"; } | sort -u)" || return 1
  common="$(git -C "$REPO" rev-parse --path-format=absolute --git-common-dir)" || return 1
  [ -n "$common" ] || return 1
  common="$(realpath -m -- "$common")" || return 1
  while IFS= read -r r; do under "$common" "$r" && inside_one=1; done <<< "$roots"
  printf '%s\n' "$roots"
  [ "$inside_one" -eq 1 ] || printf '%s\n' "$common"
}

# Every path that reaches a directory in this mount namespace, from /proc/self/mountinfo
# (id parent major:minor root mount-point ...). A mount of the directory's file system
# reaches it when its root is an ancestor of the directory's path in that file system (on
# WSL2, / and /mnt/wslg/distro); a mount whose root lies inside the directory shows part of
# it, and is denied whole.
mount_paths() {
  local target="$1" id parent dev root mp rest best_mp="" best_dev="" best_root="" inside
  while read -r id parent dev root mp rest; do
    mp="$(unescape "$mp")"
    if under "$target" "$mp" && [ "${#mp}" -ge "${#best_mp}" ]; then
      best_mp="$mp"; best_dev="$dev"; best_root="$(unescape "$root")"
    fi
  done < /proc/self/mountinfo
  [ -n "$best_dev" ] || die 2 "no mount found for $target in /proc/self/mountinfo"
  inside="$(pjoin "$best_root" "$(strip "$target" "$best_mp")")"
  while read -r id parent dev root mp rest; do
    [ "$dev" = "$best_dev" ] || continue
    root="$(unescape "$root")"; mp="$(unescape "$mp")"
    if under "$inside" "$root"; then pjoin "$mp" "$(strip "$inside" "$root")"
    elif under "$root" "$inside"; then printf '%s\n' "$mp"
    fi
  done < /proc/self/mountinfo
}

# The mounts among some paths whose folder was deleted since: "<mount point><tab><folder>" (issue #23).
# A container that mounted a folder of the work tree leaves one behind when a command deletes that
# folder. The mount point still answers [ -e ]; mountinfo alone tells, by "//deleted" after the root.
# Codex's sandbox cannot mount over it (bwrap: No such file or directory), while a path that merely does
# not exist, as a worktree whose directory is gone, does not stop it.
dead_mounts() { # <paths, one per line>
  local id parent dev root mp rest
  while read -r id parent dev root mp rest; do
    root="$(unescape "$root")"; mp="$(unescape "$mp")"
    [[ "$root" == *//deleted ]] && grep -qxF -e "$mp" <<< "$1" || continue
    root="${root%//deleted}"; printf '%s\t%s\n' "$mp" "${root/#"$REPO"\//./}"
  done < /proc/self/mountinfo
}

repo_paths() {
  local r
  repo_roots | while IFS= read -r r; do mount_paths "$r"; done | sort -u
}

# The copy: every file git does not ignore (tracked and untracked, deleted ones skipped),
# archived without recursion so that a listed directory brings nothing it holds, and with
# symlinks kept as links. It lives in its own mktemp -d, outside the repository and the
# scratch directory, and is removed on every exit.
make_copy() {
  local scratch="$1"
  COPY="$(mktemp -d "${TMPDIR:-/tmp}/fix-issue-review.XXXXXXXX")"; LIST="$(mktemp)"
  trap on_exit EXIT
  outside_repo "$COPY"
  case "$COPY/" in "$scratch"/*) die 2 "refused, copy inside the scratch directory: $COPY" ;; esac
  # One listing, checked and then archived as it is.
  (cd "$REPO" && git ls-files -z --cached --others --exclude-standard --deduplicate \
    | while IFS= read -r -d '' f; do
        if [ -e "$f" ] || [ -L "$f" ]; then printf '%s\0' "$f"; fi
      done) > "$LIST"
  # A .codex/ in the copy is project config to Codex: a sandbox_mode there drops the profile.
  if grep -qzE '(^|/)\.codex(/|$)' "$LIST"; then
    die 2 "refused, the copy would hold a .codex/ entry, which Codex loads as project config"
  fi
  (cd "$REPO" && tar --null --no-recursion -T "$LIST" -cf -) | tar -xf - -C "$COPY"
  echo "copy: $(tr -cd '\0' < "$LIST" | wc -c) files (tracked and untracked, not ignored) in $COPY"
}

# One line per Codex call for the run record (#371): when, which step and cycle the prefix
# names (<step>-c<n>-codex), the exit code and the tokens Codex reported. A failure to log
# never changes the review's result. <prefix>.call.json keeps the same line for the caller.
# model and effort are what Codex printed, null when it did not; model_asked is the level's. blocking counts the
# findings of an output that has any, whether check accepts it or not. input and input_rule say what a second cycle of the diff review
# was given (second-input.sh); null for any other call.
# readings <log>: what the reviewer opened, counted from the log of its call (atseandco/agent-delivery#74): {commands, bytes, largest}, bytes being
# the size of what its commands returned and largest the five that returned most, {bytes, command}, the command on one line and cut at 160
# characters. Read from the format that Codex CLI 0.180.0 prints: a line "exec", the command, which ends with " in <directory>", a line
# " succeeded in <time>:" or " exited <code> in <time>:", then what it returned, up to the next "exec", "codex", "thinking" or "tokens used".
# A block of another shape is not counted, so the lines of the input do not pass for commands. An indication, not an account: a returned
# line that is one of those words ends the count of its command. null when there is no log.
readings() {
  [ -f "$1" ] || { echo null; return; }
  LC_ALL=C awk '
    function flush() { if (state == 2) printf "%d\t%s\n", bytes, substr(cmd, 1, 160); state = 0 }
    $0 == "exec" { flush(); state = 1; cmd = ""; last = ""; n = 0; next }
    state == 1 {
      if ($0 ~ /^ (succeeded|exited -?[0-9]+) in [0-9.]+m?s:$/) {
        if (last ~ / in \/[^ ]*$/) { sub(/ in \/[^ ]*$/, "", cmd); gsub(/\t/, " ", cmd); bytes = 0; state = 2 } else state = 0
        next }
      if (++n > 400) { state = 0; next }
      cmd = (cmd == "" ? $0 : cmd " " $0); last = $0; next }
    state == 2 { if ($0 == "codex" || $0 == "thinking" || $0 == "tokens used") { flush(); next } bytes += length($0) + 1 }
    END { flush() }' "$1" \
    | jq -Rsc 'split("\n") | map(select(. != "") | split("\t") | {bytes: (.[0] | tonumber), command: (.[1:] | join(" "))})
        | {commands: length, bytes: (map(.bytes) | add // 0), largest: (sort_by(-.bytes) | .[:5])}' 2> /dev/null || echo null
}

log_call() { # prefix rc seconds output
  local base step="" cycle="null" tokens="null" t line model effort blocking="null" quota="${QUOTA:-null}"
  jq -e . <<< "$quota" > /dev/null 2>&1 || quota=null
  base="$(basename "$1")"
  if [[ "$base" =~ ^(.+)-c([0-9]+)-codex$ ]]; then step="${BASH_REMATCH[1]}"; cycle="${BASH_REMATCH[2]}"
  elif [ "$base" = plan-targeted-codex ]; then step="plan-targeted"; fi   # a check of its own, no cycle (issue #25)
  t="$(grep -A1 -m1 -E '^tokens used' "$1.stderr" 2>/dev/null | tail -1 | tr -cd '0-9' || true)"
  if [ -n "$t" ]; then tokens="$t"; fi
  model="$(printed_model "$1.stderr" || true)"; effort="$(printed "$1.stderr" "reasoning effort" || true)"
  [ "$2" -ne 0 ] || blocking="$(jq -e '.blocking_findings | arrays | length' "$4" 2>/dev/null)" || blocking="null"
  line="$(jq -cn --argjson at "$(date +%s)" --arg step "$step" --argjson cycle "$cycle" --argjson exit "$2" --argjson tokens "$tokens" \
       --arg model "$model" --arg effort "$effort" --argjson seconds "$3" --argjson blocking "$blocking" --arg level "$LEVEL" \
       --arg asked "$LEVEL_MODEL" --arg version "$CODEX_VERSION" --arg check "$MODEL_CHECK" \
       --argjson given "$(given_input "$1")" --argjson quota "$quota" --argjson readings "$(readings "$1.stderr")" 'def opt: if . == "" then null else . end;
       {at_epoch: $at, step: ($step | opt), cycle: $cycle, exit: $exit, tokens: $tokens,
        model: ($model | opt), effort: ($effort | opt), seconds: $seconds, level: $level, model_asked: $asked,
        model_check: ($check | opt), codex_version: ($version | opt), blocking: $blocking, quota: $quota, readings: $readings} + $given')" \
    && printf '%s\n' "$line" > "$1.call.json" && mkdir -p "$(dirname "$RUN_LOG")" 2>/dev/null \
    && printf '%s\n' "$line" >> "$RUN_LOG" 2>/dev/null || echo "codex: call not logged for the run record"
}

# The one path to Codex, for the review (cmd_codex) and for another skill (cmd_ask): everything
# but the check of the output. The arguments after the schema go to codex exec as they are.
# Every call is made without what a review and a design do not need, by the options that Codex CLI 0.180.0 names (`codex exec --help`):
# no web search, which is on by default from a cache, no subagent, no saved memory (atseandco/agent-delivery#74). They read the
# input and the copy, nothing else. `-c web_search=…`, which a design used to pass, is said deprecated by that CLI.
DENY_ALSO=""   # one more directory to deny, set by cmd_ask
CODEX_VERSION=""; MODEL_CHECK=""   # for the call's record: the CLI's version; same, different or "not printed" after an answer
# What is left of the reviewer's quota before and after the call, read without a model (codex-quota.sh, atseandco/agent-delivery#72), for the
# call's record: {before, after, beside, window_back, usable}, a window being {left, back} or null. It is read outside the review lock and the
# minutes of the call, never changes the review's result, and is null when it could not be read at all.
QUOTA="null"
quota_said() { jq -r 'def p($e; $w): $e[$w].left | if . == null then "not known" else "\(.) %" end;
  if .before == null or ([.before[], .after[]] | all(. == null)) then "quota not known"
  else "quota left before \(p(.before; "five_hours")) of five hours and \(p(.before; "week")) of the week, after \(p(.after; "five_hours")) and \(p(.after; "week"))\(if .usable then "" else "; not a measure of this call alone" end)" end' <<< "$QUOTA" 2> /dev/null || echo "quota not known"; }
run_codex() { # <codex|ask> input out prefix schema [codex argument...]
  local how="$1" input="$2" out="$3" prefix="$4" schema="$5" rc=0 wrc=0 p paths more fs="" denied="" dead began seconds model
  shift 5
  outside_repo "$input"; outside_repo "$out"; outside_repo "$prefix"
  case "$out" in *.json) ;; *) die 2 "output must end in .json: $out" ;; esac
  rm -f -- "$out"

  # Nothing reaches codex, not even `codex login status`, before the scan: 3 for a
  # secret-shaped value, 9 for a path of the repository.
  cmd_scan "$input" || return $?

  local minutes
  minutes="$(jq -er '.run_bounds.minutes_per_codex_review | select(type == "number" and . > 0)' "$BOUNDS" 2>/dev/null)" \
    || die 2 "cannot read a positive minutes_per_codex_review from $BOUNDS"

  read_levels

  # The denied paths go to Codex as TOML keys, through -c only, never in the prompt. They
  # are collected first, so that a failure while finding them (a git call in repo_roots,
  # a mount in mount_paths, both reaching here through pipefail) stops the run instead of
  # shortening the list.
  paths="$(repo_paths)" || die 2 "could not list the paths to deny for $REPO"
  if [ -n "$DENY_ALSO" ]; then
    more="$(mount_paths "$DENY_ALSO")" || die 2 "could not list the paths to deny for $DENY_ALSO"
    paths="$(printf '%s\n%s\n' "$paths" "$more" | sed '/^$/d' | sort -u)"
  fi
  while IFS= read -r p; do
    case "$p" in *[\"\\]*|*[[:cntrl:]]*) die 2 "refused, path unusable as a TOML key: $p" ;; esac
    fs="$fs${fs:+,}\"$p\"=\"deny\""; denied="$denied${denied:+, }$p"
  done <<< "$paths"
  [ -n "$fs" ] || die 2 "no path to deny for $REPO"

  dead="$(dead_mounts "$paths")"
  if [ -n "$dead" ]; then
    while IFS=$'\t' read -r p more; do
      echo "codex: UNAVAILABLE, not called: its sandbox cannot start over $p, a mount of $more, which was deleted. To repair: end what mounts it (a container started with that folder), then make the same call again"
    done <<< "$dead"
    return 6
  fi

  CODEX_VERSION="$(codex --version 2>&1 | sed -n 's/^codex-cli[[:space:]]*//p' | head -1 || true)"
  echo "codex: $([ -n "$CODEX_VERSION" ] && echo "codex-cli $CODEX_VERSION" || echo 'version unknown')"
  auth_record
  echo "permissions: profile $PROFILE extends :read-only, no --sandbox; denied: $denied"
  bash "$HERE/codex-quota.sh" begin $$ > /dev/null 2>&1 || true
  # The lock, then the guard, come first, so that the run guards refuse an edit during the
  # review and the comparison after the run shows one made while the copy is taken.
  take_lock
  cmd_guard "$prefix.before"
  find_level "$how" "$prefix"
  echo "codex: level $LEVEL, $LEVEL_MODEL at $LEVEL_EFFORT; rule: $LEVEL_RULE; decided by: $LEVEL_BY"
  make_copy "$(dirname "$prefix")"
  # The schema goes with the copy Codex reads, whatever the plugin's own location.
  cp "$schema" "$COPY/.fix-issue-review-output.schema.json" || die 2 "cannot copy the output schema into the copy"

  began="$(date +%s)"
  (cd "$COPY" && timeout --kill-after=10s "${minutes}m" \
      codex exec --ephemeral --ignore-user-config --skip-git-repo-check -C "$COPY" \
      --web-search disabled --no-subagents --no-read-memories \
      -c "permissions.$PROFILE.extends=\":read-only\"" \
      -c "permissions.$PROFILE.filesystem={$fs}" \
      -c "default_permissions=\"$PROFILE\"" "$@" -m "$LEVEL_MODEL" --effort "$LEVEL_EFFORT" \
      --output-schema "$COPY/.fix-issue-review-output.schema.json" -o "$out" - < "$input") \
      > "$prefix.stdout" 2> "$prefix.stderr" || rc=$?
  seconds=$(( $(date +%s) - began ))
  echo "codex: exit $rc after $seconds s"
  cleanup_copy
  echo "copy: removed"

  cmd_guard "$prefix.after"
  cmd_compare "$prefix.before" "$prefix.after" || wrc=$?
  release_lock
  echo "lock: review lock released"
  QUOTA="$(bash "$HERE/codex-quota.sh" end $$ 2> /dev/null)" || QUOTA="null"
  echo "codex: $(quota_said)"
  echo "codex: $(readings "$prefix.stderr" | jq -r 'if . == null then "no log of its commands" else "\(.commands) commands returned \(.bytes) bytes, the largest \(.largest[0].bytes // 0)" end')"

  echo "codex: $(grep -m1 -E '^workdir:' "$prefix.stderr" || echo 'workdir: not printed')"
  echo "codex: $(grep -m1 -E '^(sandbox|permissions):' "$prefix.stderr" || echo 'sandbox: not printed')"
  model="$(printed_model "$prefix.stderr" || true)"
  echo "codex: model $model"
  echo "codex: reasoning effort $(printed "$prefix.stderr" "reasoning effort" || true)"
  echo "codex: tokens used $(grep -A1 -m1 -E '^tokens used' "$prefix.stderr" | tail -1 | tr -d '[:space:]' || true)"
  if [ "$rc" -eq 0 ] && [ -s "$out" ]; then
    if [ -z "$model" ]; then MODEL_CHECK="not printed"; echo "codex: MODEL NOT PRINTED, $LEVEL_MODEL was asked: which model answered is not known"
    elif [ "$model" != "$LEVEL_MODEL" ]; then MODEL_CHECK="different"; echo "codex: MODEL DIFFERS, $LEVEL_MODEL was asked and Codex printed $model"
    else MODEL_CHECK="same"; fi
  fi
  log_call "$prefix" "$rc" "$seconds" "$out"
  local kept=""; [ -z "${AGENT_DELIVERY_DISPATCH:-}" ] || kept="$REPO/.claude/logs/runs/${AGENT_DELIVERY_SESSION:-none}.reviewer"

  # an output that did not come from a completed call never has the usual name
  if [ -e "$out" ] && { [ "$wrc" -ne 0 ] || [ "$rc" -ne 0 ]; }; then mv -f -- "$out" "$out.partial"; fi
  [ "$wrc" -eq 0 ] || return 4
  if [ "$rc" -eq 124 ] || [ "$rc" -eq 137 ]; then
    echo "codex: TIMED OUT, bound minutes_per_codex_review reached: limit $minutes min, STOP, not retried"
    return 8
  fi
  if [ "$rc" -ne 0 ] || [ ! -s "$out" ]; then
    echo "codex: UNAVAILABLE (exit $rc, output $( [ -s "$out" ] || [ -s "$out.partial" ] && echo present || echo missing ), model asked $LEVEL_MODEL), STOP, not retried"
    tail -5 "$prefix.stderr" | sed 's/^/codex stderr: /'
    # In a session that nobody watches, its last error is kept for identity/dispatch.sh, which reads there when a quota is back
    if [ -n "$kept" ]; then mkdir -p "${kept%/*}" && { grep '^ERROR: ' "$prefix.stderr" || true; } | tail -n 1 > "$kept" || echo "codex: its error could not be kept in $kept"; fi
    return 6
  fi
  [ -z "$kept" ] || rm -f -- "$kept"
}

cmd_codex() {
  local input="$1" out="$2" prefix="$3" ids="${4:-}"
  # one call, then at most one repeat: an output that is there is never asked for again by hand
  [ ! -s "$out" ] || die 12 "this call was made: $out is there. A refused output is asked for once more through: review.sh repeat <dir>/<step>-c<n>-codex, and only once"
  check_given "$input" "$prefix"
  CALL_INPUT="$input"
  run_codex codex "$input" "$out" "$prefix" "$SCHEMA"   # on its own, so that set -e stays on inside it
  if [ -f "$input.markers" ]; then
    cmd_check "$out" "$ids" "$input.markers" || return $?
  else
    cmd_check "$out" "$ids" || return $?
  fi
}

# A call for another skill. Its answers and its other files are in the prefix's directory, which
# Codex must not read; it answers from its input and the copy, never from the web, so that what it
# relies on is in the input or in the repository.
cmd_ask() {
  local input="$1" out="$2" prefix="$3" schema="$4"
  [ -f "$schema" ] || die 2 "no such schema: $schema"
  DENY_ALSO="$(dirname "$prefix")"
  run_codex ask "$input" "$out" "$prefix" "$schema"
}

case "${1:-}" in
  scan)    [ $# -eq 2 ] || die 2 "usage: scan <input>";                 cmd_scan "$(abs "$2")" ;;
  guard)   [ $# -eq 2 ] || die 2 "usage: guard <record>";               cmd_guard "$(abs "$2")" ;;
  compare) [ $# -eq 3 ] || die 2 "usage: compare <before> <after>";     cmd_compare "$(abs "$2")" "$(abs "$3")" ;;
  check)   usage_check="usage: check <output.json> [<ids>] [--markers <input.markers>]"
           [ $# -ge 2 ] || die 2 "$usage_check"
           check_out="$(abs "$2")"; check_ids=""; check_markers=""; shift 2
           while [ $# -gt 0 ]; do
             case "$1" in
               --markers) [ $# -ge 2 ] || die 2 "$usage_check"; check_markers="$(abs "$2")"; shift 2 ;;
               -*) die 2 "$usage_check" ;;
               *) [ -z "$check_ids" ] || die 2 "$usage_check"; check_ids="$(abs "$1")"; shift ;;
             esac
           done
           cmd_check "$check_out" "$check_ids" "$check_markers" ;;
  repeat)  [ $# -eq 2 ] || die 2 "usage: repeat <dir>/<step>-c<n>-<claude|codex>"; cmd_repeat "$(abs "$2")" ;;
  targeted) [ $# -eq 6 ] || die 2 "usage: targeted <dir> <claude|codex> <issue file> <plan file> <points.json>"
           cmd_targeted "$(abs "$2")" "$3" "$(abs "$4")" "$(abs "$5")" "$(abs "$6")" ;;
  settle)  [ $# -eq 3 ] || die 2 "usage: settle <dir> <points.json>";   cmd_settle "$(abs "$2")" "$(abs "$3")" ;;
  mark)    [ $# -eq 2 ] || die 2 "usage: mark <input>";                 cmd_mark "$(abs "$2")" ;;
  ids)     [ $# -eq 3 ] || die 2 "usage: ids <prefix> <output.json|invalid>"
           if [ "$3" = invalid ]; then cmd_ids "$2" invalid; else cmd_ids "$2" "$(abs "$3")"; fi ;;
  idsfile) [ $# -ge 3 ] || die 2 "usage: idsfile <ids> <prefix> [--obligations <obligations.json>] [--previous <output.json|invalid>]"
           idsfile_args=("$(abs "$2")" "$3"); shift 3
           while [ $# -gt 0 ]; do
             case "$1" in
               --obligations|--previous)
                 [ $# -ge 2 ] || die 2 "$1 needs a value"
                 if [ "$2" = invalid ]; then idsfile_args+=("$1" invalid); else idsfile_args+=("$1" "$(abs "$2")"); fi
                 shift 2 ;;
               *) idsfile_args+=("$1"); shift ;;
             esac
           done
           cmd_idsfile "${idsfile_args[@]}" ;;
  obligations) [ $# -ge 2 ] || die 2 "usage: obligations [<output.json>...] [--carry <output.json>...] [--settled <plan-settled.json>] [--design <design-checks.json>] [--out <file>]"; shift; cmd_obligations "$@" ;;
  pending)     [ $# -eq 3 ] || die 2 "usage: pending <obligations.json> <output.json|invalid>"
               if [ "$3" = invalid ]; then cmd_pending "$(abs "$2")" invalid; else cmd_pending "$(abs "$2")" "$(abs "$3")"; fi ;;
  noids)   [ $# -ge 2 ] || die 2 "usage: noids <file>..."; shift
           files=(); for f in "$@"; do files+=("$(abs "$f")"); done; cmd_noids "${files[@]}" ;;
  decide)  [ $# -eq 5 ] || [ $# -eq 7 ] || die 2 "usage: decide <plan|diff|breakdown> <1|2> <claude.json|invalid> <codex.json|invalid> [<claude.ids> <codex.ids>]"
           shift; cmd_decide "$@" ;;
  version) [ $# -eq 2 ] || die 2 "usage: version <dir>/diff-c1";         cmd_version "$(abs "$2")" ;;
  second)  [ $# -ge 3 ] || die 2 "$usage_second"; second_call="$(abs "$2")"; shift 2; cmd_second "$second_call" "$@" ;;
  codex)   [ $# -eq 4 ] || [ $# -eq 5 ] || die 2 "usage: codex <input> <output.json> <prefix> [<ids>]"
           cmd_codex "$(abs "$2")" "$(abs "$3")" "$(abs "$4")" "${5:+$(abs "$5")}" ;;
  ask)     [ $# -eq 5 ] || die 2 "usage: ask <input> <output.json> <prefix> <schema.json>"
           cmd_ask "$(abs "$2")" "$(abs "$3")" "$(abs "$4")" "$(abs "$5")" ;;
  validate) usage_validate="usage: validate <output.json> <schema.json> [--markers <input.markers>]"
           case $# in 3) validate_markers="" ;;
             5) [ "$4" = --markers ] || die 2 "$usage_validate"; validate_markers="$(abs "$5")" ;;
             *) die 2 "$usage_validate" ;; esac
           cmd_validate "$(abs "$2")" "$(abs "$3")" "$validate_markers" ;;
  *) die 2 "usage: review.sh scan|guard|compare|mark|check|repeat|ids|obligations|pending|idsfile|noids|decide|targeted|settle|version|second|codex|ask|validate ..." ;;
esac
