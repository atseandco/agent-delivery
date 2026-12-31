#!/usr/bin/env bash
# Tests for second-input.sh (issue #43): what the second reviewer is given in the second cycle of the diff review, the same, the
# correction or the whole, and what the records keep of it. Everything goes through review.sh, in a product repository built at
# runtime, with a stub in place of Codex. The real ajv-cli reads the outputs.
#
#   bash plugins/agent-delivery/skills/fix-issue/second-input.test.sh      # from the repository root
set -u
HERE="$(cd "$(dirname "$(realpath "$0")")" && pwd)"
R="$HERE/review.sh"
W="$(mktemp -d)"; trap 'rm -rf "$W"' EXIT
# The parts run side by side, each in a process and a product of its own; one alone: second-input.test.sh <part>
if [ $# -eq 0 ]; then
  parts="rules areas files version same input calls technology"
  for p in $parts; do bash "$0" "$p" > "$W/$p.out" 2>&1 & done; wait
  for p in $parts; do grep -v '^== ' "$W/$p.out"; tail -1 "$W/$p.out" | grep -q '^== ' || echo "FAIL the part $p did not end"; done > "$W/all"
  cat "$W/all"; passed="$(grep -c '^PASS' "$W/all")"; failed="$(grep -c '^FAIL' "$W/all")"
  echo "== $passed passed, $failed failed"; [ "$failed" -eq 0 ]; exit
fi
part() { [ "$PART" = "$1" ]; }; PART="$1"
export RUN_LOG_DIR="$W/runlog" TMPDIR="$W/tmp"; mkdir -p "$TMPDIR" "$W/bin"
unset CLAUDE_PROJECT_DIR AGENT_PROFILE
pass=0; fail=0
ok() { if eval "$2"; then echo "PASS $1"; pass=$((pass+1)); else echo "FAIL $1"; fail=$((fail+1)); [ ! -f "$W/log" ] || grep -E '^(second|version|codex: (input|level)|review.sh|scan|check: INV)' "$W/log" | sed 's/^/    /'; fi; }
expect() { ok "$1 (exit $2)" "[ $2 = $3 ]"; }

# ---- the product: a critical area, a sensitive one, a protected path, and the rest ------------------------------------
P="$W/product"; git init -q -b main "$P"; mkdir -p "$P"/{auth,billing,infra,docs,.claude}
for f in auth/door.ts billing/pay.ts infra/a.tf docs/a.md docs/b.md; do seq -f "$f line %g" 5 > "$P/$f"; done
printf '\0\1\2' > "$P/docs/logo.bin"; printf '.claude/logs/\nignored/\n' > "$P/.gitignore"
jq -n '{schema: "agent-profile/1", repository: "o/r", logins: {agent: "bot", maintainer: "maint"}, decisions_index: "docs/a.md",
  issues: {convention: "docs/a.md", classification: "labels", labels: []}, protected_paths: [{class: 9, patterns: ["infra/**"]}],
  verification: [{paths: ["**"], commands: ["true"]}],
  run_bounds: {attempts_per_issue: 3, main_moved_free_stops_per_issue: 2, minutes_per_run: 180, minutes_per_codex_review: 15},
  sensitive_areas: [{paths: ["billing/**"], stake: "what is paid"}],
  critical_areas: [{paths: ["auth/**"], stake: "who is let in"}]}' > "$P/.claude/agent-profile.json"
git -C "$P" config user.name t; git -C "$P" config user.email t@example.com
git -C "$P" add -A; git -C "$P" commit -qm init; git -C "$P" switch -qc work
g() { git -C "$P" "$@"; }

# Codex: keeps its input, and answers $W/answer.json with the read markers of that input, unless $W/unread exists
cat > "$W/bin/codex" <<STUB
#!/usr/bin/env bash
case "\$1" in --version) echo "codex-cli 9.8.7"; exit;; login) echo "Logged in using ChatGPT"; exit;; app-server) exit 1;; esac   # it serves no quota: codex-quota.sh then says "not known"
echo call >> "$W/calls"; cat > "$W/stdin"; out=""; model=""
while [ \$# -gt 0 ]; do case "\$1" in -o) out="\$2";; -m) model="\$2";; esac; shift; done
printf 'model: %s\nuser\n' "\$model" >&2; marks='[]'
[ -e "$W/unread" ] || marks="\$(grep -xE 'read-marker-[0-9]{10}' "$W/stdin" | jq -R . | jq -s .)"
jq --argjson m "\$marks" '.read_markers = \$m' "$W/answer.json" > "\$out"
printf 'tokens used\n1,234\n' >&2
STUB
chmod +x "$W/bin/codex"

output() { # <blocking: [[priority, location, source, quote]]> [<resolutions: [[id, status]]>]
  jq -n --argjson b "$1" --argjson r "${2:-[]}" '{verdict: (if $b == [] and all($r[]; .[1] == "resolved") then "approve" else "block" end), summary: "s",
    blocking_findings: [$b[] | {title: "a title of \(.[0])", detail: "the detail of the finding", location: .[1], evidence: {source: (.[2] // "input"), quote: (.[3] // "words that nobody wrote")},
      basis: {kind: "requirement", reference: "r"}, priority: .[0], trigger: "t", consequence: "c", regression: false, recommendation: "the recommendation of the finding", escalation: null}],
    verification_obligations: [], resolutions: [$r[] | {finding_id: .[0], status: .[1], evidence: "e"}], non_blocking_findings: [], read_markers: []}'; }

# ---- a first cycle, made once for each kind, then copied for each case ----------------------------------------------------
# The first diff: 20 changed lines, 14 in a file of main and 6 in a new one whose name has a space
back() { g switch -q work; g reset -q --hard main; g clean -qfdx; }
tree1() { back; seq -f "first added line %g" 14 >> "$P/docs/a.md"; seq -f "spaced line %g" 6 > "$P/docs/with space.md"; "${EXTRA:-:}"; g add -N .; }
(cd "$W" && echo "The issue's own words." > issue && echo "Direction: leave the door alone." > direction && printf 'step 6 passed in %s/docs\n' "$P" > verified && echo "# What to look at, from diff-focus" > focus)
jq -n '[{id: "O1", title: "first obligation", criterion: "criterion one", detail: "d", priority: "P1"}, {id: "O2", title: "second obligation", criterion: "criterion two", detail: "d", priority: "P1"}]' > "$W/obligations.json"
version() { (cd "$P" && bash "$R" version "$D/diff-c1") > "$W/log" 2>&1; }
mark() { bash "$R" mark "$1" > /dev/null; }
send() { (cd "$P" && PATH="$W/bin:$PATH" bash "$R" codex "$D/$1.in" "$D/$1.json" "$D/$1" "$D/$1.ids") > "$W/log" 2>&1; }
begin() { # <name> <Codex's output> <the subagent's>: the whole first cycle, in $W/t-<name>
  D="$W/t-$1"; mkdir -p "$D"; tree1; cp "$W/obligations.json" "$D/"; cp "$W/focus" "$D/diff-focus.md"; version
  for who in codex claude; do
    { echo "Review the diff."; g diff main; } > "$D/diff-c1-$who.in"; mark "$D/diff-c1-$who.in"; printf 'O1\tP1\tfirst obligation\nO2\tP1\tsecond obligation\n' > "$D/diff-c1-$who.ids"
  done
  printf '%s' "$2" > "$W/answer.json"; send diff-c1-codex
  jq --argjson m "$(jq -R . "$D/diff-c1-claude.in.markers" | jq -s .)" '.read_markers = $m' <<< "$3" > "$D/diff-c1-claude.json"
}
OPEN="$(output '[["P1","docs/a.md:8"]]' '[["O1","unresolved"],["O2","resolved"]]')"; CLEAN="$(output '[]' '[["O1","resolved"],["O2","resolved"]]')"
BLOCKS="$(output '[["P1","docs/a.md:9"]]' '[["O1","resolved"],["O2","resolved"]]')"
n=0
take() { n=$((n+1)); D="$W/d$n"; cp -a "$W/t-$1" "$D"; tree1; rm -f "$W/unread" "$W/calls"; echo '{"X1": "the author changed the ninth line", "O1": "the author met criterion one"}' > "$D/changes.json"; }
second() { (cd "$P" && bash "$R" second "$D/diff-c2" 7 --issue "$W/issue" --output "$W/verified" --changes "$D/changes.json" "$@") > "$W/log" 2>&1; }
word() { # <name> <word> <rule, a pattern> <what decided it, a pattern>
  ok "$1: $2" "[ \"\$(grep -c '^second: .*; rule: ' '$W/log')\" = 1 ] && grep -qxE 'second: $2; rule: $3; decided by: $4' '$W/log' && [ \"\$(jq -r .input '$D/diff-c2-codex.input.json')\" = $2 ]"; }
is_whole() { ok "  the input is the whole diff" 'grep -qxF "+first added line 1" "$D/diff-c2-codex.in" && grep -qxF "+spaced line 6" "$D/diff-c2-codex.in"'; }
edit() { sed -i 's/^first added line 9$/corrected line 9/' "$P/docs/a.md"; }   # 2 changed lines
again() { second; expect "$1" 0 $?; word "$1" "${@:2}"; }                          # <name> <word> <rule> <by>

# ---- each rule alone ---------------------------------------------------------------------------------------------------------
if part rules; then
begin open "$OPEN" "$CLEAN"; ok "the first cycle of these tests is a real one" '[ -s "$D/diff-c1-codex.json" ] && [ -s "$D/diff-c1-codex.before" ]'
take open; edit; again "a small correction" correction ".+at most half.*" "2 of 20 changed lines"
take open; seq -f "more %g" 10 >> "$P/docs/a.md"; again "exactly half" correction ".+at most half.*" "10 of 20 changed lines"
take open; seq -f "more %g" 11 >> "$P/docs/a.md"; again "one line more" whole ".+more than half.*" "11 of 20 changed lines"; is_whole
take open; edit; echo "I could not review." > "$D/diff-c1-codex.json"; echo '{"O1": "x", "O2": "y"}' > "$D/changes.json"; again "its first output refused" whole ".*first output.*refused.*" none; is_whole
ok "  the check's error is in the input, without an identifier" 'grep -qF "not a JSON document" "$D/diff-c2-codex.in" && ! grep -qw X1 "$D/diff-c2-codex.in"'
take open; edit; jq '.blocking_findings[0].priority = "P0"' "$D/diff-c1-codex.json" > "$W/x"; cp "$W/x" "$D/diff-c1-codex.json"; again "a P0 of the second reviewer" whole ".*P0.*" "docs/a.md:8"; is_whole
take open; edit; output '[["P0","docs/b.md:1"]]' '[["O1","resolved"],["O2","resolved"]]' | jq --slurpfile o "$D/diff-c1-claude.json" '.read_markers = $o[0].read_markers' > "$W/x"; cp "$W/x" "$D/diff-c1-claude.json"; again "a P0 of the subagent" whole ".*P0.*" "docs/b.md:1"
take open; edit; echo 'not JSON, with a "P0" in it' > "$D/diff-c1-claude.json"; again "a P0 in a refused output of the subagent" whole ".*P0.*" ".+"
take open; edit; echo "not JSON" > "$D/diff-c1-claude.json"; again "a refused output of the subagent, no P0 in it" correction ".+" ".+"
take open; edit; rm "$D/diff-c1-claude.json"; again "no output of the subagent" whole ".*subagent.*" none
take open; edit; g switch -q main; g commit -q --allow-empty -m moved; g switch -q work; again "main is another commit" whole ".*main.*" "[0-9a-f]+"; is_whole; g branch -qf main main~1
take open; mv "$D/diff-c1-codex.json" "$W/x"; second; expect "no first output of the second reviewer: nothing is built" 2 $?; ok "  it is named" 'grep -qF "diff-c1-codex.json" "$W/log" && [ ! -e "$D/diff-c2-codex.in" ]'
fi

# ---- what the correction enters ----------------------------------------------------------------------------------------------
if part areas; then
begin open "$OPEN" "$CLEAN"
take open; echo more >> "$P/auth/door.ts"; again "a file of a critical area" whole ".*critical area.*" auth/door.ts; is_whole
take open; echo more >> "$P/billing/pay.ts"; again "a file of a sensitive area" whole ".*sensitive area.*" billing/pay.ts
take open; echo more >> "$P/infra/a.tf"; again "a protected path" whole ".*protected path.*" infra/a.tf
take open; echo more >> "$P/docs/b.md"; again "a file that nothing names" correction ".+" ".+"
take open; echo x > "$P/auth/new.ts"; again "a new file of a critical area" whole ".*critical area.*" auth/new.ts
take open; g mv auth/door.ts docs/door.ts; again "a file moved out of a critical area" whole ".*critical area.*" auth/door.ts
take open; echo '{' > "$P/.claude/agent-profile.json"; again "a profile that the correction broke" whole ".*profile.*" none
entered() { echo first >> "$P/auth/door.ts"; echo first >> "$P/billing/pay.ts"; echo first >> "$P/infra/a.tf"; }; EXTRA=entered
begin entered "$OPEN" "$CLEAN"
take entered; echo more >> "$P/auth/door.ts"; echo more >> "$P/billing/pay.ts"; echo more >> "$P/infra/a.tf"; again "files of these areas that the first diff touched" correction ".+" "3 of 23 changed lines"
take entered; echo more >> "$P/docs/a.md"; jq '.level = "careful"' "$D/diff-c1-codex.call.json" > "$W/x"; cp "$W/x" "$D/diff-c1-codex.call.json"; again "a critical area that no critical call has read whole" whole ".*no critical call.*" auth/door.ts
take entered; echo x > "$P/auth/other.ts"; again "another file of an area that it touched" whole ".*critical area.*" auth/other.ts
fi

# ---- the files of a correction --------------------------------------------------------------------------------------------------
if part files; then
begin open "$OPEN" "$CLEAN"; I='$D/diff-c2-codex.in'
shows() { ok "  $1" "$2"; ok "  and not what did not change" '! grep -qxF "+first added line 1" "$D/diff-c2-codex.in"'; }
take open; printf 'made\n' > "$P/docs/made here.md"; again "a file created, not followed yet, a space in its name" correction ".+" "1 of 20 changed lines"
shows "it is shown, and listed" "grep -qxF '+made' $I && grep -qE '^A.+docs/made here\.md$' $I && grep -qF 'docs/with space.md' $I"
ok "  the index does not know it" '[ -z "$(g ls-files "docs/made here.md")" ]'
take open; rm "$P/docs/b.md"; again "a file of main deleted" correction ".+" "5 of 20 changed lines"; shows "it is shown, and listed as deleted" "grep -qxF -e '-docs/b.md line 5' $I && grep -qE '^D.+docs/b\.md$' $I"
take open; rm "$P/docs/with space.md"; again "a file of the first diff deleted" correction ".+" "6 of 20 changed lines"; shows "it is shown, and is no file of the whole diff any more" "grep -qxF -e '-spaced line 6' $I && ! grep -qE '^[AMD].+docs/with space\.md$' $I"
take open; g mv docs/b.md docs/c.md; again "a file renamed" correction ".+" "10 of 20 changed lines"; shows "both names" "grep -qE '^D.+docs/b\.md$' $I && grep -qE '^A.+docs/c\.md$' $I"
take open; g checkout -q main -- docs/a.md; again "a file put back as it is on main" whole ".+more than half.*" "14 of 20 changed lines"
small() { echo one >> "$P/docs/b.md"; }; EXTRA=small; begin small "$OPEN" "$CLEAN"
take small; g checkout -q main -- docs/b.md; again "  a small one" correction ".+" "1 of 21 changed lines"; shows "what it loses is shown" "grep -qxF -e '-one' $I"; EXTRA=""
take open; : > "$P/docs/empty.md"; again "an empty file" correction ".+" "0 of 20 changed lines"; shows "it is shown" "grep -qF 'docs/empty.md' $I"
take open; chmod +x "$P/docs/b.md"; again "a mode alone is a change" correction ".+" "0 of 20 changed lines"; shows "it is shown" "grep -qF 'new mode 100755' $I"
take open; ln -s b.md "$P/docs/link.md"; again "a link" correction ".+" "1 of 20 changed lines"; shows "its target is not read" "! grep -qF 'docs/b.md line 5' $I"
take open; printf '\0\7' > "$P/docs/logo.bin"; again "a binary file" whole ".*binary.*" "docs/logo.bin"
bin() { printf '\0\7' > "$P/docs/logo.bin"; }; EXTRA=bin; begin bin "$OPEN" "$CLEAN"; EXTRA=bin
take bin; edit; again "a binary file that only the first diff changed" correction ".+" "2 of 20 changed lines"; EXTRA=""
take open; mkdir "$P/ignored"; echo secret-of-this-machine > "$P/ignored/x"; edit; again "a file that git ignores" correction ".+" "2 of 20 changed lines"; ok "  it is nowhere in the input" '! grep -rqF "secret-of-this-machine" "$D"'
take open; echo 'docs/with space.md' >> "$P/.gitignore"; g rm -q --cached "docs/with space.md" 2> /dev/null; again "a file of the first diff that git ignores now" correction ".+" "7 of 20 changed lines"
spaced() { echo x > "$P/docs/ends with a space "; }; EXTRA=spaced; begin spaced "$OPEN" "$CLEAN"
take spaced; edit; again "a name that ends with a space" correction ".+" "2 of 21 changed lines"; ok "  that file has not changed" '! sed "/^# The files of the whole/,\$d" "$D/diff-c2-codex.in" | grep -qF "ends with a space"'; EXTRA=""
take open; echo x > "$P/docs/two
lines.md"; again "a name that holds a line break" whole ".*compared.*" none
fi

# ---- the version kept, and what is left as it was -------------------------------------------------------------------------------
if part version; then
begin open "$OPEN" "$CLEAN"; V='$D/diff-c1.version'
state() { g ls-files --stage --debug | grep -v 'ctime\|mtime\|dev:\|uid:'; g status --porcelain; g stash list; g rev-parse HEAD main; g for-each-ref; find "$P/.git/objects" -type f | sort; (cd "$P" && find . -path ./.git -prune -o -type f -exec sha256sum {} + | sort); }
tree1; echo untracked > "$P/docs/not followed.md"; echo stashed >> "$P/docs/b.md"; g stash push -q docs/b.md; echo staged >> "$P/docs/b.md"; g add docs/b.md
state > "$W/s1"; D="$W/fresh"; mkdir "$D"; version; expect "version" 0 $?; state > "$W/s2"
ok "  the work tree, the index, the stash and the history are as they were" 'cmp "$W/s1" "$W/s2"'
ok "  a file that git does not follow yet is in it" "grep -rqxF untracked $V"
ok "  what it holds is outside the repository" '[ -z "$(find "$P" -newer "$W/s1" -type f -not -path "*/.git/*" | tee "$W/log")" ]'
g stash drop -q
take open; edit; echo untracked > "$P/docs/not followed.md"; state > "$W/s1"; second; expect "second" 0 $?; state > "$W/s2"; ok "  leaves them as they were too" 'cmp "$W/s1" "$W/s2"'
ok "  and nothing in the temporary directory" '[ -z "$(ls -A "$TMPDIR" | grep -vx node-compile-cache | tee "$W/log")" ]'
gone=".*first cycle.*(missing|altered).*"
take open; edit; rm -r "$D/diff-c1.version"; again "a first version removed" whole "$gone" none; is_whole
take open; edit; f="$(grep -rlF "spaced line 6" "$D/diff-c1.version")"; echo more >> "$f"; again "a file of it altered" whole "$gone" none
take open; edit; rm "$(grep -rlF "spaced line 6" "$D/diff-c1.version")"; again "a file of it removed" whole "$gone" none
take open; edit; for f in "$D"/diff-c1.version/*; do [ ! -f "$f" ] || sed -i 's/with space/without space/' "$f"; done; again "its list altered" whole "$gone" none
take open; edit; version; expect "a version is not taken again once the second reviewer has answered" 12 $?; again "  the one of the first cycle serves" correction ".+" "2 of 20 changed lines"
take open; edit; rm "$D"/diff-c1-codex.{json,call.json}; version; cp "$W/t-open"/diff-c1-codex.{json,call.json} "$D/"; again "a version that is not the tree that the second reviewer read" whole "$gone" none
take open; edit; rm "$D/diff-c1-codex.before"; again "nothing tells which tree it read" whole "$gone" none
D="$W/fresh2"; mkdir "$D"; tree1; version; edit; version; expect "taken again while the first call is not made" 0 $?; ok "  the last one is kept" "grep -rqxF 'corrected line 9' $V"
g worktree add -q --detach "$W/linked" main; seq 8 >> "$W/linked/docs/a.md"; D="$W/fresh4"; mkdir "$D"; (cd "$W/linked" && bash "$R" version "$D/diff-c1") > "$W/log" 2>&1; expect "in a linked worktree" 0 $?
ok "  it keeps that tree" 'grep -qE "^version: 1 file\(s\), 8 changed lines" "$W/log"'; g worktree remove --force "$W/linked"
g branch -qm main trunk; D="$W/fresh3"; mkdir "$D"; version; expect "without a main: no version" 2 $?; ok "  said, and nothing half made" '[ -z "$(ls -A "$D")" ] && grep -qF "whole" "$W/log"'; g branch -qm trunk main
(cd "$P" && bash "$R" version "$P/diff-c1") > "$W/log" 2>&1; expect "a version inside the repository is refused" 2 $?; ok "  for that reason" 'grep -qF "inside the repository" "$W/log"'
(cd "$P" && bash "$R" version "$D/plan-c1") > "$W/log" 2>&1; expect "the diff review only" 2 $?; ok "  for that reason" 'grep -qF "diff-c1" "$W/log"'
fi

# ---- nothing changed ----------------------------------------------------------------------------------------------------------------
if part same; then
begin open "$OPEN" "$CLEAN"; begin clean "$CLEAN" "$BLOCKS"
decide() { (cd "$P" && bash "$R" decide diff 2 "$D/diff-c2-claude.json" "$D/diff-c1-codex.json" "$D/diff-c2-claude.ids" "$D/diff-c2-codex.ids") > "$W/log" 2>&1; }
claude2() { output '[]' "[[\"C1\",\"$1\"]]" > "$D/diff-c2-claude.json"; printf 'C1\tP1\ta title\n' > "$D/diff-c2-claude.ids"; }
take clean; echo '{}' > "$D/changes.json"; again "nothing changed, a first output that approves" same "nothing changed.*" none
ok "  no input to send, no identifier" '[ ! -e "$D/diff-c2-codex.in" ] && [ -f "$D/diff-c2-codex.ids" ] && [ ! -s "$D/diff-c2-codex.ids" ]'
ok "  the output to give decide is named" 'grep -qF "$D/diff-c1-codex.json" "$W/log"'
claude2 resolved; decide; expect "decide takes the first output as the second cycle's" 0 $?; ok "  and continues" 'grep -qx "decide: continue" "$W/log"'
claude2 unresolved; decide; ok "  the subagent's own answer still counts" 'grep -qx "decide: draft" "$W/log"'
send diff-c2-codex; expect "the second reviewer is not called" 2 $?; ok "  nothing was sent" '[ ! -e "$W/calls" ]'
take clean; claude2 resolved; : > "$D/diff-c2-codex.ids"; decide; expect "decide refuses a first output that no script kept" 2 $?; ok "  for that reason" 'grep -qF "second" "$W/log"'
take clean; edit; echo '{}' > "$D/changes.json"; second; claude2 resolved; decide; expect "  or after a correction" 2 $?
take clean; echo '{}' > "$D/changes.json"; second; claude2 resolved; jq '.summary = "other"' "$D/diff-c1-codex.json" > "$W/x"; cp "$W/x" "$D/diff-c1-codex.json"; decide; expect "  or one changed since" 2 $?
take open; again "nothing changed, a blocking finding" whole "nothing changed.*open.*" O1; is_whole
take clean; jq '.verdict = "block" | .resolutions[0].status = "unresolved"' "$D/diff-c1-codex.json" > "$W/x"; cp "$W/x" "$D/diff-c1-codex.json"; echo '{"O1": "none"}' > "$D/changes.json"; again "nothing changed, an obligation unresolved" whole "nothing changed.*open.*" O1
take clean; jq '.verification_obligations = [{title: "t", detail: "d", location: "docs/a.md:1", basis: {kind: "requirement", reference: "r"}, priority: "P1", criterion: "c"}]' "$D/diff-c1-codex.json" > "$W/x"; cp "$W/x" "$D/diff-c1-codex.json"; echo '{}' > "$D/changes.json"; again "nothing changed, an obligation of its own" whole "nothing changed.*open.*" ".+"
fi

# ---- the input ---------------------------------------------------------------------------------------------------------------------------
if part input; then
begin open "$OPEN" "$CLEAN"; I='$D/diff-c2-codex.in'
has() { ok "  it holds $1" "grep -qF -e '$2' $I"; }
take open; edit; second --direction "$W/direction"; expect "a correction" 0 $?
ok "  it holds the issue and its number" "grep -qF 'own words.' $I && head -1 $I | grep -qF '#7'"
has "the maintainer's direction" "leave the door alone"; has "the title of its finding" "a title of P1"; has "its detail" "the detail of the finding"; has "its recommendation" "the recommendation of the finding"
has "what the author changed for it" "the author changed the ninth line"; has "its unresolved obligation" "criterion one"; has "what the author did for that one" "the author met criterion one"
has "the text of diff-focus" "from diff-focus"; has "the output of step 6, without the path of the repository" "step 6 passed in ./docs"
ok "  the difference between the two versions" "grep -qxF -e '-first added line 9' $I && grep -qxF '+corrected line 9' $I && grep -qxF 'diff --git a/docs/a.md b/docs/a.md' $I"
ok "  not the whole diff, nor what it resolved" "! grep -qxF '+first added line 1' $I && ! grep -qF 'criterion two' $I"
ok "  the files of the whole diff" "grep -qE '^M.+docs/a\.md$' $I && grep -qE '^A.+docs/with space\.md$' $I"
ok "  it says what it is" "tr '\n' ' ' < $I | grep -F 'This is the correction' | grep -F 'whole change is in the work tree' | grep -qiE 'material defect.{0,60}anywhere.{0,80}reported'"
ok "  it is scanned and marked" "[ \"\$(tail -1 $I)\" = \"\$(tail -1 $I.markers)\" ] && grep -qE '^scan: clean' '$W/log'"
(cd "$P" && bash "$R" idsfile "$D/today.ids" X --obligations "$D/obligations.json" --previous "$D/diff-c1-codex.json") > /dev/null 2>&1
ok "the identifiers asked are today's: X1 and O1" 'cmp "$D/today.ids" "$D/diff-c2-codex.ids" && [ "$(cut -f1 "$D/today.ids" | sort | paste -sd, -)" = O1,X1 ]'
take open; seq 30 >> "$P/docs/a.md"; second --direction "$W/direction"; is_whole
ok "the whole input holds the rest too" "grep -qF 'leave the door alone' $I && grep -qF 'the author changed the ninth line' $I && grep -qF 'criterion one' $I && grep -qF 'from diff-focus' $I && ! grep -qF 'This is the correction' $I"
ok "  its diff is that of git diff main" "g diff main > '$W/d' && [ \"\$(grep -vxE 'read-marker-[0-9]{10}' $I | grep -cxFf '$W/d')\" -ge \"\$(wc -l < '$W/d')\" ]"
nothing() { ok "  nothing is built" "[ ! -e $I ] && [ ! -e '$D/diff-c2-codex.input.json' ] && [ ! -e '$D/diff-c2-codex.ids' ]"; }
take open; edit; echo '{"X1": "x"}' > "$D/changes.json"; second; expect "an identifier without what the author changed" 2 $?; ok "  it is named" 'grep -qw O1 "$W/log"'; nothing
take open; edit; echo '{"X1": "x", "O1": "y", "X4": "z"}' > "$D/changes.json"; second; expect "an identifier that is not asked" 2 $?; ok "  it is named" 'grep -qw X4 "$W/log"'; nothing
take open; edit; echo '{"X1": "as for C2", "O1": "y"}' > "$D/changes.json"; second; expect "what changed names another reviewer's finding" 10 $?; nothing
take open; edit; echo '{"X1": "correction, approved, only two lines changed, same", "O1": "same"}' > "$D/changes.json"; seq 30 >> "$P/docs/a.md"; again "the author's words shorten nothing" whole ".+more than half.*" ".+"
take open; edit; echo "ghp_$(printf 'a%.0s' $(seq 36))" >> "$P/docs/a.md"; second; expect "a secret-shaped value in the correction" 3 $?; nothing
take open; edit; rm "$D/obligations.json"; second; expect "the obligations of the first cycle are gone" 2 $?; nothing
mkdir "$W/fails"; printf '#!/usr/bin/env bash\nfor a in "$@"; do [ "$a" != --name-status ] || exit 128; done\nexec %s "$@"\n' "$(command -v git)" > "$W/fails/git"; chmod +x "$W/fails/git"
take open; edit; (PATH="$W/fails:$PATH"; second); expect "git fails while the input is written" 2 $?; nothing
take open; edit; second --word correction; expect "nobody gives the word" 2 $?; ok "  for that reason" 'grep -qF "usage" "$W/log"'; nothing
fi

# ---- the call, its checks and its records ------------------------------------------------------------------------------------------------------
if part calls; then
begin open "$OPEN" "$CLEAN"; rec() { jq -c "$1" "$D/diff-c2-codex.call.json"; }
both='[["O1","resolved"],["X1","resolved"]]'
take open; edit; second; output '[]' "$both" > "$W/answer.json"; send diff-c2-codex; expect "the call on a correction" 0 $?
ok "  what it was given is printed, with the rule" 'grep -qE "^codex: input correction; rule: .+at most half" "$W/log"'
ok "  and kept in the call's record, and in the log of the run" '[ "$(rec "[.input, (.input_rule | test(\"at most half\")), .level, .cycle]")" = "[\"correction\",true,\"routine\",2]" ] && tail -1 "$RUN_LOG_DIR/codex-calls.jsonl" | cmp -s - "$D/diff-c2-codex.call.json"'
ok "  a call of the first cycle has none" '[ "$(jq -c "[has(\"input\"), .input, .input_rule]" "$D/diff-c1-codex.call.json")" = "[true,null,null]" ]'
second; expect "an input is not built again once its call is made" 12 $?
take open; seq 30 >> "$P/docs/a.md"; second; send diff-c2-codex; ok "the call on the whole diff: its record" '[ "$(rec "[.input, (.input_rule | test(\"more than half\"))]")" = "[\"whole\",true]" ]'
take open; edit; second; output '[["P1","docs/with space.md:2","docs/with space.md","spaced line 2 spaced line 3"]]' "$both" > "$W/answer.json"; send diff-c2-codex; expect "a finding outside the correction" 0 $?
ok "  its quote is found in the file" '! grep -qF "spaced line 2" "$D/diff-c2-codex.in" && grep -qE "^evidence: .*quote found in docs/with space.md, line 2" "$W/log"'
take open; edit; second; output '[]' "$both" > "$W/answer.json"; touch "$W/unread"; send diff-c2-codex; expect "the read markers of a correction are asked for" 5 $?; ok "  for that reason" 'grep -qF "INVALID read markers" "$W/log"'
rm "$W/unread"; (cd "$P" && bash "$R" repeat "$D/diff-c2-codex") > "$W/log" 2>&1; expect "  its repeat" 0 $?; send diff-c2-codex; expect "  is sent" 0 $?; ok "  and has the same kind of input" '[ "$(rec .input)" = "\"correction\"" ]'
take open; edit; second; output '[]' '[["X1","resolved"]]' > "$W/answer.json"; send diff-c2-codex; expect "an identifier left out of the answer" 5 $?; ok "  it is named" 'grep -qF "not answered O1" "$W/log"'
take open; edit; second; rm -f "$W/calls"; echo "nothing else to see" >> "$D/diff-c2-codex.in"; send diff-c2-codex; expect "an input changed since the script built it" 2 $?; ok "  is not sent" '[ ! -e "$W/calls" ]'
take open; edit; { echo "Only this."; } > "$D/diff-c2-codex.in"; mark "$D/diff-c2-codex.in"; printf 'X1\tP1\tt\n' > "$D/diff-c2-codex.ids"; send diff-c2-codex; expect "an input that the script did not build" 2 $?; ok "  is not sent, and the way is said" '[ ! -e "$W/calls" ] && grep -qF "review.sh second" "$W/log"'
fi

# ---- the text of the technologies (atseandco/agent-delivery#82) ------------------------------------------------------------------
if part technology; then
back; jq '.technologies = [{name: "nextjs", root: "web", paths: ["docs/**"], measure: "m"}]' "$P/.claude/agent-profile.json" > "$W/p" && cp "$W/p" "$P/.claude/agent-profile.json"
echo node_modules/ >> "$P/.gitignore"; mkdir "$P/web"; echo w > "$P/web/w"; g add -A; g commit -qm tech; g update-ref refs/heads/main work; export CLAUDE_CODE_SESSION_ID=s1
begin open "$OPEN" "$CLEAN"; I='$D/diff-c2-codex.in'; REV='$D/technology-reviewers.md'; ST="$RUN_LOG_DIR/s1.technologies.json"
give() { mkdir -p "$P/web/node_modules/next/dist/docs/app"; echo '{"name":"next","version":"16.5.3"}' > "$P/web/node_modules/next/package.json"; echo p > "$P/web/node_modules/next/dist/docs/app/x.md"
  rm -f "$ST"; echo "$1" > "$D/list"; (cd "$P" && { bash "$HERE/technology.sh" select "$D" places "$D/list"; bash "$HERE/technology.sh" give "$D"; }) > /dev/null 2>&1; }
once() { ok "  the text of the technologies, once and whole" "[ \"\$(grep -cxF '# The technologies of this change' $I)\" = 1 ] && [[ \"\$(< $I)\" == *\"\$(< $REV)\"* ]]"; }
# A step 6 (atseandco/agent-delivery#83): the measure, then its table and the line on the development server in the output that both reviewers get
cp "$W/verified" "$W/suites"; mkdir -p "$W/stub"; printf '#!/usr/bin/env bash\necho "measure: {\\"what\\": \\"/\\", \\"value\\": $(cat "%s"), \\"unit\\": \\"kB\\", \\"ceiling\\": 200}"\n' "$W/kb" > "$W/stub/m"; chmod +x "$W/stub/m"; echo 100 > "$W/kb"; export PATH="$W/stub:$PATH"
weigh() { (cd "$P" && bash "$HERE/technology.sh" measure after "$D") > /dev/null 2>&1; { cat "$W/suites"; cat "$D/measure.md"; echo "Development server: errors read, none at ${1:-100}."; } > "$W/verified"; (cd "$P" && bash "$HERE/technology.sh" measured output "$W/verified") > /dev/null 2>&1; }
take open; edit; give docs/a.md; weigh; second; expect "a correction" 0 $?; ok "  its word is the one it has without a technology" 'grep -qE "^second: correction; rule: .+at most half" "$W/log"'; once
take open; edit; give docs/a.md; rm "$D/diff-focus.md" "$D/technology-reviewers.md"; weigh; second; expect "neither diff-focus.md nor the text of the reviewers is there" 0 $?; once
take open; edit; give docs/a.md; cat "$D/technology-reviewers.md" >> "$D/diff-focus.md"; weigh; second; expect "diff-focus.md holds it already" 0 $?; once
take open; edit; give docs/a.md; { cat "$W/focus"; echo; cat "$D/technology-reviewers.md"; } > "$D/diff-focus.md"; echo '{"name":"next","version":"16.4.0"}' > "$P/web/node_modules/next/package.json"
(cd "$P" && { bash "$HERE/technology.sh" select "$D" places "$D/list"; bash "$HERE/technology.sh" give "$D"; }) > /dev/null 2>&1; weigh; second; expect "diff-focus.md is of an earlier cycle" 0 $?; once; ok "  the current one, and the rest of the file" "grep -qF 'version 16.4.0' $I && ! grep -qF 'version 16.5.3' $I && grep -qF 'from diff-focus' $I"
take open; seq 30 >> "$P/docs/a.md"; give docs/a.md; : > "$D/diff-focus.md"; weigh; second; ok "the whole diff, diff-focus.md empty" 'grep -qE "^second: whole; rule: .+more than half" "$W/log"'; once
take open; edit; give docs/a.md; weigh; cp "$W/verified" "$W/old"; echo 150 > "$W/kb"; weigh 150; cp "$W/verified" "$W/new"; cp "$W/old" "$W/verified"; second; expect "the output of a step 6 that is not the latest" 2 $?; ok "  nothing is marked" "[ ! -e '$D/diff-c2-codex.in.markers' ]"
take open; edit; give docs/a.md; weigh 150; second; expect "that of the latest" 0 $?; ok "  the correction holds its values and its line" "grep -qF '| 150 kB |' $I && grep -qxF 'Development server: errors read, none at 150.' $I"; cp "$W/suites" "$W/verified"
take open; edit; give docs/a.md; echo web/w > "$D/list"; (cd "$P" && bash "$HERE/technology.sh" select "$D" plan "$D/list") > /dev/null 2>&1; second; expect "a selection that is empty" 0 $?; ok "  adds nothing" "! grep -qF 'The technologies of this change' $I"
take open; edit; give docs/a.md; echo '{' > "$ST"; second; expect "the text cannot be composed" 2 $?; ok "  no input is built" "[ ! -e $I ] && [ ! -e '$D/diff-c2-codex.input.json' ]"
fi

echo "== $pass passed, $fail failed"
[ "$fail" -eq 0 ]
