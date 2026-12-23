#!/usr/bin/env bash
# Tests for check.sh (the design-bp skill, issue #12): the documents of a Business Process checked
# without a model. The documents have the shapes of two existing processes: rules titled inside or
# after the bold, a precision between a scenario's lines, several Given in one scenario, a table of
# scenario ranges, a reference to a section of a convention. Everything is built under mktemp -d.
#
#   bash plugins/agent-delivery/skills/design-bp/check.test.sh      # from the repository root
set -u
HERE="$(cd "$(dirname "$(realpath "$0")")" && pwd)"
S="$HERE/check.sh"
W="$(mktemp -d)"; trap 'rm -rf "$W"' EXIT
pass=0; fail=0
expect() { if [ "$2" = "$3" ]; then echo "PASS $1 (exit $3)"; pass=$((pass+1)); else echo "FAIL $1 (expected $2, got $3)"; fail=$((fail+1)); [ -f "$W/log" ] && tail -4 "$W/log" | sed 's/^/    /'; fi; }
ok() { if eval "$2"; then echo "PASS $1"; pass=$((pass+1)); else echo "FAIL $1"; fail=$((fail+1)); [ -f "$W/log" ] && tail -4 "$W/log" | sed 's/^/    /'; fi; }

P="$W/product"; git init -q -b main "$P"; git init -q --bare -b main "$W/origin.git"
G() { git -C "$P" -c user.name=t -c user.email=t@example.invalid "$@"; }
BP="docs/bp/BP-003-invite"; mkdir -p "$P/docs/bp/BP-001-found" "$P/docs/domain" "$P/docs/adr"
cat > "$P/docs/decisions.md" <<'X'
| ADR | Title | Status |
|-----|-------|--------|
| ADR-ONE | One | accepted; its section 2 superseded by ADR-TWO |
| ADR-OLD | Old | superseded by ADR-ONE |
| ADR-NEW | New | proposed |
X
echo '# old' > "$P/docs/adr/ADR-OLD-slug.md"
echo '# one' > "$P/docs/adr/ADR-ONE-slug.md"
# As in a real index: a table of prefixes, whose rows and headers begin a decision's file name too
printf '\n| Prefix | Domain | Folder |\n|---|---|---|\n| `ADR` | All | `docs/adr/` |\n' >> "$P/docs/decisions.md"
printf '# Naming\n\n## Aggregate identifiers\n\nText.\n\n## Audit & lifecycle\n' > "$P/docs/naming.md"
cat > "$P/docs/domain/access.md" <<'X'
---
id: domain-access
status: validated
validated_by: maint
validated_on: 2026-01-01
applies: [ADR-ONE]
---

# Access

## Invariants

- **INV-ACCESS-01** — One profile each.
- **INV-ACCESS-02** — One owner.
X
printf -- '---\nstatus: draft\n---\n# Draft\n\n## Idea\n' > "$P/docs/draft.md"
cat > "$P/docs/bp/BP-001-found/process.md" <<'X'
---
id: BP-001
title: Found
status: validated
validated_by: maint
validated_on: 2026-01-01
applies: [INV-ACCESS-01]
---

# BP-001

## Rules of this process

- **BP001-R1** — Anyone may found.
- **BP001-R2** — One at a time.
X
cat > "$P/docs/bp/BP-001-found/acceptance.md" <<'X'
---
id: BP-001-acceptance
status: validated
validated_by: maint
validated_on: 2026-01-01
applies: [BP-001]
---

# BP-001

**BP001-AC-01 — Founding**
- Given a person
- When they found
- Then it exists

**BP001-AC-02 — Gone later**
- Given a person
- When they wait
- Then nothing changes
X
G add -A; G commit -qm one
# BP001-R3 existed once, then was removed: its identifier is not free
printf '%s\n' '- **BP001-R3** — Removed later.' >> "$P/docs/bp/BP-001-found/process.md"; G commit -qam two
sed -i '/BP001-R3/d' "$P/docs/bp/BP-001-found/process.md"; G commit -qam three
G remote add origin "$W/origin.git"; G push -q origin main
jq -n '{schema: "agent-profile/1", repository: "o/r", logins: {agent: "bot", maintainer: "maint"},
  decisions_index: "docs/decisions.md", issues: {convention: "docs/naming.md", classification: "labels", labels: []},
  protected_paths: [{class: 7, patterns: ["docs/bp/**"]}], verification: [{paths: ["src/**"], commands: ["true"]}],
  run_bounds: {attempts_per_issue: 3, main_moved_free_stops_per_issue: 2, minutes_per_run: 180, minutes_per_codex_review: 15},
  business_process: {directory: "docs/bp", domain: "docs/domain", situations: ["no network"], forbidden_terms: ["PostgreSQL", "API", "push notification"]}}' > "$W/profile.json"
export AGENT_PROFILE="$W/profile.json" BP_TODAY=2026-02-03
unset CLAUDE_PROJECT_DIR

mkdir -p "$W/ref/$BP" "$W/ref/docs/domain"
cat > "$W/ref/$BP/process.md" <<'X'
---
id: BP-003
title: Invite someone
status: validated
validated_by: maint
validated_on: 2026-02-03
issue: 7
applies: [INV-ACCESS-01, ADR-ONE, BP-001, naming.md#aggregate-identifiers, naming.md#audit--lifecycle]
---

# BP-003 — Invite someone

Capital letters and the word rapid hold no forbidden term.

### TSK-1 — Invite

## Rules of this process

- **BP003-R1** — Only the owner invites (INV-ACCESS-02), as BP001-R1 says for founding.
  A second line of the same rule.
- **BP003-R2 — One pending invitation.** At most one is pending for a person.

## Decisions of this process

- **BP003-D1 — Duration.** An invitation lasts seven days.
X
cat > "$W/ref/$BP/acceptance.md" <<'X'
---
id: BP-003-acceptance
status: validated
validated_by: maint
validated_on: 2026-02-03
applies: [BP-003, INV-ACCESS-01]
---

# BP-003 — Acceptance

| Situation | Scenarios |
|---|---|
| Inviting | BP003-AC-01 to BP003-AC-03 |

## Inviting

**BP003-AC-01 — The owner invites**
- Given an owner, with a contact one
  character longer than usual
- When they invite Awa
- Then Awa receives it
- And one invitation is pending
- Given another owner
- When they invite Awa
- Then she has two

**BP003-AC-03 — A member cannot invite**
- Given a member
- When they try to invite Awa
- Then they are told only the owner may
- And Awa receives nothing

**BP003-AC-02 — Too late**
- Given an invitation of eight days (BP003-D1)
- When, signed in, Awa opens it
- Then, at once, she is told it has expired
X
jq -n '{rules: [
    {id: "BP003-R1", sources: ["Q1", "docs/domain/access.md#INV-ACCESS-02"], scenarios: ["BP003-AC-01", "BP003-AC-03"], not_covered: null},
    {id: "BP003-R2", sources: ["issue: \"invites someone\""], scenarios: [], not_covered: "seen only on the server"},
    {id: "BP003-D1", sources: ["Q2"], scenarios: ["BP003-AC-02"], not_covered: null}],
  answers: [{id: "Q1", rules: ["BP003-R1"], scenarios: [], why_none: null}, {id: "Q2", rules: ["BP003-D1"], scenarios: ["BP003-AC-02"], why_none: null}],
  situations: [{id: "S1", scenarios: ["BP003-AC-01"], out: null}, {id: "S2", scenarios: [], out: "no network: BP-009"}],
  scenarios: [{id: "BP003-AC-01", adds: "the ordinary case"}, {id: "BP003-AC-02", adds: "the delay"}, {id: "BP003-AC-03", adds: "the refusal"}]}' > "$W/trace.json"
view() { jq -n --arg k "$1" --arg b "$2" --argjson p "$3" '{mode: "write", issue: {number: 7, body: "An owner invites someone.", trusted: true}, pull: null,
  bp: {id: $b, kind: $k, paths: $p, branch: "b"}, situations: [{id: "S1", title: "sent"}, {id: "S2", title: "offline"}],
  questions: [{id: "Q1"}, {id: "Q2"}], answers: {Q1: {option: "a", text: null, url: "u1"}, Q2: {option: "b", text: null, url: "u2"}}}' > "$W/d/view.json"; }
fresh() { # the reference documents, in a clean tree
  rm -rf "$W/d"; mkdir "$W/d"; G reset -q --hard; G clean -fdq
  cp -r "$W/ref/." "$P/"; cp "$W/trace.json" "$W/t.json"; view new BP-003 '["'"$BP"'/process.md", "'"$BP"'/acceptance.md"]'
}
C() { (cd "$P" && bash "$S" "$W/d" "$W/t.json") > "$W/log" 2>&1; }

# ---- 1. what is accepted ---------------------------------------------------------------------
fresh; C; expect "documents of the shape of existing ones" 0 $?
ok "the trace, rendered" '[ "$(head -1 "$W/d/trace.md")" = "BP trace: BP-003" ] && grep -qF "seen only on the server" "$W/d/trace.md" && grep -qF "| BP003-D1 | Q2 | BP003-AC-02 |" "$W/d/trace.md"'
ok "what was checked is recorded" '[ "$(jq -r ".files[\"'"$BP"'/process.md\"]" "$W/d/checked.json")" = "$(sha256sum "$P/$BP/process.md" | cut -d" " -f1)" ]'
ok "nothing changed in the tree but the documents" '[ "$(G status --porcelain -uall | wc -l)" = 2 ]'

# ---- 2. what is refused, naming the line -----------------------------------------------------
line() { grep -nF -- "$2" "$P/$1" | head -1 | cut -d: -f1; }
bad() { # name, file (process|acceptance), sed expression, text that locates the line after it, text of the reason
  fresh; sed -i "$3" "$P/$BP/$2.md"; C; local rc=$? n; n="$(line "$BP/$2.md" "$4")"
  if [ "$rc" = 8 ] && grep -F -- "$BP/$2.md:$n:" "$W/log" | grep -qiF -- "$5"; then echo "PASS refused: $1, line $n named"; pass=$((pass+1))
  else echo "FAIL refused: $1 (exit $rc, line $n)"; fail=$((fail+1)); head -4 "$W/log" | sed 's/^/    /'; fi
  [ ! -f "$W/d/checked.json" ] || { echo "FAIL refused documents recorded as checked"; fail=$((fail+1)); }
}
bad "a draft header" process 's/^status: validated/status: draft/' "status: draft" "status"
bad "validated by another" process 's/^validated_by: maint/validated_by: bot/' "validated_by: bot" "maint"
bad "validated on another day" acceptance 's/^validated_on: .*/validated_on: 2026-02-01/' "validated_on: 2026-02-01" "2026-02-03"
bad "an id that is not the folder's" acceptance 's/^id: .*/id: BP-004-acceptance/' "id: BP-004" "BP-003-acceptance"
bad "a missing header key" process '/^applies:/d' "---" "applies"
bad "a rule twice" process 's/BP003-R2 —/BP003-R1 —/' "BP003-R1 — One" "BP003-R1"
bad "a malformed identifier" process 's/BP003-R2 —/BP3-R2 —/' "BP3-R2" "malformed"
bad "a rule of another process" process 's/BP003-R2 —/BP001-R2 —/' "BP001-R2 — One" "BP001-R2"
bad "a scenario twice" acceptance 's/BP003-AC-02 — /BP003-AC-01 — /' "BP003-AC-01 — Too" "BP003-AC-01"
bad "a scenario of one digit" acceptance 's/BP003-AC-02 — /BP003-AC-2 — /' "BP003-AC-2 " "malformed"
bad "a scenario without When" acceptance '/^- When they try/d' "BP003-AC-03 — " "When"
bad "a scenario without Then" acceptance '/^- Then, at once/d' "BP003-AC-02 — " "Then"
bad "a scenario without Given" acceptance '/^- Given a member/d' "BP003-AC-03 — " "Given"
bad "a scenario without identifier" acceptance 's/^\*\*BP003-AC-03 — .*/**A member cannot invite**/' "**A member cannot" "identifier"
bad "a citation of a rule that does not exist" acceptance 's/(BP003-D1)/(BP003-D4)/' "BP003-D4" "BP003-D4"
bad "an inactive reference" process 's/ADR-ONE, /ADR-OLD, /' "applies:" "ADR-OLD"
bad "a proposed reference" process 's/ADR-ONE, /ADR-NEW, /' "applies:" "ADR-NEW"
bad "an absent reference" process 's/ADR-ONE, /ADR-NONE, /' "applies:" "ADR-NONE"
bad "an absent invariant" acceptance 's/INV-ACCESS-01\]/INV-ACCESS-09]/' "applies:" "INV-ACCESS-09"
bad "an absent section" process 's/#aggregate-identifiers/#nowhere/' "applies:" "naming.md#nowhere"
bad "a forbidden term" process 's/^  A second line.*/  A row in postgresql./' "postgresql" "PostgreSQL"
bad "a forbidden term of two words" acceptance 's/^- And Awa receives nothing/- And Awa gets no Push Notification/' "Push Notification" "push notification"

# ---- 3. the trace -----------------------------------------------------------------------------
untraced() { # name, jq filter on the trace, texts the reason holds
  fresh; jq "$2" "$W/trace.json" > "$W/t.json"; C; local rc=$? name="$1" t miss=""; shift 2
  for t in "$@"; do grep -F "check: FAIL" "$W/log" | grep -qF -- "$t" || miss="$miss $t"; done
  if [ "$rc" = 8 ] && [ -z "$miss" ]; then echo "PASS refused: $name"; pass=$((pass+1)); else echo "FAIL refused: $name (exit $rc, not named:$miss)"; fail=$((fail+1)); head -4 "$W/log" | sed 's/^/    /'; fi
}
R2="$BP/process.md:$(grep -n 'BP003-R2' "$W/ref/$BP/process.md" | cut -d: -f1):"
untraced "a rule without a source" '.rules[1].sources = []' "$R2" "BP003-R2"
untraced "a rule absent from the trace" 'del(.rules[1])' "$R2"
untraced "a source that does not exist" '.rules[1].sources = ["docs/none.md#x"]' "$R2" "docs/none.md"
untraced "a source without its section" '.rules[1].sources = ["docs/naming.md"]' "docs/naming.md"
untraced "a source whose section does not exist" '.rules[1].sources = ["docs/naming.md#INV-ACCESS-01"]' "docs/naming.md#INV-ACCESS-01"
untraced "a draft as a source" '.rules[1].sources = ["docs/draft.md#idea"]' "docs/draft.md" "draft"
fresh; jq '.rules[1].sources = ["docs/adr/ADR-ONE-slug.md#one"]' "$W/trace.json" > "$W/t.json"
C; expect "an active decision as a source, whatever other rows the index holds" 0 $?
untraced "a superseded decision as a source" '.rules[1].sources = ["docs/adr/ADR-OLD-slug.md#old"]' "ADR-OLD"
untraced "the new document as its own source" '.rules[1].sources = ["'"$BP"'/process.md#BP003-R2"]' "BP003-R2"
untraced "words the issue does not hold" '.rules[1].sources = ["issue: \"invites everyone\""]' "invites everyone"
untraced "a question that was not asked" '.rules[1].sources = ["Q7"]' "Q7"
untraced "a rule neither covered nor explained" '.rules[1].not_covered = null' "$R2"
untraced "a scenario that does not exist" '.rules[0].scenarios += ["BP003-AC-09"]' "BP003-AC-09"
untraced "an answer absent from the trace" 'del(.answers[1])' "Q2"
untraced "an answer that nothing carries" '.answers[1] |= (.rules = [] | .scenarios = [])' "Q2"
untraced "a situation without a scenario nor a reason" '.situations[1].out = null' "S2" "offline"
untraced "a situation absent from the trace" 'del(.situations[0])' "S1"
untraced "a scenario that does not say what it adds" '.scenarios[1].adds = " "' "BP003-AC-02"
untraced "a scenario absent from the trace" 'del(.scenarios[2])' "BP003-AC-03"
untraced "two scenarios that add the same thing" '.scenarios[2].adds = "The delay."' "BP003-AC-02" "BP003-AC-03"
untraced "a traced scenario that does not exist" '.scenarios += [{id: "BP003-AC-09", adds: "x"}]' "BP003-AC-09"
untraced "a proposed choice that does not exist, as a source" '.rules[1].sources = ["P9"]' "P9"
proposed() { fresh; jq --argjson c "$1" '.proposed = [{id: "P1", title: "left out", choice: "no list", change: $c}]' "$W/d/view.json" > "$W/v"; cp "$W/v" "$W/d/view.json"; jq '.rules[1].sources = ["P1"]' "$W/trace.json" | jq "${2:-.}" > "$W/t.json"; C; }
proposed null; expect "a proposed choice, as a source" 0 $?
proposed '{"reason": "it refuses the choice"}'; expect "one that waits for the maintainer is no source" 8 $?
proposed '{"text": "a list"}'; expect "one that the maintainer changed, carried nowhere" 8 $?
ok "named" 'grep -F "check: FAIL" "$W/log" | grep -qF "P1"'
proposed '{"text": "a list"}' '.answers += [{id: "P1", rules: ["BP003-R2"], scenarios: [], why_none: null}]'; expect "carried by its rule" 0 $?
ok "the trace shows his words" 'grep -qE "P1.*a list" "$W/d/trace.md"'
ok "and what each scenario adds" 'grep -qF "| BP003-AC-02 | the delay |" "$W/d/trace.md"'
fresh; jq '.issue.trusted = false'  "$W/d/view.json" > "$W/v"; cp "$W/v" "$W/d/view.json"; C; expect "words of an issue that no trusted login wrote" 8 $?
from_parent() { # <parent trusted> <words>: the issue is the agent's, opened from another one
  fresh; jq --argjson t "$1" '.issue.trusted = false | .parent = {number: 5, body: "Someone leaves\nthe company.", trusted: $t}' "$W/d/view.json" > "$W/v"; cp "$W/v" "$W/d/view.json"
  jq --arg s "issue: \"$2\"" '.rules[1].sources = [$s]' "$W/trace.json" > "$W/t.json"; C; }
from_parent true "Someone leaves the company."; expect "the maintainer's words in the issue the split came from" 0 $?
from_parent true "invites someone"; expect "not those of the issue the agent opened" 8 $?
from_parent false "Someone leaves the company."; expect "nor when the agent wrote that issue too" 8 $?
worded() { # <words>: the trace names them as the source of BP003-R2; two comments of the maintainer
  fresh; jq '.words = [{url: "u3", text: "An ended access\n  never comes back."}, {url: "u4", text: "Leave out\n\u0001\nthe owners."}]' "$W/d/view.json" > "$W/v"; cp "$W/v" "$W/d/view.json"
  jq --arg s "comment: \"$1\"" '.rules[1].sources = [$s]' "$W/trace.json" > "$W/t.json"; C; }
worded "An ended access never comes back."; expect "the maintainer's words in a comment, as a source" 0 $?
ok "the trace shows them" 'grep -qF "comment: \"An ended access never comes back.\"" "$W/d/trace.md"'
worded "An ended access may come back."; expect "words that no comment of the maintainer holds" 8 $?
ok "named" 'grep -F "check: FAIL" "$W/log" | grep -F "BP003-R2" | grep -qF "may come back"'
worded "comes back. Leave out"; expect "words joined from two comments" 8 $?
worded "Leave out the owners."; expect "words joined over a quoted line" 8 $?
worded ""; expect "no words" 8 $?
fresh; jq '.rules[1].sources = ["comment: \"An ended access\""]' "$W/trace.json" > "$W/t.json"; C; expect "no comment at all" 8 $?
fresh; jq '.answers.Q2 = {reason: "no option z"}' "$W/d/view.json" > "$W/v"; cp "$W/v" "$W/d/view.json"; C; expect "a source that is an unanswered question" 8 $?

# ---- 4. a change to an existing process, and to a domain file ----------------------------------
F="docs/bp/BP-001-found"
change() { # the change on the documents of BP-001, as sed expressions on process.md and access.md
  fresh; rm -rf "${P:?}/docs/bp/BP-003-invite"; view change BP-001 '["'"$F"'/process.md", "'"$F"'/acceptance.md", "docs/domain/access.md"]'
  sed -i "s/^validated_on: .*/validated_on: 2026-02-03/" "$P/$F/process.md" "$P/$F/acceptance.md" "$P/docs/domain/access.md"
  sed -i "$1" "$P/$F/process.md"; sed -i "${2:-}" "$P/docs/domain/access.md"
  jq -n '{rules: [{id: "BP001-R1", sources: ["'"$F"'/process.md#BP001-R1"], scenarios: ["BP001-AC-01"], not_covered: null},
      {id: "BP001-R2", sources: ["Q1", "Q2"], scenarios: ["BP001-AC-02"], not_covered: null}],
    answers: [{id: "Q1", rules: ["BP001-R2"], scenarios: [], why_none: null}, {id: "Q2", rules: [], scenarios: [], why_none: "it confirms what holds"}],
    situations: [{id: "S1", scenarios: ["BP001-AC-01"], out: null}, {id: "S2", scenarios: [], out: "elsewhere"}],
    scenarios: [{id: "BP001-AC-01", adds: "founding"}, {id: "BP001-AC-02", adds: "waiting"}]}' > "$W/t.json"; }
change 's/One at a time/Two at a time/'; C; expect "a change: an unchanged rule is its own source" 0 $?
change 's/Anyone may found/Nobody may found/'; C; expect "a changed rule is not its own source" 8 $?
ok "named" 'grep -F "check: FAIL" "$W/log" | grep -qF "BP001-R1"'
change 's/^- \*\*BP001-R2\*\*/- **BP001-R3**/'; jq '.rules[1].id = "BP001-R3" | .answers[0].rules = ["BP001-R3"]' "$W/t.json" > "$W/v"; cp "$W/v" "$W/t.json"; C; expect "an identifier removed once is not used again" 8 $?
ok "named, with its line" 'grep -F "$F/process.md:$(line "$F/process.md" "BP001-R3"):" "$W/log" | grep -qi "reused"'
change '' '$a - **INV-ACCESS-03** — A new one.'; C; expect "a new invariant is traced too" 8 $?
ok "named" 'grep -F "check: FAIL" "$W/log" | grep -qF "INV-ACCESS-03"'
jq '.rules += [{id: "INV-ACCESS-03", sources: ["Q1"], scenarios: [], not_covered: "held by BP-004"}]' "$W/t.json" > "$W/v"; cp "$W/v" "$W/t.json"; C; expect "traced, it passes" 0 $?

echo "== $pass passed, $fail failed"
[ "$fail" -eq 0 ]
