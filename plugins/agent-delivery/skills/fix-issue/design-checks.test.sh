#!/usr/bin/env bash
# Tests for design-checks.sh (issue #11): the checks of a design record that an issue's body says
# it implements, extracted for fix-issue's obligations. gh is a stub that serves files; nothing
# reaches GitHub.
#
#   bash plugins/agent-delivery/skills/fix-issue/design-checks.test.sh      # from the repository root
set -u
HERE="$(cd "$(dirname "$(realpath "$0")")" && pwd)"
S="$HERE/design-checks.sh"; R="$HERE/review.sh"
W="$(mktemp -d)"; trap 'rm -rf "$W"' EXIT
pass=0; fail=0
expect() { if [ "$2" = "$3" ]; then echo "PASS $1 (exit $3)"; pass=$((pass+1)); else echo "FAIL $1 (expected $2, got $3)"; fail=$((fail+1)); fi; }
ok() { if eval "$2"; then echo "PASS $1"; pass=$((pass+1)); else echo "FAIL $1"; fail=$((fail+1)); fi; }

P="$W/product"; git init -q "$P"; mkdir -p "$W/bin" "$P/docs"
jq -n '{repository: "o/r", logins: {agent: "bot", maintainer: "maint"}}' > "$W/profile.json"
export AGENT_PROFILE="$W/profile.json"; unset CLAUDE_PROJECT_DIR
cat > "$W/bin/gh" <<STUB
#!/usr/bin/env bash
case "\$*" in
  *issues/comments/900*) [ -f "$W/comment.json" ] && cat "$W/comment.json" || exit 1 ;;
  *issues/comments/*) echo "Not Found" >&2; exit 1 ;;
  *issues/363*) [ -f "$W/issue.json" ] && cat "$W/issue.json" || exit 1 ;;
  *) exit 1 ;;
esac
STUB
chmod +x "$W/bin/gh"
record() { cat <<'REC'
Design record: partial

## Checks

- V1 (D1): The counter survives a restart
  Criterion: A test restarts the store and reads 3.
- V2 (D1): The limit is logged
  Criterion: The log line holds the figure,
  and the period.

## What would reopen it
- D1: more traffic
REC
}
comment() { # login [<body file>] [<issue>]
  jq -n --arg l "$1" --rawfile b "${2:-$W/record.md}" --arg i "${3:-300}" \
    '{id: 900, body: $b, user: {login: $l}, issue_url: ("https://api.github.com/repos/o/r/issues/" + $i)}' > "$W/comment.json"; }
issue() { jq -n --arg b "$1" '{body: $b}' > "$W/issue.json"; }
run() { (cd "$P" && PATH="$W/bin:$PATH" bash "$S" 363) > "$W/out" 2> "$W/err"; }
record > "$W/record.md"
URL="https://github.com/o/r/issues/300#issuecomment-900"

# 1. a line names a comment of the maintainer or of the agent
issue "## Goal"$'\n\n'"Implements design: $URL, checks V1, V2"$'\r\n\n'"## Scope"
comment maint; run; expect "record of the maintainer" 0 $?
ok "both checks, with their criterion" '[ "$(jq -r "map(.criterion) | join(\"|\")" "$W/out")" = "A test restarts the store and reads 3.|The log line holds the figure, and the period." ]'
ok "an origin that names the design" '[ "$(jq -r ".[0].origin" "$W/out")" = "design $URL V1" ]'
comment bot; run; expect "record of the agent" 0 $?
cp "$W/out" "$W/design.json"

# 2. into the obligations of step 2, after the others
jq -n '{verification_obligations: [{title: "plan one", detail: "d", location: null, basis: {kind: "decision", reference: "x"}, priority: "P1", criterion: "c"}], blocking_findings: []}' > "$W/plan.json"
obl() { (cd "$P" && bash "$R" obligations "$@"); }
obl "$W/plan.json" --design "$W/design.json" > "$W/obl.json" 2>/dev/null; expect "obligations --design" 0 $?
ok "numbered after the plan's, criterion and origin kept" \
  '[ "$(jq -r "map(.id + \"=\" + (.origin // \"plan\")) | join(\",\")" "$W/obl.json")" = "O1=plan,O2=design $URL V1,O3=design $URL V2" ] && [ "$(jq -r ".[1].criterion" "$W/obl.json")" = "A test restarts the store and reads 3." ]'
obl --design "$W/design.json" > "$W/obl2.json" 2>/dev/null; expect "obligations from a design alone" 0 $?
(cd "$P" && bash "$R" idsfile "$W/x.ids" C --obligations "$W/obl.json") >/dev/null 2>&1
ok "step 7 asks the reviewers for them" '[ "$(cut -f1,2 "$W/x.ids" 2>/dev/null | tr "\t\n" " ,")" = "O1 P1,O2 P1,O3 P1," ]'
echo '[{"title":"t"}]' > "$W/bad.json"; obl --design "$W/bad.json" >/dev/null 2>&1; expect "a design check without criterion" 2 $?

# 3. no design line: nothing, and the obligations are 1.3.0's
issue "## Goal"$'\n'"Text about a design: none."; run; expect "no design line" 1 $?
ok "nothing printed for the obligations" '[ ! -s "$W/out" ]'
ok "obligations as in 1.3.0" '[ "$(obl "$W/plan.json" | jq -c .)" = "$(jq -c "[{id: \"O1\"} + .verification_obligations[0]]" "$W/plan.json")" ]'
jq -n '{body: null}' > "$W/issue.json"; run; expect "issue without a body" 1 $?

# 4. what is refused
issue "Implements design: $URL, checks V1"
comment someone; run; expect "untrusted author" 3 $?
ok "names the author" 'grep -qF "someone" "$W/err" && [ ! -s "$W/out" ]'
comment maint; issue "Implements design: $URL, checks V1, V7"; run; expect "missing check" 3 $?
ok "names the missing check" 'grep -qF "V7" "$W/err" && [ ! -s "$W/out" ]'
issue "Implements design: https://github.com/o/r/issues/300#issuecomment-901, checks V1"; run; expect "missing record" 3 $?
issue "Implements design: https://github.com/x/y/issues/300#issuecomment-900, checks V1"; run; expect "record of another repository" 3 $?
issue "Implements design: https://github.com/o/r/issues/301#issuecomment-900, checks V1"; run; expect "comment of another issue" 3 $?
sed 1d "$W/record.md" > "$W/noline.md"; comment maint "$W/noline.md"; issue "Implements design: $URL, checks V1"; run; expect "a comment that is not a record" 3 $?
{ echo "Design record details"; sed 1d "$W/record.md"; } > "$W/details.md"; comment maint "$W/details.md"; run; expect "the details are not a record" 3 $?
ok "says to name the record's own comment" 'grep -qF "the details of a design record" "$W/err"'
sed '/^  Criterion: A test/d' "$W/record.md" > "$W/nocrit.md"; comment maint "$W/nocrit.md"; run; expect "a check without its criterion" 3 $?
{ cat "$W/record.md"; printf -- '- V1 (D2): again\n  Criterion: c\n'; } > "$W/twice.md"; comment maint "$W/twice.md"; run; expect "a check defined twice" 3 $?
comment maint
for l in "Implements design: $URL" "Implements design: $URL, checks" "Implements design: $URL checks V1" "- implements design: $URL, checks V1" "Implements design: $URL, checks V1 and V2"; do
  issue "$l"; run; expect "malformed line: ${l/"$URL"/<url>}" 3 $?
done
rm -f "$W/issue.json"; run; expect "issue that cannot be read" 2 $?

# 5. a file of the work tree
{ echo "# Decision"; echo; cat "$W/record.md"; } > "$P/docs/decision.md"
issue "Implements design: docs/decision.md, checks V2"; run; expect "file not tracked" 3 $?
git -C "$P" add docs; run; expect "file of the work tree" 0 $?
ok "its origin names the file" '[ "$(jq -r ".[0].origin" "$W/out")" = "design docs/decision.md V2" ]'
issue "Implements design: ../product/docs/decision.md, checks V2"; run; expect "path through .." 3 $?
issue "Implements design: docs/none.md, checks V2"; run; expect "missing file" 3 $?
ln -s "$W/record.md" "$P/docs/link.md"; git -C "$P" add docs
issue "Implements design: docs/link.md, checks V1"; run; expect "a link out of the work tree" 3 $?
# 6. two lines, two designs
issue "Implements design: docs/decision.md, checks V1"$'\n'"Implements design: $URL, checks V2"; run; expect "two designs" 0 $?
ok "both designs' checks" '[ "$(jq -r "map(.origin) | join(\",\")" "$W/out")" = "design docs/decision.md V1,design $URL V2" ]'

# --out: the same array in a file, so that the skill needs no redirection (issue #17)
runo() { rm -f "$W/o.json"; (cd "$P" && PATH="$W/bin:$PATH" bash "$S" "$@") > "$W/out" 2> "$W/err"; }
record > "$W/record.md"; comment maint; issue "Implements design: $URL, checks V1, V2"
run; cp "$W/out" "$W/stdout.json"
runo 363 --out "$W/o.json"; expect "--out" 0 $?
ok "--out: the file holds what stdout would, and stdout nothing" '[ ! -s "$W/out" ] && cmp -s "$W/o.json" "$W/stdout.json"'
runo 363 --out "$P/o.json"; expect "--out inside the work tree: refused" 2 $?
ok "--out inside the work tree: nothing written" '[ ! -e "$P/o.json" ]'
runo 363 --out; expect "--out without a file" 2 $?
issue "## Goal"; runo 363 --out "$W/o.json"; expect "--out, no design line" 1 $?
ok "--out, no design line: no file" '[ ! -e "$W/o.json" ]'

echo "== $pass passed, $fail failed"
[ "$fail" -eq 0 ]
