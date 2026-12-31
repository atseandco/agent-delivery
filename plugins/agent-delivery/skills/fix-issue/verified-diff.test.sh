#!/usr/bin/env bash
# Tests plugins/agent-delivery/skills/fix-issue/verified-diff.sh (issue #494): the fingerprint of what step 6
# verified, so that step 7 runs step 6 again only when the work tree changed since its latest
# output. Every repository lives under mktemp -d.
#
#   bash plugins/agent-delivery/skills/fix-issue/verified-diff.test.sh   # from the repository root
set -u
VD="$(cd "$(dirname "$(realpath "$0")")" && pwd)/verified-diff.sh"
W="$(mktemp -d)"; trap 'rm -rf "$W"' EXIT
pass=0; fail=0
expect() { if [ "$2" = "$3" ]; then echo "PASS $1 (exit $3)"; pass=$((pass+1)); else echo "FAIL $1 (expected $2, got $3)"; fail=$((fail+1)); fi; }
ok() { if eval "$2"; then echo "PASS $1"; pass=$((pass+1)); else echo "FAIL $1"; fail=$((fail+1)); fi; }
vd() { local rc=0; ( cd "$Rp" && bash "$VD" "$@" ) > "$W/out" 2>&1 || rc=$?; echo "$rc"; }

Rp="$W/repo"; O="$W/scratch/verify-1.txt"; mkdir -p "$Rp" "$W/scratch"
git -C "$Rp" init -q -b main
git -C "$Rp" config user.email t@example.invalid; git -C "$Rp" config user.name t
printf 'ignored.log\n' > "$Rp/.gitignore"; printf 'a\n' > "$Rp/a.txt"
git -C "$Rp" add -A; git -C "$Rp" commit -qm init
printf 'b\n' > "$Rp/a.txt"; echo "tests passed" > "$O"

# 1. record, then check on the same tree: unchanged
expect "record" 0 "$(vd record "$O")"
ok "record: fingerprint stored next to the output" '[ -s "$O.verified" ]'
expect "check, nothing changed" 0 "$(vd check "$O")"
expect "check again: the record is not consumed" 0 "$(vd check "$O")"
# 2. a tracked file changed: changed; changed back: unchanged
printf 'c\n' > "$Rp/a.txt"
expect "tracked file changed" 1 "$(vd check "$O")"
printf 'b\n' > "$Rp/a.txt"
expect "tracked file changed back" 0 "$(vd check "$O")"
# 3. a new, untracked file counts; an ignored one does not
printf 'x\n' > "$Rp/ignored.log"
expect "ignored file added" 0 "$(vd check "$O")"
printf 'n\n' > "$Rp/new.txt"
expect "untracked file added" 1 "$(vd check "$O")"
expect "record with the new file" 0 "$(vd record "$O")"
printf 'm\n' > "$Rp/new.txt"
expect "the new file's content changed" 1 "$(vd check "$O")"
printf 'n\n' > "$Rp/new.txt"
# 4. a staged change counts like an unstaged one
git -C "$Rp" add a.txt
expect "staging alone changes nothing" 0 "$(vd check "$O")"
printf 'd\n' > "$Rp/a.txt"; git -C "$Rp" add a.txt
expect "staged change" 1 "$(vd check "$O")"
printf 'b\n' > "$Rp/a.txt"; git -C "$Rp" add a.txt
# 5. a new commit changes the fingerprint, even with the same files (a rebase, a commit)
git -C "$Rp" add -A; git -C "$Rp" commit -qm work
expect "HEAD moved" 1 "$(vd check "$O")"
# 6. errors: no record, no output, outside a work tree, usage
rm -f "$O.verified"
expect "no record" 2 "$(vd check "$O")"
ok "no record: says so" 'grep -qF "no fingerprint" "$W/out"'
expect "record of a missing output" 2 "$(vd record "$W/scratch/none.txt")"
rc=0; ( cd "$W/scratch" && bash "$VD" record "$O" ) > "$W/out" 2>&1 || rc=$?
expect "outside a work tree" 2 "$rc"
expect "no argument" 2 "$(vd)"
expect "unknown command" 2 "$(vd compare "$O")"

# 7. A product that declares technologies (atseandco/agent-delivery#83): an output that does not show what the change weighs is no output of step 6. The whole way
#    through is in technology.test.sh
unset AGENT_PROFILE RUN_LOG_DIR; export CLAUDE_CODE_SESSION_ID=s1
expect "no technology declared: recorded" 0 "$(vd record "$O")"
mkdir -p "$Rp/.claude"; jq -n '{schema: "agent-profile/1", repository: "o/r", logins: {agent: "bot", maintainer: "maint"}, decisions_index: "a.txt", issues: {convention: "a.txt", classification: "labels", labels: []},
  protected_paths: [{class: 9, patterns: ["infra/**"]}], verification: [{paths: ["**"], commands: ["true"]}],
  run_bounds: {attempts_per_issue: 3, main_moved_free_stops_per_issue: 2, minutes_per_run: 180, minutes_per_codex_review: 15},
  technologies: [{name: "nextjs", root: "web", paths: ["web/**"], measure: "true"}]}' > "$Rp/.claude/agent-profile.json"
cp "$O.verified" "$W/before"; expect "declared, and no measure of this run: not recorded" 2 "$(vd record "$O")"
ok "  said, and the earlier fingerprint is left as it was" 'grep -qF "not recorded" "$W/out" && cmp -s "$O.verified" "$W/before"'

echo "== $pass passed, $fail failed"
[ "$fail" -eq 0 ]
