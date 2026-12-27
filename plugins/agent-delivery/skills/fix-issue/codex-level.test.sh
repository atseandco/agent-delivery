#!/usr/bin/env bash
# Tests for codex-level.sh and codex-levels.json (issue #41): the level of each call to Codex, found by review.sh from the
# call's name and from files, and what the call's record keeps. Every call goes through `review.sh codex` or `review.sh ask`,
# in a product repository built at runtime, with a stub in place of Codex. The real ajv-cli reads the outputs.
#
#   bash plugins/agent-delivery/skills/fix-issue/codex-level.test.sh      # from the repository root
set -u
HERE="$(cd "$(dirname "$(realpath "$0")")" && pwd)"
R="$HERE/review.sh"
W="$(mktemp -d)"; trap 'rm -rf "$W"' EXIT
# The parts run side by side, each in a process and a product of its own; one alone: codex-level.test.sh <part>
if [ $# -eq 0 ]; then
  parts="table second critical unread file answers"
  for p in $parts; do bash "$0" "$p" > "$W/$p.out" 2>&1 & done; wait
  for p in $parts; do grep -v '^== ' "$W/$p.out"; tail -1 "$W/$p.out" | grep -q '^== ' || echo "FAIL the part $p did not end"; done > "$W/all"
  cat "$W/all"; passed="$(grep -c '^PASS' "$W/all")"; failed="$(grep -c '^FAIL' "$W/all")"
  echo "== $passed passed, $failed failed"; [ "$failed" -eq 0 ]; exit
fi
part() { [ "$PART" = "$1" ]; }; PART="$1"
export RUN_LOG_DIR="$W/runlog" TMPDIR="$W/tmp"; mkdir -p "$TMPDIR" "$W/bin"
unset CLAUDE_PROJECT_DIR AGENT_PROFILE
pass=0; fail=0
ok() { if eval "$2"; then echo "PASS $1"; pass=$((pass+1)); else echo "FAIL $1"; fail=$((fail+1)); [ ! -f "$W/log" ] || grep -E "^(codex: level|review.sh:|codex: UNAV)" "$W/log" | sed 's/^/    /'; fi; }
expect() { ok "$1 (exit $2)" "[ $2 = $3 ]"; }

# ---- the product: a critical area, a sensitive one, a protected path, and the rest ------------------------------------
P="$W/product"; git init -q -b main "$P"; mkdir -p "$P"/{auth,billing,infra,docs,.claude}
for f in auth/door.ts billing/pay.ts infra/a.tf docs/a.md; do seq -f "$f line %g" 5 > "$P/$f"; done
printf '.claude/logs/\n' > "$P/.gitignore"
jq -n '{schema: "agent-profile/1", repository: "o/r", logins: {agent: "bot", maintainer: "maint"}, decisions_index: "docs/a.md",
  issues: {convention: "docs/a.md", classification: "labels", labels: []}, protected_paths: [{class: 9, patterns: ["infra/**"]}],
  verification: [{paths: ["**"], commands: ["true"]}],
  run_bounds: {attempts_per_issue: 3, main_moved_free_stops_per_issue: 2, minutes_per_run: 180, minutes_per_codex_review: 15},
  sensitive_areas: [{paths: ["auth/**"], stake: "who is let in"}, {paths: ["billing/**"], stake: "what is paid"}],
  critical_areas: [{paths: ["auth/**"], stake: "who is let in"}]}' > "$P/.claude/agent-profile.json"
git -C "$P" add -A; git -C "$P" -c user.name=t -c user.email=t@example.com commit -qm init; git -C "$P" switch -qc work
back() { git -C "$P" switch -q work; git -C "$P" reset -q --hard main; git -C "$P" clean -qfd; }

# Codex prints what it was asked, as the real one does, unless the test says otherwise in $W/prints (a header) or $W/rerouted
cat > "$W/bin/codex" <<STUB
#!/usr/bin/env bash
case "\$1" in --version) echo "codex-cli 9.8.7"; exit;; login) echo "Logged in using ChatGPT"; exit;; app-server) exit 1;; esac   # it serves no quota: codex-quota.sh then says "not known"
echo call >> "$W/calls"; printf '%s\n' "\$@" > "$W/args"; cat > "$W/stdin"; out=""; model=""; effort=""
while [ \$# -gt 0 ]; do case "\$1" in -o) out="\$2";; -m|--model) model="\$2";; --effort) effort="\$2";; esac; shift; done
if [ -e "$W/prints" ]; then cat "$W/prints" >&2; else printf 'OpenAI Codex v9.8.7\n--------\nmodel: %s\nreasoning effort: %s\n--------\nuser\n' "\$model" "\$effort" >&2; fi
# what the reviewer reads goes to stderr too, and is not the header
printf 'exec\nmodel: from-a-file\nreasoning effort: from-a-file\n' >&2
[ ! -e "$W/rerouted" ] || cat "$W/rerouted" >&2
if [ -e "$W/refuses" ]; then echo "ERROR: The '\$model' model is not supported when using Codex with a ChatGPT account." >&2; exit 1; fi
jq --argjson m "\$(grep -xE 'read-marker-[0-9]{10}' "$W/stdin" | jq -R . | jq -s .)" 'if has("read_markers") then .read_markers = \$m else . end' "$W/answer.json" > "\$out"
printf 'tokens used\n1,234\n' >&2
STUB
chmod +x "$W/bin/codex"

# ---- outputs, calls ----------------------------------------------------------------------------------------------------
output() { # <blocking: [[priority, location]]> [<resolutions: [id]>]
  jq -n --argjson b "$1" --argjson r "${2:-[]}" '{verdict: (if $b == [] then "approve" else "block" end), summary: "s",
    blocking_findings: [$b[] | {title: "t", detail: "d", location: .[1], evidence: {source: "input", quote: (.[2] // "words that nobody wrote")},
      basis: {kind: "requirement", reference: "r"}, priority: .[0], trigger: "t", consequence: "c", regression: false, recommendation: "x", escalation: null}],
    verification_obligations: [], resolutions: [$r[] | {finding_id: ., status: "resolved", evidence: "e"}], non_blocking_findings: [], read_markers: []}'; }
n=0
fresh() { n=$((n+1)); D="$W/d$n"; mkdir -p "$D"; rm -f "$W/args" "$W/prints" "$W/rerouted" "$W/refuses"; output '[]' > "$W/answer.json"; }
input() { { echo "Review this."; cat "${2:-/dev/null}"; } > "$D/$1.in"; : > "$D/$1.ids"; bash "$R" mark "$D/$1.in" > /dev/null; }   # <call> [<text>]
send() { (cd "$P" && PATH="$W/bin:$PATH" bash "${SCRIPT:-$R}" codex "$D/$1.in" "$D/$1.json" "$D/$1" "$D/$1.ids") > "$W/log" 2>&1; }
call() { input "$1"; send "$1"; }
earlier() { # <step> <claude's blocking> <codex's blocking> [<level of Codex's first call>]: a first cycle that is done
  local who list; for who in claude codex; do
    list="$2"; [ "$who" = claude ] || list="$3"; [ -e "$D/$1-c1-$who.in" ] || input "$1-c1-$who"
    output "$list" | jq --argjson m "$(jq -R . "$D/$1-c1-$who.in.markers" | jq -s .)" '.read_markers = $m' > "$D/$1-c1-$who.json"
  done
  jq -n --arg l "${4:-routine}" '{exit: 0, level: $l}' > "$D/$1-c1-codex.call.json"; }
# The model and the effort that Codex was given, each once and in no other form
given() { [ -f "$W/args" ] && [ "$(grep -A1 -xF -e -m "$W/args" | tail -1)" = "$1" ] && [ "$(grep -A1 -xF -e --effort "$W/args" | tail -1)" = "$2" ] \
  && [ "$(grep -cE '^(-m|--model(=.*)?|model *=.*)$' "$W/args")" = 1 ] && [ "$(grep -cE '^(--effort(=.*)?|model_reasoning_effort *=.*)$' "$W/args")" = 1 ]; }
level() { # <name> <level> <first path that decided, or none>
  local m e; case "$2" in critical) m=gpt-6.3-astra e=high ;; careful) m=gpt-6.2-sol e=high ;; routine) m=gpt-6.2-sol e=medium ;; esac
  ok "$1: $2" "given $m $e && [ \"\$(grep -c '^codex: level ' '$W/log')\" = 1 ] && grep -qE '^codex: level $2, $m at $e; rule: .+; decided by: $3\$' '$W/log'"; }

# ---- each line of the table --------------------------------------------------------------------------------------------
second() { input "$1-c2-codex"; case "$1" in diff*) jq -n --arg s "$(sha256sum < "$D/$1-c2-codex.in" | cut -c1-64)" '{input: "whole", rule: "r", sha256: $s}' > "$D/$1-c2-codex.input.json" ;; esac; send "$1-c2-codex"; }
touching() { back; for f in "$@"; do echo more >> "$P/$f"; done; }
profile() { back; jq "$1" "$P/.claude/agent-profile.json" > "$W/p.json"; export AGENT_PROFILE="$W/p.json"; }
if part table; then
back; fresh
echo '{"type": "object", "additionalProperties": false, "required": ["answer"], "properties": {"answer": {"type": "string"}}}' > "$W/ask.schema.json"
ask() { (cd "$P" && PATH="$W/bin:$PATH" bash "$R" ask "$D/clean.in" "$D/$1.json" "$D/$1" "$W/ask.schema.json" "${@:2}") > "$W/log" 2>&1; }
echo clean > "$D/clean.in"; echo '{"answer": "a"}' > "$W/answer.json"
for c in design-answer-c1-codex design-last-verdict-c2-codex bp-explore-c1-codex; do ask "$c"; expect "ask $c" 0 $?; level "$c" critical none; done
rm "$W/args"; ask design-answer-c3-codex high; expect "ask: nobody gives an effort" 2 $?; ok "  Codex not called" '[ ! -e "$W/args" ]'

for l in "docs/a.md|routine|none" "docs/a.md auth/door.ts|careful|auth/door.ts" "billing/pay.ts|careful|billing/pay.ts" "docs/new.md infra/new.tf|careful|infra/new.tf"; do
  fresh; IFS='|' read -r files want by <<< "$l"; tr ' ' '\n' <<< "$files" > "$D/plan-files.txt"
  call plan-c1-codex; expect "plan of $files" 0 $?; level "plan, first cycle, $files" "$want" "$by"
done
fresh; call breakdown-c1-codex; level "issue breakdown, first cycle" careful none
fresh; call plan-targeted-codex; level "targeted check of the plan" routine none

touching docs/a.md; fresh; call diff-c1-codex; level "diff, first cycle, elsewhere" routine none
touching docs/a.md infra/a.tf; fresh; call diff-c1-codex; level "diff, first cycle, a protected path" careful infra/a.tf
touching billing/pay.ts infra/a.tf; fresh; call diff-c1-codex; level "diff, first cycle, a sensitive area" careful billing/pay.ts
touching auth/door.ts billing/pay.ts; fresh; call diff-c1-codex; level "diff, first cycle, a critical area" critical auth/door.ts
fresh; call diff2-c1-codex; level "one more review of the diff" critical auth/door.ts
back; echo x > "$P/auth/new.ts"; fresh; call diff-c1-codex; level "diff, a new file that git does not follow yet" critical auth/new.ts
ok "  the index is left as it was" '[ "$(git -C "$P" status --porcelain)" = "?? auth/new.ts" ]'
back; echo x > "$P/auth/clé \"1\".ts"; fresh; call diff-c1-codex; level "diff, a name that git would quote" critical 'auth/clé "1".ts'
back; git -C "$P" mv auth/door.ts docs/door.ts; fresh; call diff-c1-codex; level "diff, a file moved out of an area" critical auth/door.ts
back; echo more >> "$P/auth/door.ts"; git -C "$P" -c user.name=t -c user.email=t@example.com commit -qam x; fresh; call diff-c1-codex; level "diff, what is committed on the branch" critical auth/door.ts
fi

# ---- the second cycle ----------------------------------------------------------------------------------------------------
if part second; then
touching docs/a.md
fresh; earlier diff '[["P1","docs/a.md:1"]]' '[]'; second diff; level "second cycle, a P1 outside a critical area" routine none
fresh; earlier diff '[["P1","docs/a.md:1"],["P1","auth/door.ts:2-4"]]' '[]'; second diff; level "second cycle, a P1 in a critical area" careful auth/door.ts
fresh; earlier diff '[["P1","./auth/door.ts:2"]]' '[]'; second diff; level "  its path given with ./" careful auth/door.ts
fresh; earlier diff '[]' '[["P1","billing/pay.ts:2"]]'; second diff; level "second cycle, a P1 in an area that is only sensitive" routine none
fresh; earlier diff '[["P0","docs/a.md:3"]]' '[]'; second diff; level "second cycle, a P0 of the subagent" critical docs/a.md:3
fresh; earlier plan '[]' '[["P0","input:3"]]'; second plan; level "second cycle of a plan, a P0 of Codex" critical input:3
fresh; earlier plan '[["P1","input:3"]]' '[["P1","input:2"]]'; second plan; level "second cycle of a plan, P1s located in the plan" routine none
for s in breakdown documents contract; do fresh; earlier $s '[["P1","docs/a.md:1"]]' '[]'; second $s; level "second cycle, $s" routine none; done
# a place in the input is one of the diff that it holds: the file whose lines are there
printf 'diff --git a/docs/a.md b/docs/a.md\n+one more line of the documents\ndiff --git a/auth/door.ts b/auth/door.ts\n+one more line of the door\n' > "$W/given.diff"
fresh; input diff-c1-claude "$W/given.diff"; earlier diff '[["P1","input:3"]]' '[]'; second diff; level "second cycle, a P1 on a line of the input, elsewhere" routine none
fresh; input diff-c1-claude "$W/given.diff"; earlier diff '[["P1","input:5"]]' '[]'; second diff; level "second cycle, a P1 on a line of the input, in a critical area" careful auth/door.ts
fresh; input diff-c1-claude "$W/given.diff"; earlier diff '[["P1","input:1","one more line of the door"]]' '[]'; second diff; level "  its line miscounted, its quote found" careful auth/door.ts
# the first output of Codex was invalid: refused, then refused again
fresh; earlier diff '[]' '[]'; echo "I could not review." > "$D/diff-c1-codex.json"; second diff; level "second cycle, the first output of Codex invalid" careful none
fresh; earlier diff '[]' '[]'; jq '.resolutions = [{finding_id: "X9", status: "resolved", evidence: "e"}]' "$D/diff-c1-codex.json" > "$W/x"; mv "$W/x" "$D/diff-c1-codex.json"; second diff; level "  invalid for what it answers" careful none
fresh; earlier diff '[]' '[]'; echo "no" > "$D/diff-c1-claude.json"; second diff; level "  that of the subagent is another matter" routine none
fresh; earlier diff '[["P0","docs/a.md:3"]]' '[]'; echo "no" > "$D/diff-c1-codex.json"; second diff; level "  a P0 comes first" critical docs/a.md:3
fi

# the diff enters a critical area after a first cycle that was not critical
if part critical; then
touching auth/door.ts
for l in routine careful; do fresh; earlier diff '[]' '[]' $l; second diff; level "second cycle that enters a critical area, after $l" critical auth/door.ts; done
fresh; earlier diff '[]' '[]' critical; second diff; level "second cycle, the critical level has read the diff already" routine none
fresh; earlier diff '[]' '[]'; echo '{"exit": 0}' > "$D/diff-c1-codex.call.json"; second diff; level "  a first call whose record holds no level" critical auth/door.ts
fresh; earlier diff '[]' '[]' critical; jq '.exit = 1' "$D/diff-c1-codex.call.json" > "$W/x"; mv "$W/x" "$D/diff-c1-codex.call.json"; second diff; level "  a critical call that did not answer read nothing" critical auth/door.ts
fresh; earlier plan '[]' '[]'; second plan; level "  a plan's second cycle does not read the diff" routine none
# whatever the plan announced, the diff decides
fresh; echo docs/a.md > "$D/plan-files.txt"; call plan-c1-codex; level "a plan that announces no critical file" routine none
call diff-c1-codex; level "  its diff touches one" critical auth/door.ts

# ---- a profile without the key ---------------------------------------------------------------------------------------------
profile 'del(.critical_areas)'; echo more >> "$P/billing/pay.ts"; fresh; call diff-c1-codex; level "without critical_areas, a sensitive area is critical" critical billing/pay.ts
fresh; echo billing/pay.ts > "$D/plan-files.txt"; call plan-c1-codex; level "  in a plan, careful" careful billing/pay.ts
profile 'del(.critical_areas, .sensitive_areas)'; echo more >> "$P/auth/door.ts"; fresh; call diff-c1-codex; level "without any area, no diff is critical" routine none
echo more >> "$P/infra/a.tf"; fresh; call diff-c1-codex; level "  a protected path is still careful" careful infra/a.tf
profile 'del(.sensitive_areas)'; echo more >> "$P/auth/door.ts"; fresh; call diff-c1-codex; level "critical_areas alone" critical auth/door.ts
fi

# ---- what cannot be read ---------------------------------------------------------------------------------------------------
if part unread; then
profile '.critical_areas = []'; echo more >> "$P/docs/a.md"; fresh; call diff-c1-codex; level "a profile that is not valid" critical none
unset AGENT_PROFILE; back
fresh; call plan-c1-codex; level "a plan without its list" critical none
fresh; : > "$D/plan-files.txt"; call plan-c1-codex; level "  an empty list" critical none
fresh; printf -- '- `docs/a.md`\n' > "$D/plan-files.txt"; call plan-c1-codex; level "  a list in another form" critical none
fresh; call diff-c1-codex; level "a diff that names no file" critical none
touching docs/a.md; git -C "$P" branch -qm main trunk; fresh; call diff-c1-codex; level "a diff without a main" critical none
fresh; earlier diff '[]' '[]'; second diff; level "  at the second cycle too" critical none; git -C "$P" branch -qm trunk main
fresh; earlier diff '[]' '[]'; rm "$D/diff-c1-claude.json"; second diff; level "a second cycle without a first output" critical none
for c in smoke diffm-c1-codex documents-c1-codex diff-c3-codex; do fresh; call $c; level "a kind of call without a rule, $c" critical none; done
fi

# ---- the file of levels ------------------------------------------------------------------------------------------------------
if part file; then
touching docs/a.md
L="$HERE/codex-levels.json"; S="$HERE/codex-levels.schema.json"
valid() { (cd "$W" && pnpm dlx ajv-cli@5.0.0 validate --spec=draft2020 --strict=true -s "$S" -d "$1") > /dev/null 2>&1; }
valid "$L"; expect "the levels are valid against their schema" 0 $?
mkdir -p "$W/plug"; cp -r "$HERE" "$W/plug/fix-issue"; SCRIPT="$W/plug/fix-issue/review.sh"; bad="$W/plug/fix-issue/codex-levels.json"
refused() { # <name> <keep the schema's opinion: yes|no>
  fresh; rm -f "$W/calls"; call diff-c1-codex; expect "levels: $1" 2 $?
  ok "  the file is named, and nothing is sent" 'grep -qF "codex-levels.json" "$W/log" && [ ! -e "$W/calls" ]'
  [ "$2" = no ] || { valid "$bad"; ok "  its schema refuses it too" "[ $? -ne 0 ]"; }; }
rm "$bad"; refused "missing" no
echo '{' > "$bad"; refused "not JSON" yes
cp "$L" "$bad"; chmod 000 "$bad"; [ -r "$bad" ] || refused "unreadable" no; chmod 644 "$bad"
while IFS='|' read -r name change; do jq "$change" "$L" > "$bad"; refused "$name" yes; done <<'BAD'
a level missing|del(.levels.careful)
a fourth level|.levels.supreme = .levels.critical
a level without its effort|del(.levels.routine.effort)
a level without its model|del(.levels.routine.model)
an effort that Codex does not know|.levels.routine.effort = "a lot"
a model that is no name|.levels.critical.model = "-c x"
a model over two lines|.levels.critical.model = "gpt-x\n-c"
another key|.default = "routine"
another format|.schema = "codex-levels/2"
BAD
SCRIPT="$W/plug/fix-issue/review.sh"; jq '.levels.routine = {model: "gpt-other", effort: "low"}' "$L" > "$bad"; fresh; call diff-c1-codex
ok "the file alone decides the model and the effort" 'given gpt-other low'; unset SCRIPT
fi

# ---- a repeat ----------------------------------------------------------------------------------------------------------------
if part answers; then
touching docs/a.md
fresh; output '[]' '["X9"]' > "$W/answer.json"; call diff-c1-codex; expect "a refused output" 5 $?; level "  its call" routine none
echo more >> "$P/auth/door.ts"; (cd "$P" && bash "$R" repeat "$D/diff-c1-codex") > /dev/null 2>&1
output '[]' > "$W/answer.json"; send diff-c1-codex; expect "its repeat" 0 $?; level "a repeat has the level of the call it repeats, whatever changed" routine none
fresh; output '[]' '["X9"]' > "$W/answer.json"; call diff-c1-codex; (cd "$P" && bash "$R" repeat "$D/diff-c1-codex") > /dev/null 2>&1
jq 'del(.level)' "$D/diff-c1-codex.refused.call.json" > "$W/x"; mv "$W/x" "$D/diff-c1-codex.refused.call.json"; output '[]' > "$W/answer.json"; send diff-c1-codex; level "  one made before the levels: found anew" critical auth/door.ts

# ---- the model asked, and the one that Codex printed ---------------------------------------------------------------------------
touching docs/a.md; rec() { jq -c "$1" "$D/diff-c1-codex.call.json"; }
fresh; call diff-c1-codex; expect "the same model" 0 $?
ok "  nothing is said, and the record has both" '! grep -qE "^codex: MODEL" "$W/log" && [ "$(rec "[.level, .model_asked, .model, .effort, .codex_version, .model_check]")" = "[\"routine\",\"gpt-6.2-sol\",\"gpt-6.2-sol\",\"medium\",\"9.8.7\",\"same\"]" ]'
ok "  the log of the run too" 'tail -1 "$RUN_LOG_DIR/codex-calls.jsonl" | cmp -s - "$D/diff-c1-codex.call.json"'
fresh; printf 'model: gpt-other\nreasoning effort: low\nuser\n' > "$W/prints"; call diff-c1-codex; expect "another model: the output is not refused" 0 $?
ok "  said on a line of its own, and kept" 'grep -E "^codex: MODEL DIFFERS" "$W/log" | grep -F gpt-6.2-sol | grep -qF gpt-other && [ "$(rec "[.model_asked, .model, .effort, .model_check]")" = "[\"gpt-6.2-sol\",\"gpt-other\",\"low\",\"different\"]" ]'
fresh; printf 'model rerouted: gpt-6.2-sol -> gpt-served\n' > "$W/rerouted"; call diff-c1-codex; expect "a model that the provider replaced" 0 $?
ok "  the model that answered is the one kept" 'grep -E "^codex: MODEL DIFFERS" "$W/log" | grep -qF gpt-served && [ "$(rec "[.model_asked, .model, .model_check]")" = "[\"gpt-6.2-sol\",\"gpt-served\",\"different\"]" ]'
fresh; echo user > "$W/prints"; call diff-c1-codex; expect "no model printed" 0 $?
ok "  said, and null in the record, never the one asked" 'grep -qE "^codex: MODEL NOT PRINTED.*gpt-6.2-sol" "$W/log" && [ "$(rec "[.model_asked, .model, .effort, .model_check]")" = "[\"gpt-6.2-sol\",null,null,\"not printed\"]" ]'
fresh; touch "$W/refuses"; rm -f "$W/calls"; call diff-c1-codex; expect "a model that the account refuses" 6 $?
ok "  the message names it; one call, no other model" 'grep "^codex: UNAVAILABLE" "$W/log" | grep -qF gpt-6.2-sol && [ "$(grep -c . "$W/calls")" = 1 ]'
ok "  the record: what was asked, no comparison" '[ "$(rec "[.exit, .level, .model_asked, .model_check, .blocking]")" = "[1,\"routine\",\"gpt-6.2-sol\",null,null]" ]'
fresh; output '[["P1","docs/a.md:1"],["P1","docs/a.md:2"]]' > "$W/answer.json"; call diff-c1-codex; ok "the record counts the blocking findings" '[ "$(rec .blocking)" = 2 ]'
fi

echo "== $pass passed, $fail failed"
[ "$fail" -eq 0 ]
