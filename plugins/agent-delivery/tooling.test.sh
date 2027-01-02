#!/usr/bin/env bash
# Tests the agent-delivery plugin as a whole (issue #460, ADR-ORG-016,
# https://github.com/michaelatsey/saas-btp/blob/46e4ce7cb33a928ea352d2df719941264d3aa1f8/.claude-context/context/decisions/ai-os/ADR-ORG-016-one-agent-tooling-and-a-profile-per-repository.md):
# its tooling names no repository, owner, login, application path or label, since those come from
# each repository's profile; its manifest, hooks and marketplace entry point at files that exist; its scripts are
# executable.
#
#   bash plugins/agent-delivery/tooling.test.sh   # from the repository root
set -u
PLUG="$(cd "$(dirname "$(realpath "$0")")" && pwd)"
ROOT="$(git -C "$PLUG" rev-parse --show-toplevel)"
pass=0; fail=0
ok() { if eval "$2"; then echo "PASS $1"; pass=$((pass+1)); else echo "FAIL $1"; fail=$((fail+1)); fi; }

# 1. No value of one repository in the tooling. Tests, READMEs and the manifest may name them;
#    a shell comment may cite an issue or a decision, but holds no value the tooling reads.
VALUES='michaelatsey|saas-btp|atseandco|michaelatse-bot|(^|[^A-Za-z0-9_-])apps/|\.claude-context|(type|prio|ctx):[a-z*]'
hits="$(cd "$PLUG" && git ls-files -co --exclude-standard . \
  | grep -v -E '(\.test\.sh|README\.md|\.claude-plugin/plugin\.json)$' \
  | while IFS= read -r f; do
      grep -n -H -E "$VALUES" -- "$f" | grep -v -E '^[^:]+:[0-9]+:[[:space:]]*#'
    done)"
ok "no repository value in the tooling" '[ -z "$hits" ]'
[ -z "$hits" ] || printf '%s\n' "$hits" | sed 's/^/  /'

# 2. The manifest and the marketplace entry
ok "plugin.json: valid, named agent-delivery" 'jq -e ".name == \"agent-delivery\" and (.version | type == \"string\")" "$PLUG/.claude-plugin/plugin.json" >/dev/null'
ok "marketplace: lists the plugin at its directory" \
  '[ "$(jq -r ".plugins[] | select(.name == \"agent-delivery\") | .source" "$ROOT/.claude-plugin/marketplace.json")" = "./plugins/agent-delivery" ]'
ok "skill: fix-issue's frontmatter names it" 'sed -n 2p "$PLUG/skills/fix-issue/SKILL.md" | grep -qx "name: fix-issue"'
ok "agent: reviewer's frontmatter names it" 'sed -n 2p "$PLUG/agents/reviewer.md" | grep -qx "name: reviewer"'

# 3. Every hook command runs a script of the plugin that exists and is executable
missing=""
while IFS= read -r cmd; do
  f="$(sed -E 's#^"\$\{CLAUDE_PLUGIN_ROOT\}/([^"]+)".*#\1#' <<<"$cmd")"
  [ -x "$PLUG/$f" ] || missing="$missing $f"
done < <(jq -r '.hooks[][].hooks[].command' "$PLUG/hooks/hooks.json")
ok "hooks: every command is an executable script of the plugin" '[ -z "$missing" ]'
[ -z "$missing" ] || echo "  missing or not executable:$missing"

# 4. Every script of the plugin is executable
notx="$(cd "$PLUG" && git ls-files -co --exclude-standard . | grep -E '\.sh$|/bin/' | while IFS= read -r f; do [ -x "$f" ] || echo "$f"; done)"
ok "every script is executable" '[ -z "$notx" ]'
[ -z "$notx" ] || printf '  %s\n' $notx

# 5. bin/ is on the Bash tool's PATH in every product that enables the plugin: each file there is
#    executable, and named agent-delivery-* so that no command is taken for a system tool.
cmds="$(cd "$PLUG" && git ls-files -co --exclude-standard bin)"
badname="$(grep -v -E '^(bin/agent-delivery-[a-z0-9-]+)?$' <<<"$cmds")"
notx="$(cd "$PLUG" && while IFS= read -r f; do [ -z "$f" ] || [ -x "$f" ] || echo "$f"; done <<<"$cmds")"
ok "bin: every file is named agent-delivery-*" '[ -n "$cmds" ] && [ -z "$badname" ]'
[ -z "$badname" ] || printf '%s\n' "$badname" | sed 's/^/  /'
ok "bin: every file is executable" '[ -z "$notx" ]'
[ -z "$notx" ] || printf '%s\n' "$notx" | sed 's/^/  /'

# What fix-issue says, in the order of a run (issue #46): SKILL.md holds what serves the whole run, and each other file is read at the step that
# needs it. FS is all of them but SKILL.md, the issue's number written as in SKILL.md, whose own rules are checked apart
FX="$PLUG/skills/fix-issue"; FS="$(mktemp)"; trap 'rm -f "$FS"' EXIT
FILES="steps/1-read steps/2-plan steps/3-change steps/7-review steps/8-deliver steps/10-report withheld stops agreement-review agreement-exits agreement-settle"
for f in $FILES; do cat "$FX/$f.md" 2>/dev/null; echo; done | sed 's/<issue>/$ARGUMENTS/g' > "$FS"

# 6. The skill reaches its scripts through the plugin root, never through a repository path
ok "SKILL.md: scripts through \${CLAUDE_PLUGIN_ROOT}" '! grep -nE "(^|[^}])/?\.claude/(skills|hooks|agents|identity)/" "$PLUG/skills/fix-issue/SKILL.md" "$FS"'

# 7. Step 1 stops when a file the skill reads is missing (issue #9)
ok "SKILL.md: step 1 runs profile.sh files" 'sed -n "/^## 1\./,/^## 2\./p" "$FS" | grep -qF "profile.sh files"'

# 8. The design skill (issue #11)
DS="$PLUG/skills/design/SKILL.md"; DA="$PLUG/agents/designer.md"
front() { [ -f "$1" ] && awk '/^---$/ { n++; next } n == 1' "$1"; }
ok "skill: design's frontmatter names it" 'front "$DS" | grep -qx "name: design"'
ok "skill: design runs only when a person asks" 'front "$DS" | grep -qx "disable-model-invocation: true"'
ok "design: scripts through \${CLAUDE_PLUGIN_ROOT}" '[ -f "$DS" ] && ! grep -nE "(^|[^}])/?\.claude/(skills|hooks|agents|identity)/" "$DS"'
between() { sed -n "/^## $1\$/,/^## $2\$/p" "$DS" | tr '\n' ' '; }
ok "design: on hold, the session neither asks again nor takes it up" 'between "On hold" "Take up a design" | grep -F "Never make the call again yourself" | grep -qF "never run \`resume\` yourself"'
ok "design: taken up by the maintainer, with its directory" 'front "$DS" | grep -qF "directory of a design on hold" && between "Take up a design" "Exit codes" | grep -F "Only when the maintainer typed" | grep -qF "design.sh resume <dir>"'
ok "design: kept outside the scratchpad, removed by the maintainer alone" 'tr "\n" " " < "$DS" | grep -F "never in the session'"'"'s scratchpad" | grep -qF "Remove no design'"'"'s directory"'
ok "agent: designer's frontmatter names it" 'front "$DA" | grep -qx "name: designer"'
ok "agent: designer is read-only" 'front "$DA" | grep -qx "tools: Read, Glob, Grep"'
ok "agent: designer is not told of a second answer" '[ -f "$DA" ] && ! grep -qiE "codex|second model|other (designer|answer)|co-design" "$DA"'
# One path to Codex: review.sh alone runs it and holds the sandbox logic
runs="$(cd "$PLUG" && git ls-files -co --exclude-standard . | grep -v -E '\.test\.sh$' | grep -E '\.sh$|/bin/' | while IFS= read -r f; do grep -lE '^[^#]*(codex exec|mountinfo|default_permissions)' "$f"; done | paste -sd, -)"
ok "one script runs codex: review.sh" '[ "$runs" = skills/fix-issue/review.sh ]'
ok "SKILL.md: fix-issue's step 2 reads the design's checks" 'sed -n "/^## 2\./,/^## 3\./p" "$FS" | grep -qF "design-checks.sh"'
ok "SKILL.md: the design line's exact format" 'grep -qF "Implements design: <record>, checks <V1, V2 ...>" "$FS"'

# 9. A missing setup and what a pull request asks to weigh (issue #17)
section() { sed -n "/^## $1\./,/^## $2\./p" "$FS"; }
ok "SKILL.md: step 1 declares a missing setup as setup, never as failure" 'section 1 2 | grep -qF "reason \`setup\`" && ! section 1 2 | grep -qF "\`failure\`"'
ok "SKILL.md: step 9 says what to weigh" 'section 9 10 | grep -qF "To weigh before merging"'
ok "README: names every file the check requires, and the reference template" \
  '(for f in .claude/agent-profile.json .github/pull_request_template.md AGENTS.md CLAUDE.md decisions_index issues.convention instructions templates/pull_request_template.md "profile.sh files"; do grep -qF -- "$f" "$ROOT/README.md" || exit 1; done)'

# 10. The skill that designs a Business Process (issue #12)
BK="$PLUG/skills/design-bp/SKILL.md"; BS="$(mktemp)"; trap 'rm -f "$FS" "$BS"' EXIT
{ cat "$BK"; for f in explore decide write deliver; do cat "$PLUG/skills/design-bp/steps/$f.md" 2>/dev/null; done; } | sed 's/<issue>/$ARGUMENTS/g' > "$BS"   # in the order of a run
BR="$PLUG/skills/design-bp/derivation-rules.md"
ok "skill: design-bp's frontmatter names it" 'front "$BK" | grep -qx "name: design-bp"'
ok "skill: design-bp runs only when a person asks" 'front "$BK" | grep -qx "disable-model-invocation: true"'
ok "design-bp: scripts through \${CLAUDE_PLUGIN_ROOT}" '[ -f "$BS" ] && ! grep -nE "(^|[^}])/?\.claude/(skills|hooks|agents|identity)/" "$BS"'
ok "design-bp: declares no stop, and starts no skill" '[ -f "$BS" ] && ! grep -qF "declare-stop.sh" "$BS"'
ok "design-bp: applies the agreement review, never a copy" 'grep -qF "Agreement review" "$BS" && ! grep -qF "sandbox" "$BS"'
ok "design-bp: ends on the question left, and reads its answer first" 'grep -qF "bp.sh post \$ARGUMENTS <dir> open" "$BS" && sed -n "/^## 1/,/^## 2/p" "$BS" | grep -qF "\`open:\`" && sed -n "/^## 4/,/^### Review/p" "$BS" | grep -qF "comments as written"'
ok "design-bp: the eight rules of derivation, once" '[ "$(grep -cE "^[1-8]\. " "$BR" 2>/dev/null)" = 8 ] && grep -qF "derivation-rules.md" "$BS"'
ok "README: design-bp and its profile key" 'grep -qF "/agent-delivery:design-bp" "$ROOT/README.md" && grep -qF "\"business_process\"" "$ROOT/README.md"'
# The split by two models, the questions and the scenarios (issue #21)
part() { sed -n "/^$1/,/^$2/p" "$BS"; }
ok "design-bp: Q0 no longer exists" '! grep -rnE "\bQ0\b" "$BS" && part "## 2" "## 3" | grep -qF "at most three calls to each model"'
ok "design-bp: a split is contested, never asked" 'grep -qF "\`Split:\`" "$BS"'
ok "design-bp: the questions, whole, in the maintainer's language" 'part "## 3" "## 4" | tr "\n" " " | grep -qE "language the maintainer writes in, each whole"'
ok "design-bp: a refused choice waits" '! grep -qF "waits for nobody" "$BS" && part "## 1" "## 2" | tr "\n" " " | grep -qF "refused"'
ok "design-bp: the short view lists every proposed choice" 'part "## 5" "## 6" | grep -qF "P1"'
ok "design-bp: the reviewers are told of redundant scenarios" 'grep -qE "redundant" "$PLUG/skills/design-bp/bp.sh"'
# An issue that exists already, and one that a new split no longer names (issue #26)
ok "design-bp: an open issue is looked for before one is opened" 'part "### The issues" "### Brief" | grep -qF "gh issue list --state open" && part "### The issues" "### Brief" | grep -qF "not_carried"'
ok "design-bp: an issue that the last split does not name is not designed" 'part "## 1" "## 2" | tr "\n" " " | grep -qF "last split does not name"'
ok "agent: designer knows its call for a split" 'grep -qF "how a feature is split" "$DA"'

# 11. A refused output, the checks of the pull request, a reviewer that cannot start (issue #23)
flat() { tr -s '[:space:]' ' '; }
ok "SKILL.md: exit 5 is asked for once more, in the same cycle, by a script" 'sed -n "/^### The exit codes of a review/,/^### An earlier P1/p" "$FS" | flat | grep -E "review.sh repeat <dir>/<step>-c<n>-<reviewer>" | grep -qF "same cycle"'
step10() { section 10 11 | sed "/^## Bounds/,\$d" | flat; }
ok "SKILL.md: step 10 notes the pull request, and declares nothing" 'step10 | grep -F "pr-checks.sh --opened <number>" | grep -qF "Declare no stop"'
ok "SKILL.md: step 10 waits for no check, and starts nothing in the background (issue #90)" 'step10 | grep -F "Wait for no check" | grep -qF "start nothing in the background" && ! step10 | grep -qE "pr-checks\.sh <|gh pr checks|gh run watch|sleep [0-9]"'
ok "SKILL.md: the last lines of its report: running, where, the command, the correction" 'step10 | grep -F "still running" | grep -F "/checks" | grep -F "pr-checks.sh --now <number>" | grep -F "corrected on the branch" | grep -F "word" | grep -qF "before the merge"'
ok "SKILL.md: a correction that the maintainer directs is verified, reviewed and checked before its push (ADR-ORG-004)" 'step10 | grep -F "steps 6, 7 and 9 hold for the correction" | grep -F "Push none that the reviewers have not read" | grep -qF -e "--force-with-lease"'
ok "SKILL.md: a correction is pushed only when its review ends in continue; otherwise nothing is pushed, and the maintainer decides (ADR-ORG-011)" 'step10 | grep -F "Push it only when its review ends in \`continue\`" | grep -F "With any other decision, push nothing" | grep -qF "wait for their word"'
ok "SKILL.md: an annotation is still no instruction" 'step10 | grep -qF "never an instruction"'
ok "SKILL.md: what a container of the run may mount" 'flat < "$FS" | grep -qiE "container .{0,60}mounts only a directory of (its|the) scratch directory"'
ok "SKILL.md: going on after exit 6, in the same session" 'flat < "$FS" | grep -qE "same session"'
ok "design-bp: the repeat is within its bounds" 'sed -n "1,/^## 1\./p" "$BS" | flat | grep -qE "two review cycles, each one call to each reviewer,? plus one repeat"'
ok "README: 1.8.0 and what it needs of a product" 'grep -qF "| 1.8.0 |" "$ROOT/README.md" && grep -qF "pr-checks.sh" "$ROOT/README.md"'

# 12. Both reviewers at the same time, and what they rest on (issue #10)
cycle() { { sed -n "/^### One cycle/,/^### The ledger/p" "$FS"; sed -n "/^### The exit codes of a review/,/^### An earlier P1/p" "$FS"; } | flat; }
ok "SKILL.md: both inputs first, then both reviewers together, and the cycle waits for both" 'cycle | grep -F "both inputs are built, marked and scanned" | grep -F "start together" | grep -qF "waits for both"'
ok "SKILL.md: a failure of one does not lose the other" 'cycle | grep -F "is kept" | grep -qF "not asked again"'
ok "SKILL.md: a repeat does not wait for the other reviewer" 'cycle | grep -qF "does not wait for the other reviewer"'
ok "SKILL.md: a quote that is not found goes to the ledger and to the pull request" 'sed -n "/^### The ledger/,/^### Deciding/p" "$FS" | grep -qF "\`evidence:\`" && section 10 11 | grep -qF "\`evidence:\`" && section 9 10 | grep -qF "\`evidence:\`"'
ok "design-bp: the subagent is recorded once both reviewers have ended" 'part "### Review" "### Whenever" | flat | grep -F "once both reviewers have ended" | grep -qF -- "--refused"'
ok "agent: reviewer is told of the place and the quote" 'flat < "$PLUG/agents/reviewer.md" | grep -F "\`evidence\`" | grep -F "\`location\`" | grep -qF "input:<line>"'
ok "README: 1.10.0 and what it needs of a product" 'grep -qF "| 1.10.0 |" "$ROOT/README.md"'

# 13. An earlier P1 left open at the plan review (issue #25)
open_p1() { sed -n "/^### An earlier P1 left open at the plan review/,/^### /p" "$FS" | flat; }
deciding() { sed -n "/^### Deciding/,/^### /p" "$FS" | flat; }
ok "SKILL.md: settle is step 2's alone, said in the section that other skills apply" 'open_p1 | grep -F "Step 2 of this skill only" | grep -F "diff review" | grep -F "issue breakdown" | grep -qF "business documents"'
ok "SKILL.md: an earlier P1 is settled by the scripts" 'deciding | grep -qF "\`settle\`" && open_p1 | grep -F "review.sh targeted" | grep -F "review.sh settle" | grep -qF -- "--settled"'
ok "SKILL.md: a P1 disputed at the plan's first cycle goes to the second" 'deciding | grep -qF "goes to the second cycle with the author'"'"'s evidence"'
ok "SKILL.md: a held point gives one question, its options and a recommendation" 'open_p1 | grep -F "## Question" | grep -F "both positions" | grep -F "options" | grep -qF "recommendation"'
ok "SKILL.md: step 9 gives the evidence of each line of Done when, in the table that after-merge.sh reads" 'section 9 10 | flat | grep -F "| Done when | Evidence |" | grep -F "word for word" | grep -qF "not shown by this command"'
ok "README: 1.24.0, the two commands and the two keys" 'grep -qF "| 1.24.0 |" "$ROOT/README.md" && grep -qF "agent-delivery-after-merge" "$ROOT/README.md" && grep -qF "agent-delivery-daily" "$ROOT/README.md" && grep -qF "\"risk_classes\"" "$ROOT/README.md" && grep -qF "\"deployments\"" "$ROOT/README.md"'
ok "README: 1.25.0, the command and its key" 'grep -qF "| 1.25.0 |" "$ROOT/README.md" && grep -qF "claude-agent next <name>" "$ROOT/README.md" && grep -qF "\"launch_limits\"" "$ROOT/README.md"'
ok "README: 1.27.0, the command, its stop and the machine" 'grep -qF "| 1.27.0 |" "$ROOT/README.md" && grep -qF "claude-agent dispatch --stop" "$ROOT/README.md" && grep -qF "identity/machine.md" "$ROOT/README.md"'
ok "machine.md: what is not proven yet, and every bound that dispatch.sh reads" 'grep -qF "tests under rootless Docker" "$PLUG/identity/machine.md" && (for k in $(sed -n "s/^  for k in \(.*\); do$/\1/p" "$PLUG/identity/dispatch.sh"); do grep -qF "\"$k\"" "$PLUG/identity/machine.md" || exit 1; done)'
ok "SKILL.md: step 9 says a disagreement first" 'section 9 10 | flat | grep -F "one line per disagreement" | grep -qF "repeats none"'
ok "design-bp: applies decide diff, which settles nothing" 'grep -qF "decide diff" "$BS"'
ok "README: 1.11.0 and what it needs of a product" 'grep -qF "| 1.11.0 |" "$ROOT/README.md"'

# 14. Security in design and delivery (issue #13)
SA="$PLUG/agents/security.md"; secret() { sed -n "/^## What is never published/,/^## Bounds of a run/p" "$FS" | flat; }
ok "agent: security's frontmatter names it" 'front "$SA" | grep -qx "name: security"'
ok "agent: security is read-only" 'front "$SA" | grep -qx "tools: Read, Glob, Grep"'
ok "SKILL.md: the security pass comes after /code-review and before the agreement review" 'section 7 8 | flat | grep -qE "/code-review.*security-pass.sh prepare.*agent-delivery:security.*security-pass.sh accept.*Against the issue: mark"'
ok "SKILL.md: every reviewer's findings are classified, and withheld in doubt" 'secret | grep -F "/code-review" | grep -F "Codex" | grep -F "security pass" | grep -qF "in doubt, withhold"'
ok "SKILL.md: what the public text says, and nothing else" 'secret | grep -qF "A point of this run waits for the maintainer."'
ok "SKILL.md: the maintainer reads the points in the conversation" 'secret | grep -F "withheld.sh list" | grep -F "in the conversation" | grep -qF "SECURITY.md"'
ok "SKILL.md: steps 2, 9 and 10, and a declared stop, follow it" '(for s in "2 3" "9 10" "10 11"; do section $s | sed "/^## Bounds/,\$d" | grep -qF "What is never published" || exit 1; done) && sed -n "/^## Bounds/,/^## Guards/p" "$FS" | grep -qF "What is never published"'
ok "design-bp and design: follow it too" 'grep -qF "What is never published" "$BS" && grep -qF "What is never published" "$DS"'
ok "design-bp: a misuse says what is refused and what stays unchanged, or is out with its reason" 'part "## 4" "## 5" | flat | grep -F "what is refused" | grep -F "what stays unchanged" | grep -qF "is out"'
# Every script of the plugin that posts checks its text first. A new one is added here, with its check. A GraphQL call that
# only reads takes the same options as a post: it counts as one when its script holds a mutation
posting() { local l; l="$(grep -E '^[^#]*gh api .*(-F|-f|-X) ' "$1")" || return 1; grep -qv 'gh api graphql ' <<<"$l" || grep -qw mutation "$1"; }
posts="$(cd "$PLUG" && git ls-files -co --exclude-standard . | grep -E '\.sh$' | grep -v -E '(\.test|gh-stub|run-guards)\.sh$' | while IFS= read -r f; do if posting "$f"; then echo "$f"; fi; done | sort | paste -sd' ' -)"
ok "the scripts that post are those known" '[ "$posts" = "hooks/run-record.sh skills/board/after-merge.sh skills/design-bp/bp.sh skills/design-bp/split.sh skills/design/design.sh skills/fix-issue/declare-stop.sh skills/fix-issue/run-plan.sh" ]'
M="$(mktemp)"; echo 'gh api graphql -f query="mutation { x }"' > "$M"
ok "  a mutation is a post, a query is not" 'posting "$M" && ! posting "$PLUG/skills/fix-issue/protected-paths.sh"'; rm -f "$M"
ok "each checks what is withheld" '(for f in $posts; do grep -qE "withheld.sh\" check|WITHHELD\" check|unwithheld \"" "$PLUG/$f" || exit 1; done)'
ok "README: 1.12.0, the profile's key and its example" 'grep -qF "| 1.12.0 |" "$ROOT/README.md" && grep -qF "\"sensitive_areas\"" "$ROOT/README.md" && grep -qF "agent-delivery-withheld" "$ROOT/README.md"'

# Every suite is in CLAUDE.md's list, and is one step of the job that the branch rules require
suites() { git -C "$ROOT" ls-files '*.test.sh'; }
ok "CLAUDE.md: every suite" '(for f in $(suites); do grep -qF "bash $f" "$ROOT/CLAUDE.md" || { echo "  absent: $f"; exit 1; }; done)'
ok "test.yml: every suite, one step each, in the job test" '(for f in $(suites); do [ "$(grep -cE "^ +run: bash $f$" "$ROOT/.github/workflows/test.yml")" = 1 ] || { echo "  not one step: $f"; exit 1; }; done) && grep -qx "    name: test" "$ROOT/.github/workflows/test.yml"'
# The software contract (issue #19)
BC="$PLUG/skills/design-bp/software-contract.md"; bc() { flat < "$BC" 2>/dev/null; }
ok "design-bp: done goes on to the contract, whose steps are read then" 'grep -F "\`done\`" "$BS" | grep -qF "software-contract.md"'
ok "contract: each state has its step" '(for s in write waiting revise validated; do grep -qE "^- \`$s\`" "$BC" || exit 1; done)'
ok "contract: the design skill's sections and script, not a second mechanism" 'bc | grep -F "skills/design/SKILL.md" | grep -F "sections 1 to 7" | grep -qF "one design"'
ok "contract: a choice of technique is never asked" 'bc | grep -F "ADR-ORG-017 section 6" | grep -qF "never put to the maintainer"'
ok "contract: changed, never written anew; the business documents untouched" 'bc | grep -F "never write it anew" | grep -qF "business documents are not changed"'
ok "contract: applies the agreement review, never a copy, and not section 4" 'bc | grep -F "Agreement review" | grep -F "ADR-ORG-017 section 4" | grep -qF "does not apply" && ! grep -qF "sandbox" "$BC"'
ok "contract: declares no stop" '! grep -qF "declare-stop.sh" "$BC"'
ok "reviewer: knows the input of a contract" 'flat < "$PLUG/agents/reviewer.md" | grep -qF "software contract"'
ok "README: 1.13.0, and how the contract is written" 'grep -qF "| 1.13.0 |" "$ROOT/README.md" && grep -qF "BP contract" "$ROOT/README.md"'
# The code areas and the shared resources of an issue (issue #19)
ok "SKILL.md: step 4 reads the areas as a forecast, never as a permission" 'section 4 5 | flat | grep -F "Code areas (forecast)" | grep -F "opens no protected path" | grep -qF "goes on"'
ok "reviewer: a file outside the forecast is no finding" 'flat < "$PLUG/agents/reviewer.md" | grep -F "Code areas (forecast)" | grep -qF "is not a finding"'
ok "README: 1.14.0, the form, the profile's key and its example" 'grep -qF "| 1.14.0 |" "$ROOT/README.md" && grep -qF -- "- Code areas (forecast): " "$ROOT/README.md" && grep -qF -- "- Shared resources (forecast): " "$ROOT/README.md" && grep -qF "\"shared_resources\"" "$ROOT/README.md" && grep -qF "agent-delivery-areas" "$ROOT/README.md"'
# What the maintainer sees of a run, and measures afterwards (issue #14)
ok "README: 1.15.0, and the status line with its refresh" 'grep -qF "| 1.15.0 |" "$ROOT/README.md" && grep -qE "^ +\"refreshInterval\": [0-9]+$" "$ROOT/README.md" && grep -qF "agent-delivery-report" "$ROOT/README.md"'
ok "README: each step, the event that shows it, and each loop with its threshold" '(for w in read plan branch change tests verify review commit push opened; do grep -qE "^\| [0-9]+ \| $w \|" "$ROOT/README.md" || { echo "  absent: $w"; exit 1; }; done; for l in "the same command fails" "the same refusal" "back and forth"; do grep -qF "$l" "$ROOT/README.md" || { echo "  absent: $l"; exit 1; }; done)'
ok "SKILL.md: no instruction about the steps shown or the loops" '! grep -qE "run-watch|status line shows|LOOP" "$FS"'
# The quality rules that a diff touches, and what its files call for (issue #14)
ok "SKILL.md: a plan that loosens a rule says so, with why" 'section 2 3 | flat | grep -F "quality rule" | grep -qF "says so in the plan, with why"'
ok "SKILL.md: step 7 runs the script after the security pass and before the agreement review" 'section 7 8 | flat | grep -qE "security-pass.sh accept.*Against the issue: mark.*diff-focus.sh <dir>.*run the agreement review"'
ok "SKILL.md: it stops nothing, and is run again for the second cycle" 'section 7 8 | flat | grep -F "stops nothing" | grep -qF "second cycle"'
ok "SKILL.md: both inputs get the same text, in step 7 only" 'cycle | grep -F "in step 7, the content of \`<dir>/diff-focus.md\`" | grep -F "the same in both inputs" | grep -qF "nothing when it is empty"'
ok "SKILL.md: the maintainer sees it under what to weigh" 'section 9 10 | flat | grep -qE "To weigh before merging.*\`pull request:\` line that \`diff-focus.sh\` printed"'
ok "SKILL.md: step 10 reports what each reviewer said of each entry" 'section 10 11 | flat | grep -qF "each entry of the quality rules"'

# The protected paths that the maintainer has approved (issue #35)
PC='protected-paths.sh approved \$ARGUMENTS'
ok "SKILL.md: step 2 checks the plan's files before its review, a change of one sentence included" 'section 2 3 | flat | grep -E "one sentence.{0,200}these files" | grep -qE "$PC --file <dir>/plan-files.txt.*Then run the agreement review"'
ok "SKILL.md: a path that is not open: the plan is posted, the stop declared, no reviewer called" 'section 2 3 | flat | grep -E "Exit .13.*run-plan.sh post \\\$ARGUMENTS stop.*declare-stop.sh \\\$ARGUMENTS decision" | grep -F "Call no reviewer" | grep -qF "the comment to post"'
ok "SKILL.md: the stop says how to go on" 'section 2 3 | flat | grep -F "the same session" | grep -F "a new run" | grep -qF "duration bound"'
ok "SKILL.md: step 7 checks the work tree before any model" 'section 7 8 | flat | grep -qE "$PC --work-tree.*run the built-in ./code-review.*security-pass.sh prepare.*diff-focus.sh"'
ok "SKILL.md: step 9 checks the branch after the rebase and before the push" 'section 9 10 | flat | grep -qE "git rebase --abort.*$PC --base origin/main.*Push the branch alone"'
ok "README: 1.17.0, what opens a protected path" 'grep -qF "| 1.17.0 |" "$ROOT/README.md" && grep -qF "## What opens a protected path" "$ROOT/README.md"'
ok "SKILL.md: the first line of the pull request takes its words from the check" 'section 9 10 | flat | grep -F "Opened by #\$ARGUMENTS, <how>" | grep -qF "\`how:\` line"'
ok "reviewer: knows the added text" 'flat < "$PLUG/agents/reviewer.md" | grep -qF "the quality rules that the diff touches"'
ok "design-bp and design: nothing of it" '! grep -rqE "diff-focus|review_topics|topics/" "$PLUG/skills/design-bp" "$PLUG/skills/design"'
ok "topics: no name of a product, and what blocks is not redefined" '! grep -rniE "saas|btp|supabase|postgres|\.net|next\.js|react" "$PLUG/skills/fix-issue/topics" && ! grep -nE "P0|P1|blocking" "$PLUG"/skills/fix-issue/topics/{silent-failures,tests,database,accessibility}.md'
ok "README: 1.16.0, the key and its example" 'grep -qF "| 1.16.0 |" "$ROOT/README.md" && grep -qF "\"review_topics\"" "$ROOT/README.md" && grep -qF "diff-focus.sh" "$ROOT/README.md"'
# The levels of the calls to Codex (issue #41)
named="$(cd "$PLUG" && git ls-files -co --exclude-standard . | grep -v -E '(\.test\.sh|(^|/)fixtures\.sh)$' | while IFS= read -r f; do grep -lE 'gpt-[0-9]' "$f"; done | paste -sd' ' -)"
ok "one file names the models" '[ "$named" = skills/fix-issue/codex-levels.json ]'
ok "no script gives Codex an effort but by its level" '! (cd "$PLUG" && git ls-files -co --exclude-standard "*.sh" | grep -v "\.test\.sh$" | while IFS= read -r f; do grep -HnE "REVIEW_EFFORT|model_reasoning_effort|^EFFORT=" "$f"; done | grep .)'
ok "SKILL.md: nobody gives a level, a model or an effort, and the line is reported" 'cycle | grep -F "never pass \`-m\`" | grep -F "a level, a model or an effort" | grep -qF "codex: level" && section 10 11 | flat | grep -qF "the \`codex: level\` line"'
ok "README: 1.20.0, the levels, how to change them, the key and its example" 'grep -qF "| 1.20.0 |" "$ROOT/README.md" && grep -qF "## The levels of the calls to Codex" "$ROOT/README.md" && grep -qF "\"critical_areas\"" "$ROOT/README.md" && ! grep -qF "REVIEW_EFFORT" "$ROOT/README.md" && (for l in critical careful routine; do grep -qF "| \`$l\` | $(jq -r --arg l "$l" ".levels[\$l] | .model + \" | \" + .effort" "$PLUG/skills/fix-issue/codex-levels.json") |" "$ROOT/README.md" || exit 1; done)'
# What the second reviewer reads in the second cycle of the diff review (issue #43)
ok "SKILL.md: the version is kept with the inputs of the first cycle, and a script builds the second reviewer's second input" 'cycle | grep -E "review.sh version <dir>/diff-c1.*review.sh second <dir>/diff-c2" | grep -F "\`same\`" | grep -F "\`correction\`" | grep -qF "\`whole\`"'
ok "SKILL.md: nobody chooses the word, and the subagent reads the whole diff in both cycles" 'cycle | grep -F "Nobody chooses the word, you included" | grep -qF "The \`reviewer\` subagent gets the whole \`git diff main\` in both cycles"'
ok "SKILL.md: same: decide takes the first output" 'deciding | grep -F "\`same\`" | grep -qF "<dir>/diff-c1-codex.json"'
ok "SKILL.md: the pull request names the input given and the rule" 'section 10 11 | flat | grep -qF "the \`second:\` line"'
ok "design-bp and design: nothing of it" '! grep -rqE "review.sh (version|second)|second-input" "$PLUG/skills/design-bp" "$PLUG/skills/design"'
ok "README: 1.21.0, the three words and the rules" 'grep -qF "| 1.21.0 |" "$ROOT/README.md" && grep -qF "## The second cycle of the diff review" "$ROOT/README.md" && grep -qF "second-input.sh" "$ROOT/README.md"'
# What enters the context of a session (issue #46). After a compaction, Claude Code keeps "the first 5,000 tokens" of a skill
# (https://code.claude.com/docs/en/skills#skill-content-lifecycle): each SKILL.md fits in them whole. Measured on the transcripts of three
# sessions, a token is 2.4 bytes of text; the plugin's path, which Claude Code writes in full in SKILL.md, is counted as 96 bytes
WHOLE=12000; LONG="$(printf 'x%.0s' $(seq 96))"
rendered() { sed "s#\${CLAUDE_PLUGIN_ROOT}#$LONG#g" "$1" | wc -c; }
for k in "$PLUG"/skills/*/SKILL.md; do n="$(basename "$(dirname "$k")")"
  ok "$n: SKILL.md is under 500 lines, and whole in the first 5,000 tokens ($(rendered "$k") bytes of $WHOLE)" '[ "$(wc -l < "$k")" -lt 500 ] && [ "$(rendered "$k")" -le "$WHOLE" ]'
done
# Each file of the plugin that a text of a skill names, by its full path, exists; each text is named by its skill
absent="$(cd "$PLUG" && grep -noHE '\$\{CLAUDE_PLUGIN_ROOT\}/[A-Za-z0-9_./-]*[A-Za-z0-9]' skills/*/*.md skills/*/steps/*.md 2>/dev/null | sort -u | while IFS= read -r l; do f="${l##*\}/}"; [ -e "$f" ] || echo "$l"; done)"
ok "skills: every file named exists" '[ -z "$absent" ]'; [ -z "$absent" ] || printf '  %s\n' "$absent"
lost="$(cd "$PLUG" && git ls-files -co --exclude-standard 'skills/*.md' | grep -vE '/(SKILL|topics/[a-z-]+)\.md$' | while IFS= read -r f; do k="$(cut -d/ -f1,2 <<<"$f")"; grep -qF "\${CLAUDE_PLUGIN_ROOT}/$k/" "$k/SKILL.md" && cat "$k"/*.md "$k"/steps/*.md 2>/dev/null | grep -qF "${f#"$k"/}\`" || echo "$f"; done)"
ok "skills: every text is named by its skill, whose SKILL.md gives the directory" '[ -z "$lost" ]'; [ -z "$lost" ] || printf '  %s\n' $lost
# Claude Code replaces \${CLAUDE_PLUGIN_ROOT} and \$ARGUMENTS in SKILL.md alone
raw="$(cd "$PLUG" && git ls-files -co --exclude-standard 'skills/*.md' | grep -vE '/(SKILL|topics/[a-z-]+)\.md$' | while IFS= read -r f; do grep -lE '\$(ARGUMENTS|[0-9])' "$f"
  ! grep -qF 'CLAUDE_PLUGIN_ROOT' "$f" || head -n 8 "$f" | flat | grep -qF 'for `${CLAUDE_PLUGIN_ROOT}`' || echo "$f: does not say what to put for the path"; done)"
ok "skills: a file read at its step says what to put for the issue and the plugin's path" '[ -z "$raw" ]'; [ -z "$raw" ] || printf '  %s\n' "$raw"
FM="$FX/SKILL.md"; fm() { flat < "$FM"; }
ok "fix-issue: SKILL.md maps each of the ten steps to its file" '(for r in "1 1-read" "2 2-plan" "3 3-change" "4 3-change" "5 3-change" "6 3-change" "7 7-review" "8 8-deliver" "9 8-deliver" "10 10-report"; do set -- $r; grep -qE "^\| $1 \|.*\`steps/$2.md\`" "$FM" || { echo "  no line for step $1"; exit 1; }; done)'
ok "fix-issue: a file is read before its step, and again after a compaction" 'fm | grep -F "before you begin the step" | grep -F "after a compaction" | grep -qF "read it again"'
ok "fix-issue: a long output goes to a file, the conversation gets the result, the counts and the failures" 'fm | grep -F "goes to a file of the scratch directory" | grep -F "exit code" | grep -F "the counts" | grep -qF "each failure"'
ok "fix-issue: what is cut from the conversation is cut from no reviewer and no check" 'fm | grep -qF "the reviewers still get all of it"'
ok "fix-issue: SKILL.md holds the rules of the whole run" '(for h in "What is never published" "Bounds of a run" "Guards of a run" "Agreement review"; do grep -qE "^## $h" "$FM" || { echo "  absent: $h"; exit 1; }; done) && fm | grep -F "in doubt, withhold it" | grep -F "Do not merge" | grep -F "declare-stop.sh \$ARGUMENTS <reason>" | grep -qF "Run guard:"'
ok "fix-issue: an exit code other than 0 of a review is read in its file" 'flat < "$FX/agreement-review.md" | grep -qE "other than .0.*agreement-exits.md"'
ok "design-bp: SKILL.md gives the file of each mode" '(for r in "explore explore" "write write" "revise deliver"; do set -- $r; grep -E "^- \`$1\`" "$BK" | grep -qF "steps/$2.md" || { echo "  no file for $1"; exit 1; }; done)'
ok "README: 1.23.0, the tokens of a session, and the record's key" 'grep -qF "| 1.23.0 |" "$ROOT/README.md" && grep -qF "agent-delivery-tokens" "$ROOT/README.md" && grep -qF "\`claude_tokens\`" "$ROOT/README.md"'
# The technology that a change is written in (atseandco/agent-delivery#82, ADR-ORG-021)
TS='technology.sh'; guides="$(cd "$FX/technologies" && ls -- *.md | sed 's/\.md$//' | sort | paste -sd, -)"
ok "technologies: profile.sh knows the guides that the plugin holds, no other" '[ -n "$guides" ] && [ "$(sed -n "s/.*else \[\(.*\)\] as \$known | \.technologies.*/\1/p" "$FX/profile.sh" | tr -d "\" " | tr "," "\n" | sort | paste -sd, -)" = "$guides" ]'
ok "technologies: one hook for each, after a compaction alone" '[ "$(jq -r ".hooks.SessionStart[] | select(.matcher == \"compact\") | .hooks[].command" "$PLUG/hooks/hooks.json" | sed "s/.*restore //" | sort | paste -sd, -)" = "$guides" ]'
ok "step 2: found and given before the plan, a change of one sentence included" 'section 2 3 | flat | grep -qE "$TS declared.*$TS select <dir> places <dir>/plan-places.txt.*$TS give <dir>.*described in one sentence"'
ok "step 2: the files of the plan, each time that the list is written, carried findings included, before it is posted" 'section 2 3 | flat | grep -E "$TS select <dir> plan <dir>/plan-files.txt.*run-plan.sh post \\\$ARGUMENTS <continue" | grep -qF "after the last cycle"'
ok "step 2: what the plan says of it, and of a page that is not found" 'section 2 3 | flat | grep -F "\`Technology\`" | grep -F "not concerned" | grep -qF "is not relied on"'
ok "step 2: a package that cannot be read, and what is done once" 'section 2 3 | flat | grep -E "Exit .5.{0,200}once" | grep -qE "reason .failure"'
ok "step 4: a file outside the plan, before its edit" 'section 4 5 | flat | grep -qE "Before .{0,60}outside the plan.*$TS select <dir> edit"'
ok "step 6: the work tree first of all, main fetched, and what is late" 'section 6 7 | flat | grep -E "git fetch origin main.*$TS select <dir> work-tree.*profile.sh verify main" | grep -F "late" | grep -qF "head of"'
ok "step 7: the text of the technologies when diff-focus fails" 'section 7 8 | flat | grep -qE "$TS reviewers <dir>.*technology-reviewers.md"'
ok "step 9: after the rebase, before the push, and how the run stops" 'section 9 10 | flat | grep -E "$TS select <dir> rebased.*Push the branch alone" | grep -qE "Exit .8.{0,200}main-moved"'
ok "both inputs of the plan's review get it too" 'cycle | grep -qF "in step 2, the content of \`<dir>/technology-reviewers.md\`"'
ok "main-moved: said wherever it is defined" '(for f in stops.md declare-stop.sh attempts.sh; do flat < "$FX/$f" | tr -d "#" | tr -s " " | grep -qE "main-moved.{0,400}technolog" || { echo "  not in $f"; exit 1; }; done)'
ok "reviewer: knows this text too" 'flat < "$PLUG/agents/reviewer.md" | grep -qF "the technologies of the change"'
ok "after a compaction: SKILL.md says that it comes back" 'flat < "$FX/SKILL.md" | grep -qE "$TS give.{0,120}comes back"'
ok "design-bp and design: nothing of it" '! grep -rqE "technology\.sh|technologies/" "$PLUG/skills/design-bp" "$PLUG/skills/design"'
ok "README: 1.32.0, the key, its example, the order and the way back" 'grep -qF "| 1.32.0 |" "$ROOT/README.md" && grep -qF "## The technology a change is written in" "$ROOT/README.md" && grep -qF "\"technologies\": [" "$ROOT/README.md" && grep -F "| 1.32.0 |" "$ROOT/README.md" | grep -F "never before" | grep -qF "moves the pin back"'
# What a change weighs (atseandco/agent-delivery#83)
ok "step 3: the first measure, on the branch and before any change" 'section 3 4 | flat | grep -qE "Create the branch.*$TS measure before <dir>.*stops nothing"'
ok "step 6: the measure after the checks, at each one, then the output and its record" 'section 6 7 | flat | grep -E "$TS select <dir> work-tree.*profile.sh verify main.*$TS measure after <dir>.*measure.md.*Development server: errors read.*verified-diff.sh record" | grep -F "at every step 6" | grep -qF "Never raise a ceiling"'
ok "step 6: the development server is read before the measure, and what changes after it begins the step again" 'section 6 7 | flat | grep -E "when the product declares technologies and has a development server, open the pages.*$TS measure after <dir>" | grep -qF "Change nothing after this measure"'
ok "step 7: an input without the last table is refused" 'section 7 8 | flat | grep -qE "mark. refuses .{0,120}table of the measures"'
ok "step 9: the body holds the table and the line, checked before the pull request is opened" 'section 9 10 | flat | grep -qE "measure.md.{0,160}Development server.*$TS measured body <file>.*open nothing"'
ok "README: 1.34.0, the run that ends, and the key of the record (issue #90)" 'grep -F "| 1.34.0 |" "$ROOT/README.md" | grep -qF "pull_request_opened_at" && grep -qF "pr-checks.sh --now" "$ROOT/README.md" && ! grep -qF "waits for the checks in the background" "$ROOT/README.md"'
ok "README: 1.33.0, what the command must do, and the key of the record" 'grep -F "| 1.33.0 |" "$ROOT/README.md" | grep -qF "is now run" && grep -qF "### What a change weighs" "$ROOT/README.md" && grep -qF "standard input" "$ROOT/README.md" && grep -qF "guide_sha256" "$ROOT/README.md"'
ok "ADR-ORG-021: in the index, and the next number" 'grep -F "ADR-ORG-021-a-session-gets-the-knowledge-of-the-technology-it-writes.md" "$ROOT/docs/decisions/decisions-index.md" | grep -qF accepted && grep -qF "Next: ADR-ORG-022" "$ROOT/docs/decisions/decisions-index.md" && [ -f "$ROOT/docs/decisions/ADR-ORG-021-a-session-gets-the-knowledge-of-the-technology-it-writes.md" ]'
# Whether the foundations are enough, before a design (atseandco/agent-delivery#52)
FO="$PLUG/skills/design-bp/steps/foundations.md"; fo() { flat < "$FO" 2>/dev/null; }
ok "design-bp: the foundations come after the triage and before the split" 'part "## 2" "## 3" | flat | grep -qE "### Triage.*### The foundations.*foundations.md.*### The split"'
ok "foundations: no model, no question, nothing designed, no issue opened" 'fo | grep -F "call no model, ask the maintainer nothing" | grep -F "Never design what is missing" | grep -qF "Open no issue"'
ok "foundations: reuse first, and an absent rule is a question" 'fo | grep -E "Reuse first.*Extend.*only when reuse does not do" | grep -F "absent business rule" | grep -qF "is no foundation"'
ok "foundations: any later step comes back to it, and the next run goes on from there" 'flat < "$BK" | grep -F "whatever the step, go to" | grep -qF "foundations: to look at again" && fo | grep -F "Found missing later" | grep -qF "takes up the same mode"'
ok "design-bp: a recorded split taken up in a new directory gets its foundations before the brief" 'part "### The issues" "### Brief" | flat | grep -F "Whether it is this issue or another" | grep -qF "The foundations"'
ok "README: 1.28.0, the step, its record and the board" 'grep -qF "| 1.28.0 |" "$ROOT/README.md" && grep -qF "### The foundations" "$ROOT/README.md" && grep -qF "BP foundations" "$ROOT/README.md" && grep -qF "waits for a foundation" "$ROOT/README.md"'
ok "README: 1.29.0, the quota of the second reviewer, its thresholds as the file holds them" 'grep -qF "| 1.29.0 |" "$ROOT/README.md" && grep -qF "## What is left of the second reviewer" "$ROOT/README.md" && [ "$(jq -r "[.refuse, .warn, .beside] | map(\"\(.five_hours) | \(.week)\") | join(\";\")" "$PLUG/skills/fix-issue/codex-quota.json")" = "$(sed -n "s/^| \`\(refuse\|warn\|beside\)\`[^|]*| \([0-9]*\) | \([0-9]*\) |$/\2 | \3/p" "$ROOT/README.md" | paste -sd ";" -)" ]'
ok "README: 1.30.0, what the reviewer opened" 'grep -qF "| 1.30.0 |" "$ROOT/README.md" && grep -qF "\`readings\`" "$ROOT/README.md"'
ok "README: 1.31.0, a call without web, subagent or memory" 'grep -qF "| 1.31.0 |" "$ROOT/README.md" && grep -qF -e "--web-search disabled --no-subagents --no-read-memories" "$ROOT/README.md"'
ok "plugin.json: 1.34.0" '[ "$(jq -r .version "$PLUG/.claude-plugin/plugin.json")" = 1.34.0 ]'

echo "== $pass passed, $fail failed"
[ "$fail" -eq 0 ]
