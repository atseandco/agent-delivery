#!/usr/bin/env bash
# Tests for check-contract.sh (the design-bp skill, issue #19): the software contract of a Business
# Process checked without a model. The contract has the shape of two existing ones: numbered sections,
# one table of guarantors for the invariants and one for the scenarios, marks of the client's parts, an
# unnumbered last section. Everything is built under mktemp -d.
#
#   bash plugins/agent-delivery/skills/design-bp/check-contract.test.sh      # from the repository root
set -u
HERE="$(cd "$(dirname "$(realpath "$0")")" && pwd)"
S="$HERE/check-contract.sh"
W="$(mktemp -d)"; trap 'rm -rf "$W"' EXIT
pass=0; fail=0
expect() { if [ "$2" = "$3" ]; then echo "PASS $1 (exit $3)"; pass=$((pass+1)); else echo "FAIL $1 (expected $2, got $3)"; fail=$((fail+1)); [ -f "$W/log" ] && tail -4 "$W/log" | sed 's/^/    /'; fi; }
ok() { if eval "$2"; then echo "PASS $1"; pass=$((pass+1)); else echo "FAIL $1"; fail=$((fail+1)); [ -f "$W/log" ] && tail -4 "$W/log" | sed 's/^/    /'; fi; }

P="$W/product"; git init -q -b main "$P"; git init -q --bare -b main "$W/origin.git"
G() { git -C "$P" -c user.name=t -c user.email=t@example.invalid "$@"; }
BP="docs/bp/BP-003-invite"; F="$BP/contract.md"; mkdir -p "$P/$BP" "$P/docs/domain" "$P/docs/adr" "$P/src/access"
printf '| ADR | Title | Status |\n|---|---|---|\n| ADR-ARCH-001 | One | accepted; its section 2 superseded by ADR-ARCH-003 |\n| ADR-ARCH-002 | Old | superseded by ADR-ARCH-001 |\n| ADR-ARCH-003 | New | proposed |\n' > "$P/docs/decisions.md"
printf '# Naming\n\n## Aggregate identifiers\n\nText.\n' > "$P/docs/naming.md"; echo x > "$P/src/access/store.cs"
header() { printf -- '---\nid: %s\ntitle: T\nstatus: validated\nvalidated_by: %s\nvalidated_on: %s\napplies: [%s]\n---\n\n' "$1" "$2" "$3" "$4"; }
{ header domain-access maint 2026-01-01 ADR-ARCH-001; printf -- '- **INV-ACCESS-01** — One profile each.\n- **INV-ACCESS-02** — One owner.\n- **INV-ACCESS-03** — One name.\n'; } > "$P/docs/domain/access.md"
{ header BP-003 maint 2026-01-01 "INV-ACCESS-01, INV-ACCESS-02"; printf '### TSK-1 — Invite\n\n- **BP003-R1** — Only the owner invites.\n- **BP003-D1 — Duration.** Seven days.\n'; } > "$P/$BP/process.md"
{ header BP-003-acceptance maint 2026-01-01 BP-003
  for i in 01 02 03; do printf '**BP003-AC-%s — Scenario %s**\n- Given a\n- When b\n- Then c\n\n' "$i" "$i"; done; } > "$P/$BP/acceptance.md"
G add -A; G commit -qm one; G remote add origin "$W/origin.git"; G push -q origin main
jq -n '{schema: "agent-profile/1", repository: "o/r", logins: {agent: "bot", maintainer: "maint"},
  decisions_index: "docs/decisions.md", issues: {convention: "docs/naming.md", classification: "labels", labels: []},
  protected_paths: [{class: 7, patterns: ["docs/bp/**"]}], verification: [{paths: ["src/**"], commands: ["true"]}],
  run_bounds: {attempts_per_issue: 3, main_moved_free_stops_per_issue: 2, minutes_per_run: 180, minutes_per_codex_review: 15},
  business_process: {directory: "docs/bp", domain: "docs/domain", situations: ["no network"], forbidden_terms: ["PostgreSQL"]}}' > "$W/profile.json"
export AGENT_PROFILE="$W/profile.json" BP_TODAY=2026-02-03
unset CLAUDE_PROJECT_DIR

{ header BP-003-contract "agreement of the two reviewers" 2026-02-03 "INV-ACCESS-01, INV-ACCESS-02, ADR-ARCH-001, naming.md#aggregate-identifiers"
cat <<'X'
# BP-003 — Contract

ADR-ARCH-002 is history here.

## 1. Owner and boundary

- Access owns the invitation, in `src/access/store.cs`, and in a new file, `src/access/invitation.cs`.

## 2. Interfaces

An invitation lasts as BP003-D1 says.
Its end is computed when it is read, by the
injected clock.

### 2.1 Signed out

Nothing.

## 3. Guarantors

### Invariants

| Invariant | Guarantor in production | Proof |
|---|---|---|
| INV-ACCESS-01 | The unique key \| the policies | Integration |
| INV-ACCESS-02 | The deferred key | Domain, Integration |

### Scenarios

| Scenario | Guarantor in production | Proof |
|---|---|---|
| BP003-AC-01 | The unit of work of §2 (BP003-R1) | Integration; Client (both) |
| BP003-AC-02 | As AC-01 | Client (field) |
| BP003-AC-03 | The clock | Domain |

## 4. Open points

- How long an ended invitation is kept.

## 5. Verification

```bash
make test
```

## References

- ADR-ARCH-001: `docs/decisions.md`
X
} > "$W/contract.md"
jq -n '{questions: [{id: "T1", section: "§2", words: "Its end is computed when it is read, by the injected clock."},
  {id: "T2", section: "§4", words: "How long an ended invitation is kept.", open: true}], new: ["src/access/invitation.cs"]}' > "$W/trace.json"
fresh() { rm -rf "$W/d"; mkdir "$W/d"; G reset -q --hard "${1:-main}"; G clean -fdq; cp "$W/contract.md" "$P/$F"; cp "$W/trace.json" "$W/t.json"
  jq -n --arg f "$F" '{mode: "done", bp: null, contract: {id: "BP-003", state: "write", path: $f, paths: [$f], pull: null, technical: [{id: "T1", text: "when it ends"}, {id: "T2", text: "how long it is kept"}]}}' > "$W/d/view.json"; }
C() { (cd "$P" && bash "$S" "$W/d" "$W/t.json") > "$W/log" 2>&1; }

# ---- 1. what is accepted ---------------------------------------------------------------------
fresh; C; expect "a contract of the shape of existing ones" 0 $?
ok "the trace, rendered, with its last line" 'head -1 "$W/d/contract-trace.md" | grep -qxF "BP contract trace: BP-003" && grep -qE "^\| T1\. when it ends \| §2 \|" "$W/d/contract-trace.md" && tail -1 "$W/d/contract-trace.md" | grep -qE "^<!-- design-bp: .* -->$"'
ok "an open point is said to be open" 'grep -E "^\| T2" "$W/d/contract-trace.md" | grep -qi "open"'
ok "what was checked is recorded" '[ "$(jq -r ".files[\"'"$F"'\"]" "$W/d/contract-checked.json")" = "$(sha256sum "$P/$F" | cut -d" " -f1)" ]'
ok "what is not checked is said" 'grep -qi "not checked" "$W/d/contract-check.log"'
ok "the documents' own check is not touched" '[ ! -e "$W/d/checked.json" ] && [ ! -e "$W/d/trace.md" ]'

# ---- 2. what is refused, naming the line -----------------------------------------------------
bad() { # name, sed expression on the contract, text of the line named ("" : line 1), text of the reason
  fresh; sed -i "$2" "$P/$F"; C; local rc=$? n=1; [ -z "$3" ] || n="$(grep -nF -- "$3" "$P/$F" | head -1 | cut -d: -f1)"
  if [ "$rc" = 8 ] && grep -F -- "$F:$n:" "$W/log" | grep -qiF -- "$4" && [ ! -e "$W/d/contract-checked.json" ]; then echo "PASS refused: $1, line $n named"; pass=$((pass+1))
  else echo "FAIL refused: $1 (exit $rc, line $n)"; fail=$((fail+1)); head -4 "$W/log" | sed 's/^/    /'; fi; }
bad "a draft header" 's/^status: validated/status: draft/' "status: draft" "status"
bad "an id that is not the contract's" 's/^id: .*/id: BP-003/' "id: BP-003" "BP-003-contract"
bad "nobody who validates" 's/^validated_by: .*/validated_by:/' "validated_by:" "validated_by"
bad "a new contract dated another day" 's/^validated_on: .*/validated_on: 2026-02-01/' "validated_on:" "2026-02-03"
bad "an inactive decision applied" 's/, ADR-ARCH-001,/, ADR-ARCH-002,/' "applies:" "ADR-ARCH-002"
bad "a proposed decision applied" 's/, ADR-ARCH-001,/, ADR-ARCH-003,/' "applies:" "ADR-ARCH-003"
bad "an absent decision applied" 's/, ADR-ARCH-001,/, ADR-ARCH-009,/' "applies:" "ADR-ARCH-009"
bad "an absent section applied" 's/#aggregate-identifiers/#nowhere/' "applies:" "nowhere"
bad "an applies that deliver-bp would not read" 's/^applies: \[/applies:[/' "applies:[" "applies"
bad "an invariant of the process forgotten in applies" 's/INV-ACCESS-01, INV-ACCESS-02,/INV-ACCESS-01,/' "applies:" "INV-ACCESS-02"
bad "a scenario without a guarantor" '/^| BP003-AC-02 /d' "" "BP003-AC-02"
bad "a scenario named twice" 's/^| BP003-AC-03 .*/&\n| BP003-AC-01 | Again | Domain |/' "| BP003-AC-01 | Again" "BP003-AC-01"
bad "an invariant without a guarantor" '/^| INV-ACCESS-02 /d' "" "INV-ACCESS-02"
bad "an empty guarantor" 's/^| BP003-AC-03 | The clock/| BP003-AC-03 | — /' "| BP003-AC-03" "guarantor"
bad "a placeholder as a proof" 's/| The clock | Domain/| The clock | TBD/' "| BP003-AC-03" "proof"
bad "a row without a proof" 's/^| BP003-AC-03 .*/| BP003-AC-03 | The clock |/' "| BP003-AC-03" "proof"
bad "an identifier that deliver-bp would not read in its row" 's/^| BP003-AC-03 /| **BP003-AC-03** /' "| **BP003-AC-03" "alone"
bad "a rule that does not exist" 's/BP003-R1/BP003-R7/' "BP003-R7" "BP003-R7"
bad "a scenario that does not exist" 's/^| BP003-AC-03 .*/&\n| BP003-AC-09 | x | Domain |/' "| BP003-AC-09" "BP003-AC-09"
bad "a short scenario that does not exist" 's/As AC-01/As AC-08/' "As AC-08" "AC-08"
bad "an invariant that does not exist" 's/^Nothing\.$/Nothing (INV-ACCESS-09)./' "INV-ACCESS-09" "INV-ACCESS-09"
bad "a decision that does not exist" 's/^Nothing\.$/Nothing (ADR-ARCH-077)./' "ADR-ARCH-077" "ADR-ARCH-077"
bad "a decision of an unknown family" 's/^Nothing\.$/Nothing (ADR-SEC-001)./' "ADR-SEC-001" "ADR-SEC-001"
bad "a section number twice" 's/^## 4\. /## 3. /' "## 3. Open" "3"
bad "a section number missing" 's/^## 5\. /## 6. /' "## 6. " "6"
bad "a numbered section that deliver-bp would not read" 's/^## 4\. /## 4 /' "## 4 Open" "deliver"
bad "a mark that deliver-bp would not read" 's/Client (field)/client(field)/' "client(field)" "mark"
bad "a path that is not there, and is not said to be new" 's#src/access/store.cs#src/access/stor.cs#' "stor.cs" "src/access/stor.cs"
bad "a path of the machine" 's#^Nothing\.$#In /home/someone/x.#' "/home/someone" "machine"
bad "a path of another machine" 's#^Nothing\.$#In C:\\Users\\x.#' 'C:\Users' "machine"
bad "a task list" 's/^Nothing\.$/- [ ] write the store/' "- [ ]" "plan"

# ---- 3. the technical questions ---------------------------------------------------------------
lost() { # name, jq filter on the trace, text named
  fresh; jq "$2" "$W/trace.json" > "$W/t.json"; C; local rc=$?
  if [ "$rc" = 8 ] && grep -F "check: FAIL" "$W/log" | grep -qF -- "$3"; then echo "PASS refused: $1"; pass=$((pass+1)); else echo "FAIL refused: $1 (exit $rc)"; fail=$((fail+1)); head -4 "$W/log" | sed 's/^/    /'; fi; }
lost "a technical question lost" 'del(.questions[1])' "T2 (how long it is kept)"
lost "one answered twice" '.questions += [.questions[0]]' "T1"
lost "one that was not asked" '.questions += [.questions[0] | .id = "T7"]' "T7"
lost "an answer in a section that does not exist" '.questions[0].section = "§8"' "§8"
lost "an answer whose words the section does not hold" '.questions[0].words = "Its end is stored."' "Its end is stored"
lost "an answer whose words are in another section" '.questions[0].section = "§1"' "§1"
lost "an open point that the contract does not name" '.questions[1].words = "How it is erased."' "How it is erased"
lost "an answer without words" '.questions[0].words = " "' "T1"
lost "something new that exists already" '.new += ["src/access/store.cs"]' "src/access/store.cs"
fresh; sed -i 's/^Nothing\.$/The clock of the host./' "$P/$F"; jq '.questions[0] = {id: "T1", section: "§2.1", words: "The clock of the host."}' "$W/trace.json" > "$W/t.json"; C; expect "an answer in a subsection" 0 $?
echo '[]' > "$W/t.json"; C; expect "a trace of another form" 2 $?

# ---- 4. a change to an existing contract ------------------------------------------------------
fresh; G checkout -q -b had; G add -A; G commit -qm contract; G push -q origin had:main; G fetch -q origin
fresh had; echo '
More.' >> "$P/$F"; BP_TODAY=2026-05-05 C; expect "an existing contract keeps the day it bears" 0 $?
fresh had; sed -i '/^## 4\./,/^## 5\./{/^## 5\./!d}; s/^## 5\. /## 4. /' "$P/$F"; jq '.questions[1] = (.questions[0] | .id = "T2")' "$W/trace.json" > "$W/t.json"; C; expect "a section that is gone from an existing contract" 8 $?
ok "named: issues cite its sections by number" 'grep -qF "§5" "$W/log"'

# ---- 5. a contract read as it is, without a run ------------------------------------------------
fresh had; sed -i 's/As AC-01/As AC-08/' "$P/$F"; (cd "$P" && bash "$S" --read BP-003) > "$W/log" 2>&1; expect "read only: what it finds" 8 $?
ok "the defect, and what is left out" 'grep -qF "AC-08" "$W/log" && grep -qi "technical questions" "$W/log"'
ok "nothing is written" '[ "$(G status --porcelain | wc -l)" = 1 ] && [ "$(ls "$W/d")" = view.json ]'
(cd "$P" && bash "$S" --read BP-009) > "$W/log" 2>&1; expect "read only: no such process" 2 $?

# ---- 6. a decision record written with the contract ---------------------------------------------
fresh; mkdir -p "$P/docs/adr"; echo '# ADR-ARCH-004' > "$P/docs/adr/ADR-ARCH-004-x.md"; jq '.contract.paths += ["docs/adr/ADR-ARCH-004-x.md", "docs/decisions.md"]' "$W/d/view.json" > "$W/v"; cp "$W/v" "$W/d/view.json"
sed -i 's/ADR-ARCH-001, naming/ADR-ARCH-001, ADR-ARCH-004, naming/' "$P/$F"; C; expect "its row is missing from the index" 8 $?
echo '| ADR-ARCH-004 | Four | accepted |' >> "$P/docs/decisions.md"; C; expect "with its row, it is applied" 0 $?
ok "it is recorded with the contract" '[ "$(jq ".files | length" "$W/d/contract-checked.json")" = 3 ]'
rm "$P/docs/adr/ADR-ARCH-004-x.md"; C; expect "a file that was named and is not written" 8 $?

echo "== $pass passed, $fail failed"
[ "$fail" -eq 0 ]
