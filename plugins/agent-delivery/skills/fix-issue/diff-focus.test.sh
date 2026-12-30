#!/usr/bin/env bash
# Tests diff-focus.sh (issue #14): what it lists of the quality rules that a diff touches, which topics it picks, and
# what both reviewers' inputs get. No model is called; the product is invented.
#
#   bash plugins/agent-delivery/skills/fix-issue/diff-focus.test.sh   # needs pnpm and the npm registry
set -u
HERE="$(cd "$(dirname "$(realpath "$0")")" && pwd)"; S="$HERE/diff-focus.sh"; R="$HERE/review.sh"
W="$(mktemp -d)"; trap 'rm -rf "$W"' EXIT
pass=0; fail=0
expect() { if [ "$2" = "$3" ]; then echo "PASS $1 (exit $3)"; pass=$((pass+1)); else echo "FAIL $1 (expected $2, got $3)"; fail=$((fail+1)); tail -4 "$W/log" 2>/dev/null | sed 's/^/    /'; fi; }
ok() { if eval "$2"; then echo "PASS $1"; pass=$((pass+1)); else echo "FAIL $1"; fail=$((fail+1)); tail -12 "$W/log" 2>/dev/null | cut -c1-200 | sed 's/^/    /'; fi; }
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.invalid GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.invalid
unset AGENT_PROFILE CLAUDE_PROJECT_DIR
P="$W/product"; D="$W/d"; IN="$D/diff-focus.md"
git init -q -b main "$P"; mkdir -p "$P/docs" "$P/.claude" "$P/src" "$P/tests" "$P/db" "$P/ui" "$P/rules"
jq -n '{schema: "agent-profile/1", repository: "o/r", logins: {agent: "bot", maintainer: "maint"}, decisions_index: "docs/a.md",
  issues: {convention: "docs/a.md", classification: "labels", labels: []}, protected_paths: [{class: 9, patterns: ["x"]}],
  verification: [{paths: ["**"], commands: ["true"]}],
  run_bounds: {attempts_per_issue: 3, main_moved_free_stops_per_issue: 2, minutes_per_run: 180, minutes_per_codex_review: 15},
  review_topics: {"quality-rules": ["rules/**", "**/lint.config.js"], "silent-failures": ["src/**"], tests: ["tests/**"], database: ["db/**"], accessibility: ["ui/**"]}}' > "$P/.claude/agent-profile.json"
echo a > "$P/docs/a.md"; echo a > "$P/other.txt"
printf 'severity = error\nkeep = 1\nlast = 2\n' > "$P/rules/style.cfg"; printf 'one\ntwo\nthree\nfour\nfive\n' > "$P/rules/gone.cfg"
printf 'import x\n// eslint-disable-next-line no-alert -- the kiosk has no dialog\nalert(1)\nconst a = 1\nconst b = 2\nconst c = 3\n' > "$P/src/moved.ts"
printf 'it("adds", () => {\n  expect(1 + 1).toBe(2)\n  expect(2 + 1).toBe(3)\n})\n' > "$P/tests/add.test.ts"
printf 'public class DoorTests\n{\n  [Fact]\n  public void Opens() { }\n}\n' > "$P/tests/DoorTests.cs"
printf 'public class Door\n{\n  [Fact]\n  public void Shuts() { }\n}\n' > "$P/tests/DoorBehaviour.cs"
printf 'export const help = 1\nexport const more = 2\n' > "$P/tests/help.ts"; echo 'create table t (id int);' > "$P/db/1.sql"; echo '<p>hi</p>' > "$P/ui/a.html"
git -C "$P" add -A; git -C "$P" commit -qm one; git -C "$P" switch -qc work
F() { (cd "$P" && bash "$S" "$D") > "$W/log" 2>&1; }
back() { git -C "$P" reset -q --hard main; git -C "$P" clean -qfd; rm -rf "$D"; mkdir "$D"; }
has() { grep -qF -- "$1" "$IN" 2>/dev/null; }
says() { grep -qF -- "$1" "$W/log"; }

# ---- nothing to say ------------------------------------------------------------------------------------------------
back; F; expect "no change at all" 0 $?
echo more >> "$P/other.txt"; F; expect "a diff with nothing" 0 $?
ok "says none, and no topic" 'grep -qx "quality rules: none" "$W/log" && grep -qx "topics: none" "$W/log"'
ok "adds nothing to the inputs, and no line to the pull request" '[ -f "$IN" ] && [ ! -s "$IN" ] && ! grep -q "^pull request:" "$W/log"'

# ---- (2) an added line that silences a rule, or takes a test out, by language ----------------------------------------
# One file a language: every line of the first must be listed, no line of the second.
listed() { # <file> then its lines on stdin
  local f="$1" n=0 l; back; mkdir -p "$(dirname "$P/$f")"; cat > "$P/$f"; F; expect "$f" 0 $?
  while IFS= read -r l; do n=$((n+1)); ok "listed, $f: $l" 'grep -qF -- "- \`$f:$n\`" "$IN"'; done < "$P/$f"
}
silent() {
  local f="$1" n=0 l; back; mkdir -p "$(dirname "$P/$f")"; cat > "$P/$f"; F; expect "$f, look-alikes" 0 $?
  while IFS= read -r l; do n=$((n+1)); ok "not listed, $f: $l" 'says "quality rules: " && ! grep -qF -- "- \`$f:$n\`" "$IN" "$W/log"'; done < "$P/$f"
}
listed lib/Door.cs <<'X'
#pragma warning disable CA1031 // any failure is an unhealthy result
  # pragma warning disable
[System.Diagnostics.CodeAnalysis.SuppressMessage("Performance", "CA1822", Justification = "a fixture")]
    [UnconditionalSuppressMessage(
[assembly: SuppressMessage("Usage", "CA2000")]
#nullable disable
[ExcludeFromCodeCoverage]
[Fact(Skip = "flaky")]
[Theory(DisplayName = "x", Skip = "later")]
[Fact(SkipUnless = nameof(Ready), Skip = "not ready")]
#if false
X
silent lib/Shut.cs <<'X'
#pragma warning restore CA1031
var help = "suppress it with #pragma warning disable MKP004";
// #pragma warning disable is what we avoid here
/// <summary>A reader may write [Fact(Skip = "x")].</summary>
var text = "[Fact(Skip = \"x\")]";
var verbatim = @"c:\"; // no SuppressMessage( here
Skip = (int)skip;
var page = query.Skip(20).Take(10);
#nullable enable
#if DEBUG
X
listed tests/LockTests.cs <<'X'
[Ignore("later")]
Assert.Skip("no database");
Assert.SkipUnless(Ready, "no database");
[Fact(Explicit = true)]
    Skip = "a broken build")]
X
silent tests/PageTests.cs <<'X'
var page = query.Skip(20);
Assert.Equal("Assert.Skip(", text);
[JsonIgnore]
var o = new Options { Skip = 3 };
X
listed src/a.tsx <<'X'
// eslint-disable-next-line no-console
/* eslint-disable */
foo() // eslint-disable-line
{/* eslint-disable-next-line react/no-danger */}
/* eslint no-console: "off" */
// @ts-ignore
// @ts-expect-error the types are wrong
{/* @ts-ignore */}
// @ts-nocheck
const url = "https://x"; // eslint-disable-line no-undef
// biome-ignore lint/a11y: later
/* istanbul ignore next */
  typescript: { ignoreBuildErrors: true },
X
silent src/b.tsx <<'X'
["eslint-disable-line", `import "x"; // eslint-disable-line`],
const s = "// @ts-ignore";
// we never write eslint-disable here, nor @ts-ignore
/* eslint-enable */
const only = list.only(3)
cursor.skip(10)
const o = { skip: true }
import { it } from "x"
 * eslint-disable is refused by the configuration
const it2 = 'it.skip("x")'
X
listed tests/b.test.ts <<'X'
it.skip("adds", () => {})
test.only("adds", () => {})
describe.skip("math", () => {
describe.each([1])("math %s", () => {}); describe.only("x", f)
test.describe.only("math", () => {
test.skip(browserName === "webkit", "later")
test.fixme("adds", () => {})
it.todo("adds")
it.skipIf(process.env.CI)("adds", () => {})
xit("adds", () => {})
xdescribe("math", () => {})
fit("adds", () => {})
test("adds", { skip: true }, () => {})
it.failing("adds", () => {})
ctx.skip()
X
silent tests/c.test.ts <<'X'
it("skips a line, it.skip( included", () => {})
// it.skip("adds") would hide it
expect(profit(3)).toBe(1)
const rows = list.skip(3)
it("has", { timeout: 3 }, () => {})
if (skip) return
X
listed tools/plain.js <<'X'
// eslint-disable-next-line
it.only('adds', () => {})
X
silent tools/fine.mjs <<'X'
console.log('eslint-disable-next-line')
X
listed tools/run.sh <<'X'
# shellcheck disable=SC2086
  foo $x # shellcheck disable=SC2086 # on purpose
pnpm --filter web run lint || true
dotnet test App.slnx || :
bash tools/x.test.sh || exit 0
pnpm vitest run --passWithNoTests
dotnet build -p:TreatWarningsAsErrors=false
dotnet build /p:NoWarn=CA1031
X
silent tools/ok.sh <<'X'
echo "write # shellcheck disable=SC2086 above it"
# this file has no shellcheck disable
grep -c x file || true
echo "dotnet test || true"
test -f x || true
pnpm --filter web run lint
X
listed ci/build.yml <<'X'
    continue-on-error: true
  - continue-on-error: ${{ matrix.next }}
    if: false
    if: ${{ false }}
      run: pnpm test || true
        dotnet test App.slnx --ignore-exit-code 8
X
silent ci/fine.yml <<'X'
    continue-on-error: false
    name: "continue-on-error: true"
    # continue-on-error: true
    if: steps.decide.outputs.skip != 'true'
      run: grep x y || true
X
listed App.csproj <<'X'
<NoWarn>$(NoWarn);CA1707</NoWarn>
<TreatWarningsAsErrors>false</TreatWarningsAsErrors>
<WarningsNotAsErrors>CA1031</WarningsNotAsErrors>
<PackageReference Include="X" NoWarn="NU1605" />
<EnableNETAnalyzers>false</EnableNETAnalyzers>
<Nullable>disable</Nullable>
<IsTestProject>false</IsTestProject>
X
silent Fine.csproj <<'X'
<!-- <NoWarn>CA1707</NoWarn> -->
<TreatWarningsAsErrors>true</TreatWarningsAsErrors>
<Nullable>enable</Nullable>
<PackageReference Include="X" Version="1.0.0" />
X
listed sub/.editorconfig <<'X'
dotnet_diagnostic.CA1031.severity = none
dotnet_diagnostic.CA1031.severity = suggestion
X
silent sub2/.editorconfig <<'X'
dotnet_diagnostic.CA1031.severity = error
# dotnet_diagnostic.CA1031.severity = none
X
listed sub/package.json <<'X'
  "lint": "eslint . || true",
  "test": "vitest run --passWithNoTests",
X
silent sub2/package.json <<'X'
  "lint": "eslint .",
X
silent docs/guide.md <<'X'
Write `// eslint-disable-next-line` or it.skip("x") or #pragma warning disable.
X
back; printf 'alert(1) // eslint-disable-line no-alert -- the kiosk has no dialog\n' > "$P/src/k.ts"; F
ok "the line is given whole, with its reason" 'has "alert(1) // eslint-disable-line no-alert -- the kiosk has no dialog"'
ok "the pull request gets one line, with the file" '[ "$(grep -c "^pull request: " "$W/log")" = 1 ] && grep "^pull request: " "$W/log" | grep -qF "\`src/k.ts\`"'
sed -i 's/error/none/' "$P/rules/style.cfg"; git -C "$P" rm -q tests/add.test.ts; F
ok "it says each file once, and why" 'grep -qxF "pull request: Quality rules touched: \`rules/style.cfg\` (file of rules), \`src/k.ts\` (rule or test silenced), \`tests/add.test.ts\` (test file deleted)." "$W/log"'
back; sed -i '2d' "$P/src/moved.ts"; F; ok "a suppression taken out is not listed" 'says "quality rules: none"'

# ---- a line moved without change -----------------------------------------------------------------------------------
back; printf 'import x\nconst a = 1\nconst b = 2\nconst c = 3\n  // eslint-disable-next-line no-alert -- the kiosk has no dialog\nalert(1)\n' > "$P/src/moved.ts"; F
ok "a suppression moved within its file is not listed as added" 'says "quality rules: none" && [ "$(grep -c "eslint-disable" "$IN")" = 0 ]'
ok "but its move is said" 'says "1 line moved within its file"'
back; git -C "$P" mv src/moved.ts src/renamed.ts; echo 'const d = 4' >> "$P/src/renamed.ts"; F; ok "a file renamed with its suppression is not listed" 'says "quality rules: none"'
back; printf 'const z = 1\n// eslint-disable-next-line no-alert -- the kiosk has no dialog\nconfirm(1)\n' > "$P/src/new.ts"; sed -i '2d' "$P/src/moved.ts"; F
ok "one that goes to another file is listed, and says where it left" 'has "- \`src/new.ts:2\`" && grep -F "src/new.ts:2" "$IN" | grep -qF "src/moved.ts"'
back; printf '// eslint-disable-next-line no-alert -- the kiosk has no dialog\nconfirm(1)\n' >> "$P/src/moved.ts"; F; ok "the same line written a second time is listed" 'has "- \`src/moved.ts:7\`"'

# ---- (1) a file that the profile names -------------------------------------------------------------------------------
back; sed -i 's/error/warning/' "$P/rules/style.cfg"; F; expect "a rule file changed" 0 $?
ok "is listed, with its changed lines alone" 'has "- \`rules/style.cfg\`" && has "- severity = error" && has "+ severity = warning" && ! has "keep = 1"'
back; mkdir -p "$P/pack"; echo 'rule: off' > "$P/pack/lint.config.js"; F; ok "a new rule file, never added to git" 'grep -F "pack/lint.config.js" "$IN" | grep -qF "new" && has "+ rule: off"'
back; git -C "$P" rm -q rules/gone.cfg; F; ok "a deleted rule file" 'grep -F "rules/gone.cfg" "$IN" | grep -qF "deleted" && has "- three"'
back; git -C "$P" mv rules/gone.cfg docs/gone.txt; F; ok "a rule file renamed out of its place" 'grep -F "rules/gone.cfg" "$IN" | grep -F "docs/gone.txt" | grep -qF "renamed"'
back; mkdir "$P/rules/é b"; echo 'q = "1"' > "$P/rules/é b/x y.cfg"; F; ok "a path with spaces and accents" 'has "- \`rules/é b/x y.cfg\`" && has "+ q = \"1\""'
back; printf -- '-- a/x\n++ b/y\n' > "$P/rules/style.cfg"; F; ok "a content that looks like a header of the diff" 'has "+ -- a/x" && has "+ ++ b/y" && has "- severity = error"'
back; echo "$P/lib" >> "$P/rules/style.cfg"; F; ok "no path of this machine" 'has "+ ./lib" && ! has "$P"'
back; echo '# shellcheck disable=SC1' > "$P/rules/a.sh"; F; ok "a rule file is not listed twice for one line" '[ "$(grep -c "shellcheck disable=SC1" "$IN")" = 1 ]'

# ---- (3) a test file deleted -----------------------------------------------------------------------------------------
back; git -C "$P" rm -q tests/add.test.ts tests/DoorTests.cs; F; expect "two test files deleted" 0 $?
ok "are listed" 'grep -F "tests/add.test.ts" "$IN" | grep -qF "test file deleted" && grep -F "tests/DoorTests.cs" "$IN" | grep -qF "test file deleted"'
back; git -C "$P" rm -q tests/DoorBehaviour.cs; F; ok "one that only its content shows to be a test" 'grep -F "tests/DoorBehaviour.cs" "$IN" | grep -qF "test file deleted"'
back; git -C "$P" rm -q tests/help.ts src/moved.ts; F; ok "neither a helper of the tests nor another file" 'says "quality rules: none"'
back; mkdir "$P/tests/sub"; git -C "$P" mv tests/add.test.ts tests/sub/plus.test.ts; F; ok "a test file moved is not listed" 'says "quality rules: none"'
back; git -C "$P" mv tests/add.test.ts tests/add.ts; F; ok "one renamed so that no runner takes it is listed" 'grep -F "tests/add.test.ts" "$IN" | grep -qF "tests/add.ts"'

# ---- the topics ------------------------------------------------------------------------------------------------------
topic() { # <name> <heading> <path>
  back; mkdir -p "$(dirname "$P/$3")"; echo x >> "$P/$3"; F; expect "topic $1" 0 $?
  ok "$1: picked, alone, with its text" 'grep -qx "topics: '"$1"'" "$W/log" && [ "$(grep -c "^## " "$IN")" = 1 ] && has "## '"$2"'" && [ -z "$(grep -vxF -f "$IN" "$HERE/topics/'"$1"'.md")" ]'
}
topic silent-failures "Silent failures" src/x.txt
topic tests "Tests" tests/x.txt
topic database "Database" db/2.sql
topic accessibility "Accessibility" ui/b.html
back; echo x >> "$P/other.txt"; F; ok "none picked: no text" 'says "topics: none" && [ ! -s "$IN" ]'
back; echo x >> "$P/ui/a.html"; echo x >> "$P/db/1.sql"; F; ok "two together, in a fixed order" 'grep -qx "topics: database, accessibility" "$W/log" && [ "$(grep "^## " "$IN" | paste -sd,)" = "## Database,## Accessibility" ]'
back; git -C "$P" rm -q db/1.sql; F; ok "a deleted file picks its topic" 'grep -qx "topics: database" "$W/log"'
back; git -C "$P" mv db/1.sql docs/1.sql; F; ok "a file moved out picks its topic" 'grep -qx "topics: database" "$W/log"'
ok "a topic alone says nothing of quality rules, and gives the pull request no line" 'says "quality rules: none" && ! has "Quality rules" && ! says "pull request:"'
back; echo x >> "$P/ui/a.html"; F; ok "what blocks is left to the repository's rules" 'has "AGENTS.md" && has "prevail"'
for t in quality-rules silent-failures tests database accessibility; do
  ok "$t: 12 lines at most, and what is not a finding" '[ -f "$HERE/topics/'"$t"'.md" ] && [ "$(wc -l < "$HERE/topics/'"$t"'.md")" -le 12 ] && grep -qi "not a finding" "$HERE/topics/'"$t"'.md"'
done

# ---- the profile's key -----------------------------------------------------------------------------------------------
prof() { jq "$1" "$P/.claude/agent-profile.json" > "$W/p.json"; }
G() { (cd "$P" && AGENT_PROFILE="$W/p.json" bash "$S" "$D") > "$W/log" 2>&1; }
back; prof 'del(.review_topics)'; sed -i 's/error/none/' "$P/rules/style.cfg"; echo '// @ts-ignore' > "$P/src/a.ts"; git -C "$P" rm -q tests/add.test.ts; G; expect "without the key" 0 $?
ok "the suppression and the deleted test are listed, no rule file, no topic" 'has "src/a.ts:1" && has "tests/add.test.ts" && ! has "rules/style.cfg" && says "topics: none" && ! has "## "'
prof '.review_topics = {"speed": ["**"]}'; G; expect "an unknown topic" 3 $?
ok "is named" 'says "review_topics.speed"'
prof '.review_topics = {tests: []}'; G; expect "a malformed key" 3 $?
prof '.review_topics = {tests: ["tests/**"]}'; G; ok "a key without the quality rules" 'says "topics: tests" && ! has "rules/style.cfg"'

# ---- usage -----------------------------------------------------------------------------------------------------------
(cd "$P" && bash "$S") > "$W/log" 2>&1; expect "no directory" 2 $?
(cd "$P" && bash "$S" "$P/docs") > "$W/log" 2>&1; expect "a directory inside the work tree" 2 $?
(cd "$W" && bash "$S" "$D") > "$W/log" 2>&1; expect "outside a work tree" 2 $?
back; echo '// @ts-ignore' > "$P/src/a.ts"; git -C "$P" add -A; git -C "$P" commit -qm two; F; ok "a commit of the branch counts too" 'has "src/a.ts:1"'
for c in "diff.noprefix true" "diff.mnemonicPrefix true" "diff.renames false" "color.diff always" "diff.interHunkContext 9" "diff.external true"; do
  back; git -C "$P" config ${c% *} ${c#* }; echo '// @ts-ignore' > "$P/src/a.ts"; git -C "$P" mv tests/add.test.ts tests/plus.test.ts; F
  ok "whatever git's own settings: $c" 'has "src/a.ts:1" && ! has "tests/add.test.ts"'; git -C "$P" config --unset ${c% *}
done

# ---- the input: its markers, its scan, a quote taken from the list ---------------------------------------------------
back; for i in $(seq 260); do echo "const v$i = $i // eslint-disable-line no-unused-vars"; done > "$P/src/many.ts"; F
{ echo "Review the diff below."; git -C "$P" diff main; echo "the output of step 6"; cat "$IN"; } > "$D/diff-c1-claude.in"
(cd "$P" && bash "$R" mark "$D/diff-c1-claude.in" && bash "$R" scan "$D/diff-c1-claude.in") > "$W/log" 2>&1; expect "the input is marked, then clean" 0 $?
jq -n --argjson m "$(jq -R . "$D/diff-c1-claude.in.markers" | jq -s .)" '{verdict: "block", summary: "s", resolutions: [], verification_obligations: [], non_blocking_findings: [], read_markers: $m,
  blocking_findings: [{title: "A rule silenced", detail: "d", location: "src/many.ts:7", evidence: {source: "input", quote: "- `src/many.ts:7`, ESLint silenced"}, basis: {kind: "requirement", reference: "r"},
  priority: "P1", trigger: "t", consequence: "c", regression: false, recommendation: "r", escalation: null}]}' > "$D/diff-c1-claude.json"
: > "$D/diff-c1-claude.ids"
(cd "$P" && bash "$R" check "$D/diff-c1-claude.json" "$D/diff-c1-claude.ids" --markers "$D/diff-c1-claude.in.markers") > "$W/log" 2>&1; expect "an answer with every marker passes" 0 $?
ok "a quote taken from the list is found" 'says "quote found in the input"'
back; echo "const t = 'gh""p_$(printf 'a%.0s' $(seq 36))' // eslint-disable-line" > "$P/src/t.ts"; F; (cd "$P" && bash "$R" scan "$IN") > "$W/log" 2>&1; expect "a secret in a listed line is still refused by the scan" 3 $?

# ---- the technologies of the change (atseandco/agent-delivery#82) -----------------------------------------------------
printf 'node_modules/\n.claude/logs/\n' >> "$P/.git/info/exclude"; export CLAUDE_CODE_SESSION_ID=s1; T="$HERE/technology.sh"; ST="$P/.claude/logs/runs/s1.technologies.json"
back; echo x >> "$P/src/moved.ts"; F; cp "$IN" "$W/without"; cp "$W/log" "$W/log.without"
jq '.technologies = [{name: "nextjs", root: "ui", paths: ["ui/**"], measure: "m"}]' "$P/.claude/agent-profile.json" > "$W/profile"; cp "$P/.claude/agent-profile.json" "$W/profile.before"
tech() { back; cp "$W/profile" "$P/.claude/agent-profile.json"; mkdir -p "$P/ui/node_modules/next/dist/docs/app"; echo '{"name":"next","version":"16.5.3"}' > "$P/ui/node_modules/next/package.json"; echo p > "$P/ui/node_modules/next/dist/docs/app/x.md"
  rm -f "$ST"; echo x >> "$P/src/moved.ts"; echo "$1" > "$D/list"; (cd "$P" && { bash "$T" select "$D" places "$D/list"; bash "$T" give "$D"; }) > "$W/log" 2>&1; }
tech ui/a.html; F; expect "a technology is given" 0 $?; ok "its text ends the file, the rest is the same" '[ "$(cat "$IN")" = "$(cat "$W/without"; echo; cat "$D/technology-reviewers.md")" ] && has "nextjs at \`ui\`, installed version 16.5.3"'
ok "  what is printed is the same" 'diff <(grep -v "agent-profile" "$W/log") "$W/log.without"'
tech docs/a.md; F; ok "none selected: the file is the same" 'cmp -s "$IN" "$W/without"'
tech ui/a.html; echo '{' > "$ST"; rm -f "$IN"; F; ok "the text cannot be composed: an error, and no file without it" '[ "$(tail -n 1 "$W/log" | grep -c technolog)" = 1 ] && [ ! -e "$IN" ]'
tech ui/a.html; F; mkdir "$W/bad"; printf '#!/usr/bin/env bash\nexit 1\n' > "$W/bad/mktemp"; chmod +x "$W/bad/mktemp"; (PATH="$W/bad:$PATH"; F); ok "it fails early: the file of an earlier cycle is not left" '[ ! -e "$IN" ]'
cp "$W/profile.before" "$P/.claude/agent-profile.json"; rm -f "$ST"

# ---- a large diff ----------------------------------------------------------------------------------------------------
back; mkdir "$P/big"; (cd "$P/big" && seq 1500 | while read -r i; do printf 'const skip%s = "x" // only a test, warning\n%.0s' $(seq 80) > "f$i.ts"; done); echo '// @ts-ignore' > "$P/big/f1.ts"
t0=$(date +%s%N); F; ms=$(( ($(date +%s%N) - t0) / 1000000 ))
ok "1,500 files and 120,000 lines in under 6 s ($ms ms)" '[ "$ms" -lt 6000 ] && has "- \`big/f1.ts:1\`" && [ "$(grep -c "^- " "$IN")" = 1 ]'
git -C "$P" add -A; git -C "$P" commit -qm big; git -C "$P" branch -qf main; git -C "$P" rm -rq big
t0=$(date +%s%N); F; ms=$(( ($(date +%s%N) - t0) / 1000000 ))
ok "the same, deleted ($ms ms)" '[ "$ms" -lt 6000 ] && says "quality rules: none"'

echo "== $pass passed, $fail failed"
[ "$fail" -eq 0 ]
