#!/usr/bin/env bash
# Tests for review.sh (fix-issue agreement review, issue #135). Every fixture is built at
# runtime in a temporary directory outside the repository; two tests create, then remove,
# one file in the repository to show that the write guard sees it.
#
#   bash plugins/agent-delivery/skills/fix-issue/review.test.sh      # from the repository root
#
# Fake secret values are assembled at runtime, so that this file passes its own scan.
set -u
REPO="$(git -C "$(dirname "$(realpath "$0")")" rev-parse --show-toplevel)"
HERE="$(cd "$(dirname "$(realpath "$0")")" && pwd)"
R="$HERE/review.sh"
W="$(mktemp -d)"; F="$W/fixtures"; mkdir -p "$F"
export RUN_LOG_DIR="$W/runlog"   # keep the run record log of the tests out of the repository (#371)
# This repository has no profile: the bounds come from this one; test 24 covers the default location.
export AGENT_PROFILE="$W/profile.json"
printf '{"run_bounds": {"minutes_per_codex_review": 15}}\n' > "$AGENT_PROFILE"
made_codex_dir=0; made_fixtures=0; made_worktree=0
cleanup() {
  rm -f "$REPO/review-guard-fixture.tmp" "$REPO/rel-out.json" "$REPO/guard-record" "$REPO/review-ids-fixture.ids" \
    "$REPO/review-mark-fixture.in" "$REPO/review-mark-fixture.in.markers"
  [ "$made_fixtures" -eq 1 ] && rm -f "$REPO/.env.review-fixture" "$REPO/review-copy-fixture.tmp" "$REPO/review-link-fixture.tmp"
  [ "$made_codex_dir" -eq 1 ] && rm -rf "$REPO/.codex"
  [ -d "$REPO/review-mount-fixture" ] && rmdir "$REPO/review-mount-fixture"
  [ "$made_worktree" -eq 1 ] && { git -C "$REPO" worktree remove --force "$W/wt" 2>/dev/null; git -C "$REPO" worktree prune; }
  rm -rf "$W"
}
trap cleanup EXIT
pass=0; fail=0
expect() { # name expected_exit actual_exit
  if [ "$2" = "$3" ]; then echo "PASS $1 (exit $3)"; pass=$((pass+1)); else echo "FAIL $1 (expected $2, got $3)"; fail=$((fail+1)); fi
}

cat > "$F/convention-blocking.json" <<'EOF'
{
  "verdict": "block",
  "summary": "Fixture: a blocking finding whose only basis is a convention.",
  "blocking_findings": [
    {
      "title": "The plan does not cite the provider documentation",
      "detail": "CLAUDE.md requires reading the provider's current documentation before wiring an external service.",
      "location": "input:1",
      "evidence": { "source": "input", "quote": "clean input of the fixture" },
      "basis": { "kind": "convention", "reference": "CLAUDE.md, Working rules" },
      "priority": "P1",
      "trigger": "The service is wired.",
      "consequence": "A configuration from memory.",
      "regression": false,
      "recommendation": "Cite the documentation read.",
      "escalation": null
    }
  ],
  "verification_obligations": [],
  "resolutions": [],
  "non_blocking_findings": [],
  "read_markers": []
}
EOF
cat > "$F/verdict-disagrees.json" <<'EOF'
{
  "verdict": "approve",
  "summary": "Fixture: verdict approve while a blocking finding is listed.",
  "blocking_findings": [
    {
      "title": "Done when item 2 is not addressed",
      "detail": "The plan has no step for it.",
      "location": "input:2",
      "evidence": { "source": "input", "quote": "clean input of the fixture" },
      "basis": { "kind": "requirement", "reference": "Issue Done when, item 2" },
      "priority": "P1",
      "trigger": "Any run of the change.",
      "consequence": "Done when item 2 is not met.",
      "regression": false,
      "recommendation": "Add a step.",
      "escalation": null
    }
  ],
  "verification_obligations": [],
  "resolutions": [],
  "non_blocking_findings": [],
  "read_markers": []
}
EOF
cat > "$F/valid-approve.json" <<'EOF'
{
  "verdict": "approve",
  "summary": "Fixture: a valid, consistent approval.",
  "blocking_findings": [],
  "verification_obligations": [],
  "resolutions": [],
  "non_blocking_findings": [],
  "read_markers": []
}
EOF

# 1. check: blocking finding based on a convention -> invalid (5)
bash "$R" check "$F/convention-blocking.json" >"$W/1.log" 2>&1; expect "check convention-blocking" 5 $?
# 2. check: verdict disagrees with blocking_findings -> inconsistent (5)
bash "$R" check "$F/verdict-disagrees.json" >"$W/2.log" 2>&1; expect "check verdict-disagrees" 5 $?
# 3. check: valid and consistent -> 0
bash "$R" check "$F/valid-approve.json" >"$W/3.log" 2>&1; expect "check valid-approve" 0 $?

# 4. scan: an input holding a fake GitHub token -> 3, and the value is not printed
tok="ghp_$(printf 'a%.0s' $(seq 36))"
printf '## Issue\nsome text\nGH_TOKEN=%s\n' "$tok" > "$W/secret.in"
bash "$R" scan "$W/secret.in" >"$W/4.log" 2>&1; expect "scan fake secret" 3 $?
if grep -q "$tok" "$W/4.log"; then echo "FAIL scan printed the value"; fail=$((fail+1)); else echo "PASS scan did not print the value"; pass=$((pass+1)); fi

# 4b. scan and codex: one fake value per shape, each built at runtime; each stops before codex
rep() { printf "$1%.0s" $(seq "$2"); }
declare -A SHAPES=(
  [openai-key]="sk-proj-$(rep A 40)"
  [github-token]="gho_$(rep b 36)"
  [github-pat]="github_pat_$(rep C 30)"
  [private-key]="-----BEGIN RSA PRIV""ATE KEY-----"
  [jwt]="eyJ$(rep h 12).eyJ$(rep p 12).$(rep s 12)"
  [github-app-token]="ghs""_6290214_eyJ$(rep h 30).eyJ$(rep p 300).$(rep s 170)"
)
mkdir -p "$W/bin"
for shape in openai-key github-token github-pat private-key jwt github-app-token; do
  printf '## Issue\ntext\n%s\n' "${SHAPES[$shape]}" > "$W/shape-$shape.in"
  bash "$R" scan "$W/shape-$shape.in" >"$W/4b-$shape.log" 2>&1; expect "scan $shape" 3 $?
  grep -q "^scan: $shape shape" "$W/4b-$shape.log" && { echo "PASS scan named $shape"; pass=$((pass+1)); } || { echo "FAIL scan did not name $shape"; fail=$((fail+1)); }
  grep -qF -- "${SHAPES[$shape]}" "$W/4b-$shape.log" && { echo "FAIL scan printed the $shape value"; fail=$((fail+1)); }
  rm -f "$W/codex-called"
  printf '#!/usr/bin/env bash\necho "$*" >> "%s/codex-called"\nexit 0\n' "$W" > "$W/bin/codex"; chmod +x "$W/bin/codex"
  PATH="$W/bin:$PATH" bash "$R" codex "$W/shape-$shape.in" "$W/shape-$shape-out.json" "$W/shape-$shape" >"$W/4c-$shape.log" 2>&1; expect "codex stops on $shape" 3 $?
  [ -e "$W/codex-called" ] && { echo "FAIL codex called for $shape"; fail=$((fail+1)); } || { echo "PASS codex not called for $shape"; pass=$((pass+1)); }
done

# 5. scan: the scanner's own source and SKILL.md hold no match -> 0
bash "$R" scan "$R" >"$W/5.log" 2>&1; expect "scan own source" 0 $?
bash "$R" scan "$HERE/SKILL.md" >"$W/5b.log" 2>&1; expect "scan SKILL.md" 0 $?
bash "$R" scan "$HERE/review.test.sh" >"$W/5c.log" 2>&1; expect "scan review.test.sh" 0 $?

# 6. codex: fake secret in the input -> stops with 3 before calling codex (stub records calls)
mkdir -p "$W/bin"; cat > "$W/bin/codex" <<STUB
#!/usr/bin/env bash
echo "\$*" >> "$W/codex-called"
exit 0
STUB
chmod +x "$W/bin/codex"
PATH="$W/bin:$PATH" bash "$R" codex "$W/secret.in" "$W/secret-out.json" "$W/secret" >"$W/6.log" 2>&1; expect "codex stops on secret" 3 $?
if [ -e "$W/codex-called" ]; then echo "FAIL codex was called"; fail=$((fail+1)); else echo "PASS codex was not called"; pass=$((pass+1)); fi

# 7. codex: stub exits non-zero -> unavailable (6)
cat > "$W/bin/codex" <<'STUB'
#!/usr/bin/env bash
case "$1" in --version) echo "codex-cli 0.0.0-stub";; login) echo "Not logged in"; exit 1;; *) echo "stub failure" >&2; exit 1;; esac
STUB
printf '## Issue\nclean input\n' > "$W/clean.in"
PATH="$W/bin:$PATH" bash "$R" codex "$W/clean.in" "$W/unavail-out.json" "$W/unavail" >"$W/7.log" 2>&1; expect "codex unavailable (stub exit 1)" 6 $?

# 8. codex: stub exits 0 but writes no output -> unavailable (6)
cat > "$W/bin/codex" <<'STUB'
#!/usr/bin/env bash
case "$1" in --version) echo "codex-cli 0.0.0-stub";; login) echo "Logged in using ChatGPT";; *) exit 0;; esac
STUB
PATH="$W/bin:$PATH" bash "$R" codex "$W/clean.in" "$W/empty-out.json" "$W/empty" >"$W/8.log" 2>&1; expect "codex no output" 6 $?

# 9. codex: stub writes into the working tree -> write guard (4)
cat > "$W/bin/codex" <<STUB
#!/usr/bin/env bash
case "\$1" in --version) echo "codex-cli 0.0.0-stub";; login) echo "Logged in using ChatGPT";;
  *) out=""; while [ \$# -gt 0 ]; do [ "\$1" = "-o" ] && out="\$2"; shift; done
     echo stub >> "$REPO/review-guard-fixture.tmp"; cp "$F/valid-approve.json" "\$out";; esac
STUB
PATH="$W/bin:$PATH" bash "$R" codex "$W/clean.in" "$W/write-out.json" "$W/write" >"$W/9.log" 2>&1; expect "codex write guard" 4 $?
rm -f "$REPO/review-guard-fixture.tmp"

# 10. codex: stub writes an inconsistent output -> 5
cat > "$W/bin/codex" <<STUB
#!/usr/bin/env bash
case "\$1" in --version) echo "codex-cli 0.0.0-stub";; login) echo "Logged in using ChatGPT";;
  *) out=""; while [ \$# -gt 0 ]; do [ "\$1" = "-o" ] && out="\$2"; shift; done
     cp "$F/verdict-disagrees.json" "\$out";; esac
STUB
PATH="$W/bin:$PATH" bash "$R" codex "$W/clean.in" "$W/bad-out.json" "$W/bad" >"$W/10.log" 2>&1; expect "codex inconsistent output" 5 $?

# 11. guard/compare: identical records -> 0; a changed file -> 4
bash "$R" guard "$W/g1" >/dev/null 2>&1; bash "$R" guard "$W/g2" >/dev/null 2>&1
bash "$R" compare "$W/g1" "$W/g2" >"$W/11.log" 2>&1; expect "compare unchanged" 0 $?
echo x > "$REPO/review-guard-fixture.tmp"; bash "$R" guard "$W/g3" >/dev/null 2>&1; rm -f "$REPO/review-guard-fixture.tmp"
bash "$R" compare "$W/g1" "$W/g3" >"$W/11b.log" 2>&1; expect "compare changed" 4 $?

# 12. paths inside the repository are refused (2)
bash "$R" guard "$REPO/guard-record" >"$W/12.log" 2>&1; expect "refuse record inside repo" 2 $?
[ -e "$REPO/guard-record" ] && { echo "FAIL record written in repo"; fail=$((fail+1)); rm -f "$REPO/guard-record"; }

# 13. scan: kebab-case words ending in "sk-" are not OpenAI keys (code-review finding 1)
printf 'docs/business-processes/BP-007-risk-assessment-and-mitigation/process.md\ntask-management-improvements-xyz-abc\n' > "$W/kebab.in"
bash "$R" scan "$W/kebab.in" >"$W/13.log" 2>&1; expect "scan kebab-case path not a key" 0 $?

# 14. check: a relative output path, run from outside the repository (code-review finding 3)
cp "$F/valid-approve.json" "$W/rel-ok.json"
(cd "$W" && CLAUDE_PROJECT_DIR="$REPO" bash "$R" check rel-ok.json) >"$W/14.log" 2>&1; expect "check relative valid output" 0 $?

# 15. codex: a relative output path resolves outside the repository, codex writes there (finding 2)
cat > "$W/bin/codex" <<STUB
#!/usr/bin/env bash
case "\$1" in --version) echo "codex-cli 0.0.0-stub";; login) echo "Logged in using ChatGPT";;
  *) out=""; while [ \$# -gt 0 ]; do [ "\$1" = "-o" ] && out="\$2"; shift; done
     cp "$F/valid-approve.json" "\$out";; esac
STUB
chmod +x "$W/bin/codex"
(cd "$W" && CLAUDE_PROJECT_DIR="$REPO" PATH="$W/bin:$PATH" bash "$R" codex clean.in rel-out.json rel) >"$W/15.log" 2>&1; expect "codex relative paths" 0 $?
[ -e "$REPO/rel-out.json" ] && { echo "FAIL codex wrote rel-out.json in the repository"; fail=$((fail+1)); rm -f "$REPO/rel-out.json"; } || { echo "PASS nothing written in the repository"; pass=$((pass+1)); }

# 16. check: the validator itself fails (pnpm unavailable) -> tool failure 7, not the reviewer's 5 (finding 4)
mkdir -p "$W/nopnpm"; printf '#!/usr/bin/env bash\necho "pnpm: registry unreachable" >&2\nexit 1\n' > "$W/nopnpm/pnpm"; chmod +x "$W/nopnpm/pnpm"
PATH="$W/nopnpm:$PATH" bash "$R" check "$F/valid-approve.json" >"$W/16.log" 2>&1; expect "check validator failure" 7 $?
# 17. check: unparsable JSON is the reviewer's invalid output (5)
printf '```json\n{"verdict":"approve"}\n```\n' > "$W/fenced.json"
bash "$R" check "$W/fenced.json" >"$W/17.log" 2>&1; expect "check unparsable output" 5 $?
# 18. check prints the pnpm version (finding 8)
grep -q '^check: pnpm [0-9]' "$W/3.log" && { echo "PASS check printed pnpm version"; pass=$((pass+1)); } || { echo "FAIL check did not print pnpm version"; fail=$((fail+1)); }

# 19-23. codex runs on a copy of the working tree, under a permission profile (issue #192).
# Fixtures in the repository, removed by the EXIT trap: an ignored file (matches .env.*), an
# untracked file, and an untracked symlink to the ignored file. Their content is not secret.
ign="$REPO/.env.review-fixture"; unt="$REPO/review-copy-fixture.tmp"; lnk="$REPO/review-link-fixture.tmp"
marker="ignored-fixture-content-$$-$RANDOM"
for p in "$ign" "$unt" "$lnk"; do [ -e "$p" ] || [ -L "$p" ] && { echo "FAIL fixture path already exists, left untouched: $p"; trap - EXIT; rm -rf "$W"; exit 1; }; done
made_fixtures=1
printf '%s\n' "$marker" > "$ign"; echo untracked > "$unt"; ln -s .env.review-fixture "$lnk"
git -C "$REPO" check-ignore -q "$ign" && ! git -C "$REPO" check-ignore -q "$unt" \
  && { echo "PASS fixtures: one ignored, one not"; pass=$((pass+1)); } || { echo "FAIL fixtures ignore status"; fail=$((fail+1)); }
# The stub records its arguments one per line, keeps a copy of the -C directory (symlinks
# kept as links), and writes a valid output; STUB_EXIT makes it fail after recording.
cat > "$W/bin/codex" <<STUB
#!/usr/bin/env bash
case "\$1" in --version) echo "codex-cli 0.0.0-stub";; login) echo "Logged in using ChatGPT";;
  *) printf '%s\n' "\$@" > "$W/args"; out=""; cd_dir=""
     while [ \$# -gt 0 ]; do case "\$1" in -o) out="\$2";; -C) cd_dir="\$2";; esac; shift; done
     printf '%s\n' "\$cd_dir" > "$W/cdir"; rm -rf "$W/seen"; cp -a "\$cd_dir" "$W/seen"
     [ -n "\${STUB_EXIT:-}" ] && exit "\$STUB_EXIT"
     cp "$F/valid-approve.json" "\$out";; esac
STUB
chmod +x "$W/bin/codex"
PATH="$W/bin:$PATH" bash "$R" codex "$W/clean.in" "$W/copy-out.json" "$W/copy" >"$W/19.log" 2>&1; expect "codex on the copy" 0 $?
cdir="$(cat "$W/cdir" 2>/dev/null)"
ok() { if eval "$2"; then echo "PASS $1"; pass=$((pass+1)); else echo "FAIL $1"; fail=$((fail+1)); fi; }
# 19. the copy: outside the repository and the scratch directory, tracked and new files, no ignored file
ok "copy is outside the repository" '[ -n "$cdir" ] && case "$cdir/" in "$REPO"/*) false;; *) true;; esac'
ok "copy is outside the scratch directory" '[ -n "$cdir" ] && case "$cdir/" in "$W"/*) false;; *) true;; esac'
ok "copy holds a tracked file" '[ -f "$W/seen/README.md" ]'
ok "copy holds a new untracked file" '[ -f "$W/seen/review-copy-fixture.tmp" ]'
ok "copy holds no ignored file" '[ ! -e "$W/seen/.env.review-fixture" ]'
# 20. the call: a permission profile denying every path of the repository root, no legacy sandbox
ok "no --sandbox" '! grep -qxE -e "--sandbox(=.*)?|-s" "$W/args"'
# a model and an effort, once each, those of a level: which one is codex-level.test.sh's matter (issue #41)
ok "a model and an effort, once each" '[ "$(grep -cxE -e "-m|--model(=.*)?|model *=.*" "$W/args")" = 1 ] && [ "$(grep -cxE -e "--effort(=.*)?|model_reasoning_effort *=.*" "$W/args")" = 1 ]'
ok "skip git repo check" 'grep -qxF -e "--skip-git-repo-check" "$W/args"'
# What a review does not need is turned off, with the CLI's own options (atseandco/agent-delivery#74)
ok "a review searches no web" '[ "$(grep -A1 -xF -e "--web-search" "$W/args" | tail -n 1)" = disabled ] && [ "$(grep -cxF -e "--web-search" "$W/args")" = 1 ]'
ok "a review starts no subagent and reads no memory" 'grep -qxF -e "--no-subagents" "$W/args" && grep -qxF -e "--no-read-memories" "$W/args"'
ok "and nothing turns them back on" '! grep -qxE -e "--subagents|--read-memories|web_search *=.*|features\.multi_agent.*" "$W/args"'
ok "profile extends :read-only" 'grep -qxF "permissions.fix-issue-review.extends=\":read-only\"" "$W/args"'
ok "profile selected" 'grep -qxF "default_permissions=\"fix-issue-review\"" "$W/args"'
fsarg="$(grep -m1 '^permissions\.fix-issue-review\.filesystem=' "$W/args")"
ok "repository root denied" 'grep -qF "\"$REPO\"=\"deny\"" <<< "$fsarg"'
# every denied path is a worktree root of this repository (or its common git directory),
# reached through some mount
ids="$( { git -C "$REPO" worktree list --porcelain | sed -n 's/^worktree //p'; git -C "$REPO" rev-parse --path-format=absolute --git-common-dir; } \
  | while IFS= read -r d; do stat -L -c %d:%i "$d" 2>/dev/null; done)"; all_same=1
while IFS= read -r p; do grep -qxF -- "$(stat -L -c %d:%i "$p" 2>/dev/null)" <<< "$ids" || all_same=0
done < <(grep -oE '"[^"]+"="deny"' <<< "$fsarg" | sed -E 's/^"(.*)"="deny"$/\1/')
ok "every denied path is a root of this repository" '[ "$all_same" -eq 1 ]'
if [ -e "/mnt/wslg/distro$REPO" ]; then
  ok "WSL second mount of the repository denied" 'grep -qF "\"/mnt/wslg/distro$REPO\"=\"deny\"" <<< "$fsarg"'
fi
# 21. symlinks are copied as links, never followed
ok "symlink copied as a link" '[ -L "$W/seen/review-link-fixture.tmp" ]'
ok "ignored content not in the copy" '! grep -rqF -- "$marker" "$W/seen"'
# 22. the copy is removed, after a normal run and after a failing one
ok "copy removed after the run" '[ -n "$cdir" ] && [ ! -e "$cdir" ]'
rm -f "$W/cdir"
STUB_EXIT=1 PATH="$W/bin:$PATH" bash "$R" codex "$W/clean.in" "$W/copyfail-out.json" "$W/copyfail" >"$W/22.log" 2>&1; expect "codex failing on the copy" 6 $?
cdir="$(cat "$W/cdir" 2>/dev/null)"
ok "copy removed after a failing run" '[ -n "$cdir" ] && [ ! -e "$cdir" ]'
# 23. an untracked .codex/ would be copied and could restore the legacy sandbox: refused (2)
if [ -e "$REPO/.codex" ]; then
  echo "SKIP .codex/ refusal: $REPO/.codex already exists and is not this test's to remove"
else
  made_codex_dir=1; mkdir "$REPO/.codex"; echo 'sandbox_mode = "read-only"' > "$REPO/.codex/config.toml"; rm -f "$W/args"
  copies_before="$(ls -d "${TMPDIR:-/tmp}"/fix-issue-review.* 2>/dev/null | sort)"
  PATH="$W/bin:$PATH" bash "$R" codex "$W/clean.in" "$W/codexdir-out.json" "$W/codexdir" >"$W/23.log" 2>&1; expect "codex refuses a .codex/ entry" 2 $?
  ok "codex not called with a .codex/ entry" '[ ! -e "$W/args" ]'
  ok "no copy left after a refused run" '[ "$(ls -d "${TMPDIR:-/tmp}"/fix-issue-review.* 2>/dev/null | sort)" = "$copies_before" ]'
  rm -rf "$REPO/.codex"; made_codex_dir=0
fi
rm -f "$ign" "$unt" "$lnk"; made_fixtures=0

# 24. run from a linked worktree, the main checkout is denied too (code-review finding 2):
# a temporary worktree of HEAD, holding the working tree's review.sh, removed afterwards.
wt="$W/wt"
if git -C "$REPO" worktree add -q --detach "$wt" HEAD >/dev/null 2>&1; then
  made_worktree=1
  wr="$wt/plugins/agent-delivery/skills/fix-issue"; mkdir -p "$wr"
  cp "$R" "$HERE"/codex-level*.{sh,json} "$HERE/second-input.sh" "$HERE/review-output.schema.json" "$wr/"; rm -f "$W/args"
  # without AGENT_PROFILE, the bounds are read at the work tree's root
  wtcodex() { (cd "$wt" && env -u AGENT_PROFILE -u CLAUDE_PROJECT_DIR PATH="$W/bin:$PATH" bash "$wr/review.sh" codex "$W/clean.in" "$W/wt-out.json" "$W/wtp"); }
  rm -f -- "$wt/.claude/agent-profile.json"   # this repository has one of its own (issue #64)
  wtcodex >"$W/24a.log" 2>&1; expect "codex without a profile in the work tree" 2 $?
  ok "no profile in the work tree: says where" 'grep -qF "$wt/.claude/agent-profile.json" "$W/24a.log"'
  mkdir -p "$wt/.claude"; cp "$AGENT_PROFILE" "$wt/.claude/agent-profile.json"
  wtcodex >"$W/24.log" 2>&1; expect "codex from a linked worktree" 0 $?
  wfs="$(grep -m1 '^permissions\.fix-issue-review\.filesystem=' "$W/args" 2>/dev/null)"
  ok "linked worktree denied" 'grep -qF "\"$wt\"=\"deny\"" <<< "$wfs"'
  ok "main checkout denied from a linked worktree" 'grep -qF "\"$REPO\"=\"deny\"" <<< "$wfs"'
  git -C "$REPO" worktree remove --force "$wt"; made_worktree=0
else
  echo "FAIL could not create a temporary worktree"; fail=$((fail+1))
fi

# 25-27. a git call that fails while the deny list is collected stops the run (2) before
# codex starts, instead of shortening the list (PR #193 fail-open). A fake git fails, or
# answers nothing, on one call only, and passes every other call to the real git, so that
# review.sh still finds its repository. A codex stub records every call.
realgit="$(command -v git)"; mkdir -p "$W/gitfail"
cat > "$W/gitfail/git" <<STUB
#!/usr/bin/env bash
for a in "\$@"; do
  case "\$a" in "\$GIT_FAIL_ON")
    [ "\${GIT_FAIL_MODE:-}" = empty ] && exit 0
    echo "fake git: failing on \$a" >&2; exit 128;; esac
done
exec "$realgit" "\$@"
STUB
cat > "$W/gitfail/codex" <<STUB
#!/usr/bin/env bash
echo "\$*" >> "$W/gitfail-codex-called"
exit 0
STUB
chmod +x "$W/gitfail/git" "$W/gitfail/codex"
gitfail() { # name fail-on mode
  local gf="$1"   # ok evaluates its check in its own frame: $1 there is the test name
  rm -f "$W/gitfail-codex-called"
  GIT_FAIL_ON="$2" GIT_FAIL_MODE="$3" PATH="$W/gitfail:$PATH" bash "$R" codex "$W/clean.in" "$W/$gf-out.json" "$W/$gf" >"$W/$gf.log" 2>&1
  expect "codex stops when git $2 ${3:-fails}" 2 $?
  ok "git $2 ${3:-fails}: stopped at the deny list" 'grep -qF "could not list the paths to deny" "$W/$gf.log"'
  ok "git $2 ${3:-fails}: codex not called" '[ ! -e "$W/gitfail-codex-called" ]'
}
# 25. `git worktree list` fails: the linked worktrees would drop out of the deny list
gitfail gitfail-worktree worktree ""
# 26. `git rev-parse --git-common-dir` fails: the common git directory would become "" then "/"
gitfail gitfail-commondir --git-common-dir ""
# 27. `git rev-parse --git-common-dir` exits 0 with no output: an empty common dir is refused
gitfail gitfail-commondir-empty --git-common-dir empty

# 28. codex: a call longer than minutes_per_codex_review is stopped -> 8 (issue #370)
cat > "$W/bin/codex" <<'STUB'
#!/usr/bin/env bash
case "$1" in --version) echo "codex-cli 0.0.0-stub";; login) echo "Logged in using ChatGPT";; *) sleep 30;; esac
STUB
chmod +x "$W/bin/codex"
printf '{"run_bounds": {"minutes_per_codex_review": 0.05}}\n' > "$W/bounds-short.json"
t0=$(date +%s)
AGENT_PROFILE="$W/bounds-short.json" PATH="$W/bin:$PATH" bash "$R" codex "$W/clean.in" "$W/slow-out.json" "$W/slow" >"$W/28.log" 2>&1; expect "codex review bound" 8 $?
ok "review bound: stopped well before the stub's 30 s" '[ $(( $(date +%s) - t0 )) -lt 25 ]'
ok "review bound: reported with its limit" 'grep -qF "TIMED OUT, bound minutes_per_codex_review reached: limit 0.05 min" "$W/28.log"'
ok "review bound: the call is logged for the run record" 'grep -qE "\"exit\":(124|137)" "$RUN_LOG_DIR/codex-calls.jsonl"'
# 29. codex: unreadable bounds -> refused (2) before codex runs
rm -f "$W/codex-called"
AGENT_PROFILE="$W/no-such-bounds.json" PATH="$W/bin:$PATH" bash "$R" codex "$W/clean.in" "$W/nobounds-out.json" "$W/nobounds" >"$W/29.log" 2>&1; expect "codex without readable bounds" 2 $?

# 30-34. an input holding a path of the repository is refused (9) before anything reaches
# codex, not even `codex login status` (issue #381); the same input with the root replaced
# by `.` passes. The stub records every call, so that a call shows.
cat > "$W/bin/codex" <<STUB
#!/usr/bin/env bash
echo "\$*" >> "$W/codex-called"
case "\$1" in --version) echo "codex-cli 0.0.0-stub";; login) echo "Logged in using ChatGPT";;
  *) out=""; while [ \$# -gt 0 ]; do [ "\$1" = "-o" ] && out="\$2"; shift; done
     cp "$F/valid-approve.json" "\$out";; esac
STUB
chmod +x "$W/bin/codex"
# 30. the repository root, in a line of test output (line 3)
printf '## Issue\ntext\nPASS %s/apps/api/tests/A.cs:12\n' "$REPO" > "$W/root.in"
bash "$R" scan "$W/root.in" >"$W/30.log" 2>&1; expect "scan repository root" 9 $?
ok "scan names the line holding the root" 'grep -q "^scan: repository path at line(s) 3 of " "$W/30.log"'
rm -f "$W/codex-called"
PATH="$W/bin:$PATH" bash "$R" codex "$W/root.in" "$W/root-out.json" "$W/root" >"$W/30b.log" 2>&1; expect "codex stops on the repository root" 9 $?
ok "codex not called, not even its login status" '[ ! -e "$W/codex-called" ]'
# 31. every path the review denies (the root and its other mount points, from the call of
# test 20) is refused in an input; on WSL this includes /mnt/wslg/distro<root>
n=0
while IFS= read -r p; do
  n=$((n+1)); printf 'line one\nsee %s/x\n' "$p" > "$W/mount-$n.in"
  bash "$R" scan "$W/mount-$n.in" >"$W/31-$n.log" 2>&1; expect "scan denied path $p" 9 $?
done < <(grep -oE '"[^"]+"="deny"' <<< "$fsarg" | sed -E 's/^"(.*)"="deny"$/\1/')
ok "at least one denied path was tried" '[ "$n" -ge 1 ]'
# 32. the same input with the root replaced by `.` passes, and so does a path that only
# starts with the root's name (a sibling clone such as <root>-dv2)
r="$(cat "$W/root.in")"; printf '%s\n' "${r//"$REPO"/.}" > "$W/relative.in"
bash "$R" scan "$W/relative.in" >"$W/32.log" 2>&1; expect "scan root replaced by ." 0 $?
rm -f "$W/codex-called"
PATH="$W/bin:$PATH" bash "$R" codex "$W/relative.in" "$W/relative-out.json" "$W/relative" >"$W/32b.log" 2>&1; expect "codex on the relative input" 0 $?
printf 'see %s-dv2/apps and %s.bak\n' "$REPO" "$REPO" > "$W/sibling.in"
bash "$R" scan "$W/sibling.in" >"$W/32c.log" 2>&1; expect "scan sibling of the root" 0 $?
# 33. a secret-shaped value and the root in one input: the secret's code (3) wins
printf '%s\nin %s\n' "${SHAPES[github-token]}" "$REPO" > "$W/both.in"
bash "$R" scan "$W/both.in" >"$W/33.log" 2>&1; expect "scan secret and root" 3 $?
# 34. from a linked worktree, the main checkout's path and the worktree's own are refused
wt="$W/wt"   # the path the EXIT trap removes; test 24 removed its own worktree
if git -C "$REPO" worktree add -q --detach "$wt" HEAD >/dev/null 2>&1; then
  made_worktree=1
  wr="$wt/plugins/agent-delivery/skills/fix-issue"; mkdir -p "$wr"; cp "$R" "$HERE"/codex-level*.{sh,json} "$HERE/second-input.sh" "$wr/"
  printf 'at %s/apps\n' "$REPO" > "$W/main-from-wt.in"; printf 'at %s/apps\n' "$wt" > "$W/wt-own.in"
  (cd "$wt" && bash "$wr/review.sh" scan "$W/main-from-wt.in") >"$W/34.log" 2>&1; expect "scan main checkout from a linked worktree" 9 $?
  (cd "$wt" && bash "$wr/review.sh" scan "$W/wt-own.in") >"$W/34b.log" 2>&1; expect "scan linked worktree's own root" 9 $?
  git -C "$REPO" worktree remove --force "$wt"; made_worktree=0
else
  echo "FAIL could not create a temporary worktree"; fail=$((fail+1))
fi

# 35-58. the agreement rule of ADR-ORG-010 (issue #396): the output's priorities,
# dispositions and resolutions (check), and the decision of a cycle (decide).
# rv <file> <verdict> <blocking> <obligations> <resolutions>: each list a JSON array of
# short forms, expanded here: a blocking finding [priority, regression, title], an
# obligation [priority, title], a resolution [id, status].
rv() {
  jq -n --arg v "$2" --argjson b "$3" --argjson o "$4" --argjson r "$5" '{
    verdict: $v, summary: "Fixture.",
    blocking_findings: [$b[] | {title: .[2], detail: "d", location: "input:12", evidence: {source: "input", quote: "plan line 12 plan line 13"},
      basis: {kind: "requirement", reference: "Issue Done when, item 1"}, priority: .[0],
      trigger: "t", consequence: "c", regression: .[1], recommendation: "x", escalation: null}],
    verification_obligations: [$o[] | {title: .[1], detail: "d", location: "Plan, step 2",
      basis: {kind: "decision", reference: "ADR-ARCH-055, decision 5"}, priority: .[0],
      criterion: "A test shows it."}],
    resolutions: [$r[] | {finding_id: .[0], status: .[1], evidence: "e"}],
    non_blocking_findings: [], read_markers: []}' > "$F/$1"
}
# 35. check: an output of the earlier shape (no obligations, no resolutions) -> 5
cat > "$F/earlier-shape.json" <<'EOF'
{ "verdict": "approve", "summary": "Fixture: the shape before ADR-ORG-010.", "blocking_findings": [], "non_blocking_findings": [] }
EOF
bash "$R" check "$F/earlier-shape.json" >"$W/35.log" 2>&1; expect "check earlier output shape" 5 $?
# 36. check: a blocking finding without a priority -> 5
jq 'del(.blocking_findings[0].priority)' "$F/verdict-disagrees.json" | jq '.verdict = "block"' > "$F/no-priority.json"
bash "$R" check "$F/no-priority.json" >"$W/36.log" 2>&1; expect "check blocking finding without priority" 5 $?
# 37. check: a P0 left as an obligation, not blocking -> 5
rv p0-obligation.json approve '[]' '[["P0","Tenant isolation left to a test"]]' '[]'
bash "$R" check "$F/p0-obligation.json" >"$W/37.log" 2>&1; expect "check P0 as an obligation" 5 $?
ok "check names the P0 obligation" 'grep -q "P0" "$W/37.log"'
# 38. check: a P1 obligation, verdict approve -> 0
rv p1-obligation.json approve '[]' '[["P1","Day boundary at midnight UTC"]]' '[]'
bash "$R" check "$F/p1-obligation.json" >"$W/38.log" 2>&1; expect "check P1 obligation" 0 $?
# 39-42. check with the earlier identifiers a cycle-2 output must resolve, one per line
printf 'C1\tFirst finding\nC2\tSecond finding\n' > "$W/ids-c"
rv resolves-one.json approve '[]' '[]' '[["C1","resolved"]]'
bash "$R" check "$F/resolves-one.json" "$W/ids-c" >"$W/39.log" 2>&1; expect "check omits an earlier identifier" 5 $?
ok "check names the omitted identifier" 'grep -q "C2" "$W/39.log"'
rv resolves-extra.json approve '[]' '[]' '[["C1","resolved"],["C2","resolved"],["C3","resolved"]]'
bash "$R" check "$F/resolves-extra.json" "$W/ids-c" >"$W/40.log" 2>&1; expect "check resolves an unknown identifier" 5 $?
rv resolves-all.json approve '[]' '[]' '[["C1","resolved"],["C2","resolved"]]'
bash "$R" check "$F/resolves-all.json" "$W/ids-c" >"$W/41.log" 2>&1; expect "check resolves every earlier identifier" 0 $?
bash "$R" check "$F/resolves-all.json" >"$W/42.log" 2>&1; expect "check resolutions without earlier identifiers" 5 $?
# 43. check: an unresolved earlier finding with verdict approve -> inconsistent (5)
rv unresolved-approve.json approve '[]' '[]' '[["C1","resolved"],["C2","unresolved"]]'
bash "$R" check "$F/unresolved-approve.json" "$W/ids-c" >"$W/43.log" 2>&1; expect "check unresolved with approve" 5 $?
rv unresolved-block.json block '[]' '[]' '[["C1","resolved"],["C2","unresolved"]]'
bash "$R" check "$F/unresolved-block.json" "$W/ids-c" >"$W/43b.log" 2>&1; expect "check unresolved with block" 0 $?

# 44-56. decide <plan|diff|breakdown> <cycle> <claude.json|invalid> <codex.json|invalid>
dec() { # name expected-decision args...
  local name="$1" want="$2"; shift 2
  bash "$R" decide "$@" >"$W/dec-$name.log" 2>&1; local rc=$?
  local got; got="$(sed -n 's/^decide: //p' "$W/dec-$name.log" | head -1)"
  if [ "$rc" -eq 0 ] && [ "$got" = "$want" ]; then echo "PASS decide $name ($got)"; pass=$((pass+1))
  else echo "FAIL decide $name (expected $want, got '${got}', exit $rc)"; sed 's/^/  /' "$W/dec-$name.log"; fail=$((fail+1)); fi
}
rv approve.json approve '[]' '[]' '[]'
rv c-block-p1.json block '[["P1",false,"Done when item 2 has no step"]]' '[]' '[]'
# 44. historical, #363 7493481325 F4: in step 2 cycle 2, a new implementation-level P1 (which
# block of curl's header dump gives the status) becomes an obligation; earlier findings resolved
rv h363-claude.json approve '[]' '[]' '[]'
rv h363-codex.json approve '[]' '[["P1","Which header block of curl gives the status"]]' '[["X1","resolved"],["X2","resolved"]]'
dec hist-363-F4 continue plan 2 "$F/h363-claude.json" "$F/h363-codex.json"
ok "decide reports the obligation it carries" 'grep -q "obligations: 1" "$W/dec-hist-363-F4.log"'
# 45. historical, #270 7486790597: cycle-1 findings F1 and F2 resolved; the new F3 and F4 at
# midnight UTC can be met without changing the approach: obligations, the plan continues
rv h270-codex.json approve '[]' '[["P1","The unit of work marks the new day after a rolled-back refusal"],["P1","Retry-After beyond the time left until midnight"]]' '[["X1","resolved"],["X2","resolved"]]'
dec hist-270 continue plan 2 "$F/approve.json" "$F/h270-codex.json"
ok "decide reports both obligations" 'grep -q "obligations: 2" "$W/dec-hist-270.log"'
# 46. every earlier finding resolved, nothing new -> continue
rv resolved.json approve '[]' '[]' '[["C1","resolved"]]'
dec all-resolved continue plan 2 "$F/resolved.json" "$F/approve.json"
# 47. a new P0 in cycle 2 on an unchanged part (not a regression) -> stop, at either step
rv p0-late.json block '[["P0",false,"A tenant reads another tenant'"'"'s counters"]]' '[]' '[]'
dec p0-late-plan stop plan 2 "$F/approve.json" "$F/p0-late.json"
dec p0-late-diff stop diff 2 "$F/approve.json" "$F/p0-late.json"
# 48. a new P1 in step 2 cycle 2, not a regression, even one given as blocking: since
# ADR-ORG-012 (issue #432) it is carried to step 7 as an obligation, and the plan continues
rv p1-design.json block '[["P1",false,"In-memory counters cannot hold a global ceiling across instances"]]' '[]' '[]'
dec p1-design-late continue plan 2 "$F/approve.json" "$F/p1-design.json"
ok "decide names the P1 it carries" 'grep -qF "carried: codex: P1 In-memory counters" "$W/dec-p1-design-late.log"'
# 49. step 7 with an obligation of step 2 left without evidence: never continue
printf 'O1\tDay boundary at midnight UTC\n' > "$W/ids-o"
rv o1-open.json block '[]' '[]' '[["O1","unresolved"]]'
rv o1-done.json approve '[]' '[]' '[["O1","resolved"]]'
dec obligation-open-c1 revise diff 1 "$F/o1-done.json" "$F/o1-open.json"
# since ADR-ORG-011 (issue #423): left open in cycle 2, it goes to the maintainer's
# arbitration in a draft; without the identifiers' priorities, decide cannot tell: stop
printf 'O1\tP1\tDay boundary at midnight UTC\n' > "$W/ids-o-p"; : > "$W/ids-none"
dec obligation-open-c2 draft diff 2 "$F/o1-open.json" "$F/o1-done.json" "$W/ids-o-p" "$W/ids-none"
dec obligation-open-c2-no-ids stop diff 2 "$F/o1-open.json" "$F/o1-done.json"
# 50. a new P1 in step 7 cycle 2, not a regression -> a draft pull request for arbitration
rv p1-diff-late.json block '[["P1",false,"Port 65536 accepted by the URL pattern"]]' '[]' '[]'
dec p1-diff-late draft diff 2 "$F/p1-diff-late.json" "$F/approve.json"
ok "decide lists the open P1 for the draft" 'grep -qF "Port 65536 accepted by the URL pattern" "$W/dec-p1-diff-late.log"'
# 51. a regression introduced by the revision, in cycle 2 -> stop
rv p1-regression.json block '[["P1",true,"The revision drops the retry header"]]' '[]' '[]'
dec p1-regression stop diff 2 "$F/approve.json" "$F/p1-regression.json"
# 52. cycle 1: a blocking finding -> revise; nothing blocking -> continue
dec c1-block revise plan 1 "$F/c-block-p1.json" "$F/approve.json"
dec c1-clean continue plan 1 "$F/approve.json" "$F/p1-obligation.json"
# 53. an invalid output counts as a blocking finding: revise in cycle 1, stop in cycle 2
dec invalid-c1 revise plan 1 invalid "$F/approve.json"
dec invalid-c2 stop diff 2 "$F/approve.json" invalid
# 54. the issue breakdown has no draft: a P1 left in cycle 2 stops for the maintainer
dec breakdown-p1 stop breakdown 2 "$F/approve.json" "$F/p1-diff-late.json"
# 55. obligations belong to step 2: at step 7 one counts as a blocking P1
dec diff-obligation-c1 revise diff 1 "$F/p1-obligation.json" "$F/approve.json"
dec diff-obligation-c2 draft diff 2 "$F/p1-obligation.json" "$F/approve.json"
# 56. usage: an unknown step or cycle -> 2
bash "$R" decide review 1 "$F/approve.json" "$F/approve.json" >"$W/56.log" 2>&1; expect "decide unknown step" 2 $?
bash "$R" decide plan 3 "$F/approve.json" "$F/approve.json" >"$W/56b.log" 2>&1; expect "decide third cycle" 2 $?

# 57. ids and obligations: the identifiers a cycle-2 input gives each reviewer
bash "$R" ids C "$F/c-block-p1.json" >"$W/57.log" 2>&1; expect "ids of blocking findings" 0 $?
ok "ids numbered from the prefix, with each priority" '[ "$(cat "$W/57.log")" = "$(printf "C1\tP1\tDone when item 2 has no step")" ]'
bash "$R" ids X invalid >"$W/57b.log" 2>&1; expect "ids of an invalid output" 0 $?
ok "no identifier for an invalid output" '[ ! -s "$W/57b.log" ]'
bash "$R" obligations "$F/h363-codex.json" "$F/h270-codex.json" >"$W/57c.json" 2>"$W/57c.err"; expect "obligations of step 2" 0 $?
ok "obligations numbered across outputs" '[ "$(jq -r "map(.id) | join(\",\")" "$W/57c.json")" = "O1,O2,O3" ]'
ok "obligations keep their criterion" '[ "$(jq -r ".[0].criterion" "$W/57c.json")" = "A test shows it." ]'
# 58. codex passes the earlier identifiers to check
cat > "$W/bin/codex" <<STUB
#!/usr/bin/env bash
case "\$1" in --version) echo "codex-cli 0.0.0-stub";; login) echo "Logged in using ChatGPT";;
  *) out=""; while [ \$# -gt 0 ]; do [ "\$1" = "-o" ] && out="\$2"; shift; done
     cp "$F/resolves-all.json" "\$out";; esac
STUB
chmod +x "$W/bin/codex"
PATH="$W/bin:$PATH" bash "$R" codex "$W/clean.in" "$W/c2-out.json" "$W/c2" "$W/ids-c" >"$W/58.log" 2>&1; expect "codex cycle 2 with identifiers" 0 $?
PATH="$W/bin:$PATH" bash "$R" codex "$W/clean.in" "$W/c2b-out.json" "$W/c2b" >"$W/58b.log" 2>&1; expect "codex cycle 2 without identifiers" 5 $?

# 59-64. noids: a plan given to the reviewers names no finding identifier, so that no reviewer
# is led to answer one it was not given (issue #422; runs of #275 and #272 stopped on it).
# 59-61. one identifier of each prefix, as a whole word, is refused (10) and named
printf 'Plan\n1. Add the test the first review asked for (C1).\n' > "$W/plan-c.md"
bash "$R" noids "$W/plan-c.md" >"$W/59.log" 2>&1; expect "noids refuses C1" 10 $?
ok "noids names C1 and its line" 'grep -qF "finding identifier(s) C1 at line(s) 2 of $W/plan-c.md" "$W/59.log"'
printf 'Plan\n2. Handle the port bound, as `X2` asked.\n' > "$W/plan-x.md"
bash "$R" noids "$W/plan-x.md" >"$W/60.log" 2>&1; expect "noids refuses X2" 10 $?
ok "noids names X2" 'grep -qF "finding identifier(s) X2 at line(s) 2 of" "$W/60.log"'
printf 'Plan\n3. Cover the midnight boundary.\nO3: a test at 23:59:59.\n' > "$W/plan-o.md"
bash "$R" noids "$W/plan-o.md" >"$W/61.log" 2>&1; expect "noids refuses O3" 10 $?
ok "noids names O3 and its line" 'grep -qF "finding identifier(s) O3 at line(s) 3 of" "$W/61.log"'
# 62. a plan with none passes, near misses included: BP and ADR identifiers, a prefix inside a
# word, a digit run followed by a letter, lower case
printf 'Plan\nCover BPXXX-AC-01 and INV-ACCESS-01 (ADR-ORG-010, ADR-ARCH-055).\nKeep SC1, C1x, X2_y, o3 and c1 as they are.\n' > "$W/plan-clean.md"
bash "$R" noids "$W/plan-clean.md" >"$W/62.log" 2>&1; expect "noids accepts a plan with none" 0 $?
ok "noids reports the plan clean" 'grep -qF "noids: clean ($W/plan-clean.md)" "$W/62.log"'
# 63. several identifiers, and several files: every one is named, once, with its lines
printf 'Plan\nC1, O3 and C10.\nX2 again, and C1.\n' > "$W/plan-many.md"
bash "$R" noids "$W/plan-clean.md" "$W/plan-many.md" >"$W/63.log" 2>&1; expect "noids refuses one file of two" 10 $?
ok "noids names every identifier once, with their lines" 'grep -qF "finding identifier(s) C1,C10,O3,X2 at line(s) 2,3 of $W/plan-many.md" "$W/63.log"'
ok "noids reports the clean file clean" 'grep -qF "noids: clean ($W/plan-clean.md)" "$W/63.log"'
# 64. a file that does not exist is a usage error (2), named
bash "$R" noids "$W/no-such-plan.md" >"$W/64.log" 2>&1; expect "noids on a missing file" 2 $?
ok "noids names the missing file" 'grep -qF "no such file: $W/no-such-plan.md" "$W/64.log"'

# 65-70. ADR-ORG-011 (issue #423): at the diff review's second cycle, a P1 left open opens a
# draft; a P0, a regression or an invalid output stops; the plan and the breakdown keep
# ADR-ORG-010. decide reads each earlier identifier's priority from the identifiers files.
printf 'C1\tP1\tDone when item 2 has no step\n' > "$W/ids-c1-p1"
printf 'C1\tP0\tA tenant reads another tenant'"'"'s counters\n' > "$W/ids-c1-p0"
printf 'C1\tP1\tDone when item 2 has no step\nO1\tP1\tDay boundary at midnight UTC\n' > "$W/ids-c1-o1"
rv c1-open.json block '[]' '[]' '[["C1","unresolved"]]'
rv c1-o1-open.json block '[]' '[]' '[["C1","resolved"],["O1","unresolved"]]'
rv c1-open-regression.json block '[["P1",true,"The revision drops the retry header"]]' '[]' '[["C1","unresolved"]]'
# 65. an earlier P1 left unresolved -> draft, naming it
dec diff-c2-earlier-p1 draft diff 2 "$F/c1-open.json" "$F/approve.json" "$W/ids-c1-p1" "$W/ids-none"
ok "decide names the earlier P1 for the draft" 'grep -qF "C1" "$W/dec-diff-c2-earlier-p1.log"'
# 66. an earlier P0 left unresolved -> stop
dec diff-c2-earlier-p0 stop diff 2 "$F/c1-open.json" "$F/approve.json" "$W/ids-c1-p0" "$W/ids-none"
# 67. an unresolved identifier the identifiers file does not list -> stop
dec diff-c2-unlisted stop diff 2 "$F/c1-open.json" "$F/approve.json" "$W/ids-none" "$W/ids-none"
# 68. an obligation left open with an earlier P1 resolved -> draft; with a regression -> stop
dec diff-c2-obligation draft diff 2 "$F/c1-o1-open.json" "$F/approve.json" "$W/ids-c1-o1" "$W/ids-none"
dec diff-c2-open-and-regression stop diff 2 "$F/c1-open-regression.json" "$F/approve.json" "$W/ids-c1-p1" "$W/ids-none"
# 69. the breakdown keeps ADR-ORG-010: an earlier P1 left unresolved stops. At the plan review it is settled
# since ADR-ORG-017 section 4 (issue #25), when nothing else stops; settle.test.sh tests what follows
dec plan-c2-earlier-p1 settle plan 2 "$F/c1-open.json" "$F/approve.json" "$W/ids-c1-p1" "$W/ids-none"
ok "decide names the open point" 'grep -qF "open: claude: unresolved P1 C1 Done when item 2 has no step" "$W/dec-plan-c2-earlier-p1.log"'
printf 'X1\tP1\tThe meaning of Done when item 3\n' > "$W/ids-x1-p1"
rv x1-open.json block '[]' '[]' '[["X1","unresolved"]]'
dec plan-c2-earlier-p1-both settle plan 2 "$F/c1-open.json" "$F/x1-open.json" "$W/ids-c1-p1" "$W/ids-x1-p1"
ok "decide names the open points of both reviewers" '[ "$(grep -c "^open: " "$W/dec-plan-c2-earlier-p1-both.log")" = 2 ]'
rv c1-open-new-p1.json block '[["P1",false,"The retry has no bound"]]' '[]' '[["C1","unresolved"]]'
dec plan-c2-earlier-p1-carried settle plan 2 "$F/c1-open-new-p1.json" "$F/p1-obligation.json" "$W/ids-c1-p1" "$W/ids-none"
ok "decide still carries the new P1, and counts it" 'grep -qF "carried: claude: P1 The retry has no bound" "$W/dec-plan-c2-earlier-p1-carried.log" && grep -qx "obligations: 2" "$W/dec-plan-c2-earlier-p1-carried.log"'
stops_with() { # <name> <reason> <decide's arguments after the cycle...>: stops, and names the open P1 too
  local name="$1" reason="$2" log="$W/dec-$1.log"; shift 2; dec "$name" stop plan 2 "$@"
  ok "  its reasons hold both" 'grep "^reason: " "$log" | grep -qF -- "$reason" && grep -q "^reason: .*unresolved P1 C1" "$log" && ! grep -q "^open: " "$log"'; }
rv late-p0.json block '[["P0",false,"A tenant reads another"]]' '[]' '[]'
stops_with plan-c2-earlier-p1-and-p0 "blocking P0" "$F/c1-open.json" "$F/late-p0.json" "$W/ids-c1-p1" "$W/ids-none"
stops_with plan-c2-earlier-p1-and-regression "The revision drops the retry header" "$F/c1-open-regression.json" "$F/approve.json" "$W/ids-c1-p1" "$W/ids-none"
stops_with plan-c2-earlier-p1-and-invalid "codex: invalid" "$F/c1-open.json" invalid "$W/ids-c1-p1" "$W/ids-none"
jq '.blocking_findings[0].escalation = "product_choice"' "$F/c1-open-new-p1.json" > "$F/c1-open-escalated.json"
stops_with plan-c2-earlier-p1-and-escalated "escalated product_choice" "$F/c1-open-escalated.json" "$F/approve.json" "$W/ids-c1-p1" "$W/ids-none"
stops_with plan-c2-earlier-p1-and-unknown "unresolved X1" "$F/c1-open.json" "$F/x1-open.json" "$W/ids-c1-p1" "$W/ids-none"
dec plan-c2-unknown-priority stop plan 2 "$F/c1-open.json" "$F/approve.json" "$W/ids-none" "$W/ids-none"
dec plan-c2-no-ids stop plan 2 "$F/c1-open.json" "$F/approve.json"
dec plan-c2-earlier-p0 stop plan 2 "$F/c1-open.json" "$F/approve.json" "$W/ids-c1-p0" "$W/ids-none"
dec plan-c1-disputed revise plan 1 "$F/c-block-p1.json" "$F/approve.json"
dec breakdown-c2-earlier-p1 stop breakdown 2 "$F/c1-open.json" "$F/approve.json" "$W/ids-c1-p1" "$W/ids-none"
# 70. usage: one identifiers file without the other, or one that does not exist -> 2
bash "$R" decide diff 2 "$F/approve.json" "$F/approve.json" "$W/ids-none" >"$W/70.log" 2>&1; expect "decide with one identifiers file" 2 $?
bash "$R" decide diff 2 "$F/approve.json" "$F/approve.json" "$W/ids-none" "$W/no-such.ids" >"$W/70b.log" 2>&1; expect "decide with a missing identifiers file" 2 $?

# 71-73. pending: the obligations a reviewer did not resolve at the diff review's first cycle,
# which its second cycle is asked again (ADR-ORG-011); one resolved then is not asked again.
bash "$R" obligations "$F/h363-codex.json" "$F/h270-codex.json" > "$W/obl3.json"
rv o-first.json block '[]' '[]' '[["O1","resolved"],["O2","unresolved"],["O3","unresolved"]]'
# 71. O1 resolved at the first cycle is left out; O2 and O3 stay, with priority and title
bash "$R" pending "$W/obl3.json" "$F/o-first.json" >"$W/71.log" 2>&1; expect "pending after a first cycle" 0 $?
ok "pending leaves out the resolved obligation" '[ "$(cut -f1 "$W/71.log" | paste -sd, -)" = "O2,O3" ]'
ok "pending keeps priority and title" '[ "$(sed -n 1p "$W/71.log")" = "$(printf "O2\tP1\tThe unit of work marks the new day after a rolled-back refusal")" ]'
# 72. an invalid first-cycle output resolved nothing: every obligation stays
bash "$R" pending "$W/obl3.json" invalid >"$W/72.log" 2>&1; expect "pending after an invalid output" 0 $?
ok "pending keeps every obligation" '[ "$(cut -f1 "$W/72.log" | paste -sd, -)" = "O1,O2,O3" ]'
# 73. its output is an identifiers file that check accepts; a missing file is a usage error
rv o-second.json approve '[]' '[]' '[["O2","resolved"],["O3","resolved"]]'
bash "$R" check "$F/o-second.json" "$W/71.log" >"$W/73.log" 2>&1; expect "check against pending identifiers" 0 $?
bash "$R" pending "$W/no-such.json" "$F/o-first.json" >"$W/73b.log" 2>&1; expect "pending without obligations file" 2 $?

# 74-82. ADR-ORG-012 (issue #432): at the plan review's second cycle, a new P1 that is not a
# regression and not escalated is carried to step 7 as an obligation; a P0, a regression, an
# earlier finding left unresolved, an invalid output or an escalated finding stops; an
# escalated finding stops the plan and the diff at either cycle; the breakdown is unchanged.
withbasis() { jq --arg r "$3" '.blocking_findings[0].basis = {kind: "decision", reference: $r}
  | .blocking_findings[0].recommendation = $ARGS.named.c' --arg c "$4" "$F/$1" > "$F/$2"; }
escalate() { jq --arg e "$3" '.blocking_findings[0].escalation = $e' "$F/$1" > "$F/$2"; }
# 74. #318 attempt 1: a new P1 of the second reviewer, cycle 2 of the plan review -> continue
rv h318-a1.json block '[["P1",false,"A completed flow can still verify another contact"]]' '[]' '[]'
dec h318-a1 continue plan 2 "$F/approve.json" "$F/h318-a1.json"
ok "decide carries the P1 of #318 attempt 1" 'grep -qF "carried: codex: P1 A completed flow" "$W/dec-h318-a1.log"'
# 75. #318 attempt 2: an earlier finding left unresolved and a regression -> stop
rv h318-a2.json block '[["P1",true,"The revision drops the contact check"]]' '[]' '[["X1","unresolved"]]'
printf 'X1\tP1\tThe meaning of Done when item 3\n' > "$W/ids-x1-p1"
dec h318-a2 stop plan 2 "$F/approve.json" "$F/h318-a2.json" "$W/ids-none" "$W/ids-x1-p1"
# 76. #318 attempt 3: a new P1 whose basis is a decision (ADR-ARCH-034) -> continue
rv h318-a3-base.json block '[["P1",false,"The pages endpoint is planned in SaasBtp.Identity.Adapters"]]' '[]' '[]'
withbasis h318-a3-base.json h318-a3.json "ADR-ARCH-034, decision 1" "The endpoint lives in the sign-in Features slice, behind a Features port implemented in Adapters."
dec h318-a3 continue plan 2 "$F/approve.json" "$F/h318-a3.json"
# 77. #276: a new P1 whose basis is a decision (ADR-ARCH-057) -> continue
rv h276-base.json block '[["P1",false,"The recording transaction can return 403 before re-reading the session"]]' '[]' '[]'
withbasis h276-base.json h276.json "ADR-ARCH-057, decisions 4 and 5" "The session is re-read before any 403 is returned."
dec h276 continue plan 2 "$F/approve.json" "$F/h276.json"
# 78. a new P0 at the plan review's second cycle still stops (case 47); with a P1 beside it too
rv p0-and-p1.json block '[["P0","false","x"]]' '[]' '[]'
jq '.blocking_findings = [.blocking_findings[0] | .priority = "P0" | .regression = false | .title = "A tenant reads another tenant'"'"'s counters"] + [(.blocking_findings[0] | .priority = "P1" | .regression = false | .title = "A minor P1")]' "$F/p0-and-p1.json" > "$F/p0-and-p1b.json"
dec p0-with-p1-plan stop plan 2 "$F/approve.json" "$F/p0-and-p1b.json"
# 79. an escalated finding stops the plan and the diff at either cycle
escalate h318-a1.json esc-meaning.json requirement_meaning
dec esc-plan-c1 stop plan 1 "$F/esc-meaning.json" "$F/approve.json"
dec esc-plan-c2 stop plan 2 "$F/approve.json" "$F/esc-meaning.json"
dec esc-diff-c1 stop diff 1 "$F/esc-meaning.json" "$F/approve.json"
dec esc-diff-c2 stop diff 2 "$F/approve.json" "$F/esc-meaning.json"
ok "decide names the escalation" 'grep -qF "requirement_meaning" "$W/dec-esc-plan-c1.log"'
escalate h318-a1.json esc-conflict.json decision_conflict
escalate h318-a1.json esc-product.json product_choice
dec esc-conflict stop plan 2 "$F/approve.json" "$F/esc-conflict.json"
dec esc-product stop plan 1 "$F/esc-product.json" "$F/approve.json"
# 80. check accepts the three reasons and refuses any other, or one on an obligation -> 5
bash "$R" check "$F/esc-meaning.json" >"$W/80a.log" 2>&1; expect "check: escalation requirement_meaning" 0 $?
bash "$R" check "$F/esc-product.json" >"$W/80b.log" 2>&1; expect "check: escalation product_choice" 0 $?
escalate h318-a1.json esc-other.json other
bash "$R" check "$F/esc-other.json" >"$W/80c.log" 2>&1; expect "check: escalation outside the list" 5 $?
jq '.verification_obligations[0].escalation = "product_choice"' "$F/p1-obligation.json" > "$F/esc-on-obligation.json"
bash "$R" check "$F/esc-on-obligation.json" >"$W/80d.log" 2>&1; expect "check: escalation on an obligation" 5 $?
# 81. obligations --carry collects the carried P1s, origin plan-c2, criterion from the
# finding's recommendation, numbered after the obligations; left open at step 7 -> draft
bash "$R" obligations "$F/h363-codex.json" --carry "$F/approve.json" "$F/h318-a3.json" >"$W/81.json" 2>"$W/81.err"; expect "obligations with carried P1s" 0 $?
ok "carried P1 numbered after the obligations, with its origin" '[ "$(jq -r "[.[] | .id + \"=\" + (.origin // \"plan\")] | join(\",\")" "$W/81.json")" = "O1=plan,O2=plan-c2" ]'
ok "carried P1 keeps its criterion and basis" '[ "$(jq -r ".[1].criterion" "$W/81.json")" = "The endpoint lives in the sign-in Features slice, behind a Features port implemented in Adapters." ] && [ "$(jq -r ".[1].basis.reference" "$W/81.json")" = "ADR-ARCH-034, decision 1" ]'
bash "$R" pending "$W/81.json" invalid > "$W/ids-carried"
rv carried-open.json block '[]' '[]' '[["O1","resolved"],["O2","unresolved"]]'
dec carried-open-c2 draft diff 2 "$F/carried-open.json" "$F/approve.json" "$W/ids-carried" "$W/ids-none"
# a carried obligation never comes from a P0, a regression or an escalated finding
bash "$R" obligations --carry "$F/p0-late.json" "$F/h318-a2.json" "$F/esc-meaning.json" >"$W/81b.json" 2>&1; expect "obligations: nothing to carry" 0 $?
ok "nothing carried from a P0, a regression or an escalation" '[ "$(jq length "$W/81b.json")" = 0 ]'
# 82. the issue breakdown review is unchanged: a new P1 at its second cycle stops
dec breakdown-c2-new-p1 stop breakdown 2 "$F/approve.json" "$F/h318-a1.json"

# 83-87. the diff review continues when nothing is open (issue #434; ADR-ORG-010 §5,
# ADR-ORG-011, ADR-ORG-012): pinned at both cycles, so that a change of decide that stops or
# drafts an approved diff fails here and not on a real run.
rv o1-resolved.json approve '[]' '[]' '[["O1","resolved"]]'
rv c1-resolved.json approve '[]' '[]' '[["C1","resolved"]]'
# 83. diff review, first cycle: both approve, nothing listed
dec diff-c1-clean continue diff 1 "$F/approve.json" "$F/approve.json"
# 84. diff review, first cycle: both resolve the plan's obligation
dec diff-c1-obligations-resolved continue diff 1 "$F/o1-resolved.json" "$F/o1-resolved.json"
# 85. diff review, second cycle: both approve, without identifiers files
dec diff-c2-clean continue diff 2 "$F/approve.json" "$F/approve.json"
# 86. diff review, second cycle: an earlier P1 resolved by its reviewer, with identifiers files
dec diff-c2-earlier-resolved continue diff 2 "$F/c1-resolved.json" "$F/approve.json" "$W/ids-c1-p1" "$W/ids-none"
# 87. diff review, second cycle: the obligation one reviewer left in the first cycle, resolved
# now; the other resolved it then and is not asked again (ADR-ORG-011)
dec diff-c2-obligation-resolved continue diff 2 "$F/o1-resolved.json" "$F/approve.json" "$W/ids-o-p" "$W/ids-none"

# 88-90. issue #436: escalation is required on a blocking finding, as every property, by the
# second reviewer's strict mode; null unless escalated
jq '.blocking_findings[0] |= del(.escalation)' "$F/h318-a1.json" > "$F/no-escalation-key.json"
bash "$R" check "$F/no-escalation-key.json" >"$W/88.log" 2>&1; expect "check: blocking finding without escalation" 5 $?
bash "$R" check "$F/h318-a1.json" >"$W/89.log" 2>&1; expect "check: blocking finding with escalation null" 0 $?
# 90. obligations --carry still carries a P1 whose escalation is null, and not an escalated one
bash "$R" obligations --carry "$F/h318-a1.json" "$F/esc-meaning.json" >"$W/90.json" 2>&1; expect "obligations --carry with escalation null" 0 $?
ok "the P1 with escalation null is carried, the escalated one is not" '[ "$(jq -r "[.[] | .title] | join(\";\")" "$W/90.json")" = "A completed flow can still verify another contact" ]'

# 91-98. issue #445: idsfile writes a reviewer's identifiers file for a cycle, from the
# obligations file and that reviewer's previous output, so that the agent never writes it
# by hand (#320 on #444: both files left empty at the diff review's first cycle, exit 5)
# 91. plan review, first cycle: nothing to answer, an empty file
bash "$R" idsfile "$W/91.ids" C >"$W/91.log" 2>&1; expect "idsfile: plan, first cycle" 0 $?
ok "idsfile: plan, first cycle, an empty file" '[ -f "$W/91.ids" ] && [ ! -s "$W/91.ids" ]'
# 92. diff review, first cycle: every obligation, as pending prints them
bash "$R" idsfile "$W/92.ids" X --obligations "$W/obl3.json" >"$W/92.log" 2>&1; expect "idsfile: diff, first cycle" 0 $?
ok "idsfile: diff, first cycle, every obligation" 'cmp -s "$W/92.ids" <(bash "$R" pending "$W/obl3.json" invalid)'
# 93. diff review, second cycle: the obligations left open, then the reviewer's own findings
rv o-first-block.json block '[["P1",false,"The retry is not bounded"]]' '[]' '[["O1","resolved"],["O2","unresolved"],["O3","unresolved"]]'
bash "$R" idsfile "$W/93.ids" C --obligations "$W/obl3.json" --previous "$F/o-first-block.json" >"$W/93.log" 2>&1; expect "idsfile: diff, second cycle" 0 $?
ok "idsfile: diff, second cycle, pending obligations then findings" '[ "$(cut -f1 "$W/93.ids" | paste -sd, -)" = "O2,O3,C1" ]'
ok "idsfile: diff, second cycle, the finding's priority and title" '[ "$(sed -n 3p "$W/93.ids")" = "$(printf "C1\tP1\tThe retry is not bounded")" ]'
# 94. plan review, second cycle: the reviewer's own findings only
bash "$R" idsfile "$W/94.ids" X --previous "$F/c-block-p1.json" >"$W/94.log" 2>&1; expect "idsfile: plan, second cycle" 0 $?
ok "idsfile: plan, second cycle, as ids prints them" 'cmp -s "$W/94.ids" <(bash "$R" ids X "$F/c-block-p1.json")'
# 95. after an invalid first-cycle output: every obligation, no finding
bash "$R" idsfile "$W/95.ids" C --obligations "$W/obl3.json" --previous invalid >"$W/95.log" 2>&1; expect "idsfile: after an invalid output" 0 $?
ok "idsfile: after an invalid output, every obligation and nothing else" '[ "$(cut -f1 "$W/95.ids" | paste -sd, -)" = "O1,O2,O3" ]'
# 96. an existing file is never overwritten
printf 'C9\tP1\tkept\n' > "$W/96.ids"
bash "$R" idsfile "$W/96.ids" C --obligations "$W/obl3.json" >"$W/96.log" 2>&1; expect "idsfile: existing file refused" 2 $?
ok "idsfile: existing file left as it was" '[ "$(cat "$W/96.ids")" = "$(printf "C9\tP1\tkept")" ]'
# 97. usage: a bad prefix, a missing obligations or previous file, an unknown option -> 2
bash "$R" idsfile "$W/97a.ids" c >"$W/97a.log" 2>&1; expect "idsfile: bad prefix" 2 $?
bash "$R" idsfile "$W/97b.ids" C --obligations "$W/no-such.json" >"$W/97b.log" 2>&1; expect "idsfile: missing obligations file" 2 $?
bash "$R" idsfile "$W/97c.ids" C --previous "$W/no-such.json" >"$W/97c.log" 2>&1; expect "idsfile: missing previous output" 2 $?
bash "$R" idsfile "$W/97d.ids" C --other x >"$W/97d.log" 2>&1; expect "idsfile: unknown option" 2 $?
bash "$R" idsfile "$REPO/review-ids-fixture.ids" C >"$W/97e.log" 2>&1; expect "idsfile: inside the repository" 2 $?
ok "idsfile: no file left by a refused call" '[ ! -e "$REPO/review-ids-fixture.ids" ]'
ok "idsfile: no file left by a refused call, outside" '[ ! -e "$W/97a.ids" ] && [ ! -e "$W/97b.ids" ] && [ ! -e "$W/97c.ids" ] && [ ! -e "$W/97d.ids" ]'
# 98. the friction itself: a first-cycle output that answers every obligation fails check
# against an empty file, and passes against the file idsfile wrote
rv o-all.json approve '[]' '[]' '[["O1","resolved"],["O2","resolved"],["O3","resolved"]]'
: > "$W/98-empty.ids"
bash "$R" check "$F/o-all.json" "$W/98-empty.ids" >"$W/98a.log" 2>&1; expect "check: answers against an empty file" 5 $?
bash "$R" check "$F/o-all.json" "$W/92.ids" >"$W/98b.log" 2>&1; expect "check: answers against the file idsfile wrote" 0 $?

# 99-107. issue #446: a reviewer reads its input from a file that review.sh marks; each
# reviewer returns the read markers it read, in order, and check compares them (ADR-ORG-013)
seq -f 'input line %g' 450 > "$W/m.in"; cp "$W/m.in" "$W/m.orig"
# 99. mark: one marker after every 200 lines and one at the end, each on its own line
bash "$R" mark "$W/m.in" >"$W/99.log" 2>&1; expect "mark: a 450-line input" 0 $?
ok "mark: three markers for 450 lines" '[ "$(grep -c . "$W/m.in.markers" 2>/dev/null)" = 3 ]'
ok "mark: markers are read-marker-<ten digits>" '[ -s "$W/m.in.markers" ] && ! grep -vqxE "read-marker-[0-9]{10}" "$W/m.in.markers"'
ok "mark: markers are distinct" '[ "$(sort -u "$W/m.in.markers" | grep -c .)" = 3 ]'
ok "mark: markers in the input, in order, after lines 200, 400 and at the end" \
  '[ "$(grep -nxE "read-marker-[0-9]{10}" "$W/m.in" | cut -d: -f1 | paste -sd, -)" = "201,402,453" ] && cmp -s <(grep -xE "read-marker-[0-9]{10}" "$W/m.in") "$W/m.in.markers"'
ok "mark: the input otherwise unchanged" 'cmp -s <(grep -vxE "read-marker-[0-9]{10}" "$W/m.in") "$W/m.orig"'
# 100. a marked input is still sendable: no secret shape, no finding identifier
bash "$R" scan "$W/m.in" >"$W/100a.log" 2>&1; expect "mark: marked input passes scan" 0 $?
bash "$R" noids "$W/m.in" >"$W/100b.log" 2>&1; expect "mark: marked input passes noids" 0 $?
# 101. mark: a short input gets its end marker; two inputs get different markers
printf 'one line\n' > "$W/m1.in"; printf 'one line\n' > "$W/m2.in"
bash "$R" mark "$W/m1.in" >/dev/null 2>&1; bash "$R" mark "$W/m2.in" >/dev/null 2>&1
ok "mark: one marker for a one-line input" '[ "$(grep -c . "$W/m1.in.markers" 2>/dev/null)" = 1 ] && [ "$(tail -1 "$W/m1.in")" = "$(cat "$W/m1.in.markers")" ]'
ok "mark: markers differ between inputs" '[ -s "$W/m1.in.markers" ] && ! cmp -s "$W/m1.in.markers" "$W/m2.in.markers"'
# 102. mark refuses an input already marked, a missing input, an input inside the repository
cp "$W/m.in" "$W/m.again"
bash "$R" mark "$W/m.in" >"$W/102a.log" 2>&1; expect "mark: already marked (markers file)" 2 $?
ok "mark: an already marked input left as it was" 'cmp -s "$W/m.in" "$W/m.again"'
cp "$W/m.in" "$W/m-copy.in"
bash "$R" mark "$W/m-copy.in" >"$W/102b.log" 2>&1; expect "mark: already marked (marker lines)" 2 $?
ok "mark: no markers file for a refused input" '[ ! -e "$W/m-copy.in.markers" ]'
printf 'no marker yet\n' > "$W/m3.in"; printf 'read-marker-1234567890\n' > "$W/m3.in.markers"
bash "$R" mark "$W/m3.in" >"$W/102e.log" 2>&1; expect "mark: a markers file already there" 2 $?
ok "mark: the input and its markers file left as they were" '[ "$(cat "$W/m3.in")" = "no marker yet" ] && [ "$(cat "$W/m3.in.markers")" = "read-marker-1234567890" ]'
bash "$R" mark "$W/no-such.in" >"$W/102c.log" 2>&1; expect "mark: missing input" 2 $?
printf 'x\n' > "$REPO/review-mark-fixture.in"
bash "$R" mark "$REPO/review-mark-fixture.in" >"$W/102d.log" 2>&1; expect "mark: input inside the repository" 2 $?
ok "mark: nothing written in the repository" '[ ! -e "$REPO/review-mark-fixture.in.markers" ] && [ "$(cat "$REPO/review-mark-fixture.in")" = x ]'
rm -f "$REPO/review-mark-fixture.in" "$REPO/review-mark-fixture.in.markers"
# 103. check --markers: the markers read, every one and in order -> 0
mk_out() { jq --slurpfile m <(jq -R . "$2") '. + {read_markers: $m}' "$F/valid-approve.json" > "$1"; }
jq_out() { jq "$2" "$F/valid-approve.json" > "$1"; }
mk_out "$W/m-ok.json" "$W/m.in.markers"
bash "$R" check "$W/m-ok.json" --markers "$W/m.in.markers" >"$W/103.log" 2>&1; expect "check --markers: every marker, in order" 0 $?
ok "check --markers: says how many markers matched" 'grep -qF "read markers: 3 of 3" "$W/103.log"'
# 104. check --markers: a marker missing, two swapped, one extra, none -> 5
m1="$(sed -n 1p "$W/m.in.markers")"; m2="$(sed -n 2p "$W/m.in.markers")"; m3="$(sed -n 3p "$W/m.in.markers")"
jq_out "$W/m-miss.json" ". + {read_markers: [\"$m1\", \"$m3\"]}"
jq_out "$W/m-swap.json" ". + {read_markers: [\"$m2\", \"$m1\", \"$m3\"]}"
jq_out "$W/m-extra.json" ". + {read_markers: [\"$m1\", \"$m2\", \"$m3\", \"read-marker-0000000000\"]}"
jq_out "$W/m-none.json" ". + {read_markers: []}"
jq_out "$W/m-joined.json" ". + {read_markers: [\"$m1\n$m2\", \"$m3\"]}"
for c in miss swap extra none joined; do
  bash "$R" check "$W/m-$c.json" --markers "$W/m.in.markers" >"$W/104-$c.log" 2>&1; expect "check --markers: $c" 5 $?
done
ok "check --markers: says the markers differ" 'grep -qF "INVALID read markers" "$W/104-miss.log"'
# 105. check --markers with identifiers, and usage
jq --slurpfile m <(jq -R . "$W/m.in.markers") '. + {read_markers: $m, resolutions: [{finding_id: "O1", status: "resolved", evidence: "e"}, {finding_id: "O2", status: "resolved", evidence: "e"}, {finding_id: "O3", status: "resolved", evidence: "e"}]}' "$F/valid-approve.json" > "$W/m-ids.json"
bash "$R" check "$W/m-ids.json" "$W/92.ids" --markers "$W/m.in.markers" >"$W/105a.log" 2>&1; expect "check: identifiers and markers" 0 $?
bash "$R" check "$W/m-ok.json" --markers "$W/no-such.markers" >"$W/105b.log" 2>&1; expect "check --markers: missing markers file" 2 $?
bash "$R" check "$W/m-ok.json" --markers >"$W/105c.log" 2>&1; expect "check --markers: no file named" 2 $?
# 106. the schema requires read_markers: an output without them is refused
jq 'del(.read_markers)' "$W/m-ok.json" > "$W/m-absent.json"
bash "$R" check "$W/m-absent.json" >"$W/106.log" 2>&1; expect "check: output without read_markers" 5 $?
# 107. codex: a marked input -> its output's markers are compared
cp "$W/clean.in" "$W/cm.in"; bash "$R" mark "$W/cm.in" >/dev/null 2>&1
mk_out "$W/cm-ok.json" "$W/cm.in.markers"
cat > "$W/bin/codex" <<STUB
#!/usr/bin/env bash
case "\$1" in --version) echo "codex-cli 0.0.0-stub";; login) echo "Logged in using ChatGPT";;
  *) out=""; while [ \$# -gt 0 ]; do [ "\$1" = "-o" ] && out="\$2"; shift; done
     cp "\${STUB_OUT:?}" "\$out";; esac
STUB
chmod +x "$W/bin/codex"
STUB_OUT="$W/cm-ok.json" PATH="$W/bin:$PATH" bash "$R" codex "$W/cm.in" "$W/cm-out1.json" "$W/cm1" >"$W/107a.log" 2>&1; expect "codex: marked input, markers returned" 0 $?
STUB_OUT="$W/m-none.json" PATH="$W/bin:$PATH" bash "$R" codex "$W/cm.in" "$W/cm-out2.json" "$W/cm2" >"$W/107b.log" 2>&1; expect "codex: marked input, no markers returned" 5 $?
ok "codex: the input's markers file was used" 'grep -qF "INVALID read markers" "$W/107b.log"'
# 108. outside any git work tree, CLAUDE_PROJECT_DIR unset: exit 2 and the reason on stderr, by the
# script's path and through the plugin's command
mkdir "$W/no-tree"
ok "outside a work tree: the directory is in none" '! git -C "$W/no-tree" rev-parse --show-toplevel >/dev/null 2>&1'
notree() { (cd "$W/no-tree" && env -u CLAUDE_PROJECT_DIR PATH="$HERE/../../bin:$PATH" "$@") >"$W/108.out" 2>"$W/108.err"; }
notree bash "$R" scan "$W/clean.in"; expect "outside a work tree: review.sh scan" 2 $?
ok "outside a work tree: review.sh says why on stderr" 'grep -qxF "review.sh: not inside a git work tree" "$W/108.err"'
notree agent-delivery-review scan "$W/clean.in"; expect "outside a work tree: agent-delivery-review scan" 2 $?
ok "outside a work tree: agent-delivery-review says why on stderr" 'grep -qxF "review.sh: not inside a git work tree" "$W/108.err"'

# 109. codex holds a review lock while it runs (issue #9): the run guards refuse edits in the work
# tree while it lives, and it is gone on every exit, a failure included
cat > "$W/bin/codex" <<STUB
#!/usr/bin/env bash
case "\$1" in --version) echo "codex-cli 0.0.0-stub";; login) echo "Logged in using ChatGPT";;
  *) out=""; while [ \$# -gt 0 ]; do [ "\$1" = "-o" ] && out="\$2"; shift; done
     for f in "$RUN_LOG_DIR"/reviews/codex.*; do [ -f "\$f" ] && { echo "\$f"; cat "\$f"; }; done > "$W/lock-seen"
     cp "\${STUB_OUT:?}" "\$out";; esac
STUB
chmod +x "$W/bin/codex"
rm -f "$W/lock-seen"
STUB_OUT="$W/cm-ok.json" PATH="$W/bin:$PATH" bash "$R" codex "$W/cm.in" "$W/lock-out1.json" "$W/lock1" >"$W/109a.log" 2>&1; expect "codex: with its lock" 0 $?
ok "codex: a lock while codex runs, named after review.sh's process" \
  '[ -s "$W/lock-seen" ] && pid="$(sed -n 2p "$W/lock-seen")" && [ "$(sed -n 1p "$W/lock-seen")" = "$RUN_LOG_DIR/reviews/codex.$pid" ]'
ok "codex: the lock records the process's start time" '[ -n "$(sed -n 3p "$W/lock-seen")" ]'
ok "codex: no lock left after the call" '[ -z "$(ls -A "$RUN_LOG_DIR/reviews" 2>/dev/null)" ]'
rm -f "$W/lock-seen"
STUB_OUT="$W/no-such-output.json" PATH="$W/bin:$PATH" bash "$R" codex "$W/cm.in" "$W/lock-out2.json" "$W/lock2" >"$W/109b.log" 2>&1; expect "codex: failing, with its lock" 6 $?
ok "codex: the failing call held a lock" '[ -s "$W/lock-seen" ]'
ok "codex: no lock left after a failure" '[ -z "$(ls -A "$RUN_LOG_DIR/reviews" 2>/dev/null)" ]'
bash "$R" codex "$W/secret.in" "$W/lock-out3.json" "$W/lock3" >"$W/109c.log" 2>&1; expect "codex: refused by the scan" 3 $?
ok "codex: no lock left after a refusal" '[ -z "$(ls -A "$RUN_LOG_DIR/reviews" 2>/dev/null)" ]'

# 98-103. ask: a call to Codex for another skill (the design, issue #11), through the same scan,
# copy, denied paths, lock, guard and bound, with a schema of its own
cat > "$W/ask.schema.json" <<'EOF'
{"$schema": "https://json-schema.org/draft/2020-12/schema", "type": "object", "additionalProperties": false,
 "required": ["answer", "read_markers"], "properties": {"answer": {"type": "string"}, "read_markers": {"type": "array", "items": {"type": "string"}}}}
EOF
cat > "$W/bin/codex" <<STUB
#!/usr/bin/env bash
case "\$1" in --version) echo "codex-cli 0.0.0-stub";; login) echo "Logged in using ChatGPT";;
  *) printf '%s\n' "\$@" > "$W/args"; ls "$RUN_LOG_DIR/reviews" > "$W/ask-lock" 2>/dev/null; out=""; schema=""
     while [ \$# -gt 0 ]; do case "\$1" in -o) out="\$2";; --output-schema) schema="\$2";; esac; shift; done
     cp "\$schema" "$W/ask-schema-seen"; printf 'model: stub-model\nreasoning effort: high\n' >&2
     echo '{"answer": "a", "read_markers": []}' > "\$out"; printf 'tokens used\n1,234\n' >&2;; esac
STUB
chmod +x "$W/bin/codex"; mkdir -p "$W/askdir"
ask() { PATH="$W/bin:$PATH" bash "$R" ask "$@"; }
ask "$W/clean.in" "$W/askdir/out.json" "$W/askdir/design-answer-c1-codex" "$W/ask.schema.json" >"$W/98.log" 2>&1; expect "ask" 0 $?
ok "ask: the model and the effort of the critical level" '[ "$(grep -A1 -xF -e -m "$W/args" | tail -1) $(grep -A1 -xF -e --effort "$W/args" | tail -1)" = "$(jq -r ".levels.critical | .model + \" \" + .effort" "$HERE/codex-levels.json")" ]'
ok "ask: no web search, no subagent, no memory, no --sandbox" '[ "$(grep -A1 -xF -e "--web-search" "$W/args" | tail -n 1)" = disabled ] && grep -qxF -e "--no-subagents" "$W/args" && grep -qxF -e "--no-read-memories" "$W/args" && ! grep -q "web_search" "$W/args" && ! grep -qxE -e "-s|--sandbox(=.*)?" "$W/args"'
ok "ask: the repository and the call's own directory denied" 'grep -qF "\"$REPO\"=\"deny\"" "$W/args" && grep -qF "\"$W/askdir\"=\"deny\"" "$W/args"'
ok "ask: its own schema" 'cmp -s "$W/ask.schema.json" "$W/ask-schema-seen"'
ok "ask: holds the review lock" 'grep -q "^codex\.[0-9]*$" "$W/ask-lock"'
ok "ask: logged with model, effort, tokens and seconds" \
  'tail -1 "$RUN_LOG_DIR/codex-calls.jsonl" | jq -e ".step == \"design-answer\" and .cycle == 1 and .tokens == 1234 and .model == \"stub-model\" and .effort == \"high\" and (.seconds | type) == \"number\"" >/dev/null'
ok "ask: a quota that the CLI does not give is null in the record, never a zero" \
  'tail -1 "$RUN_LOG_DIR/codex-calls.jsonl" | jq -e ".quota.before == {five_hours: null, week: null} and .quota.after == {five_hours: null, week: null} and .quota.usable == false" >/dev/null && grep -q "^codex: quota not known" "$W/98.log"'
# The same call with a CLI that gives its quota (atseandco/agent-delivery#72): read before and after, without a model, and never while the copy is denied
cp "$W/bin/codex" "$W/codex.old"; cat > "$W/bin/codex" <<STUB
#!/usr/bin/env bash
case "\$1" in --version) echo "codex-cli 0.180.0";; login) echo "Logged in using ChatGPT";;
  app-server) n="\$(cat "$W/quota.n" 2>/dev/null || echo 0)"; echo \$((n + 1)) > "$W/quota.n"; ls "$RUN_LOG_DIR/reviews" > "$W/quota-lock.\$n" 2>/dev/null
     while IFS= read -r line; do id="\$(jq -r '.id // empty' <<< "\$line")"
       case "\$(jq -r .method <<< "\$line")" in initialize) echo "{\\"id\\":\$id,\\"result\\":{}}";;
         account/rateLimits/read) jq -cn --argjson id "\$id" --argjson u \$((44 + 3 * n)) '{id: \$id, result: {accountId: "acct-SECRET-1", rateLimits: {primary: {usedPercent: \$u, windowDurationMins: 300, resetsAt: 4102444800}, secondary: {usedPercent: 21, windowDurationMins: 10080, resetsAt: 4102444800}}}}';; esac; done;;
  *) printf '%s\n' "\$@" > "$W/args"; out=""; while [ \$# -gt 0 ]; do case "\$1" in -o) out="\$2";; esac; shift; done
     printf 'model: stub-model\nreasoning effort: high\n' >&2; echo '{"answer": "a", "read_markers": []}' > "\$out"; printf 'tokens used\n1,234\n' >&2;; esac
STUB
rm -f "$W/quota.n"
XDG_STATE_HOME="$W/qstate" ask "$W/clean.in" "$W/askdir/q.json" "$W/askdir/design-verdict-c1-codex" "$W/ask.schema.json" >"$W/98q.log" 2>&1; expect "ask: with a CLI that gives its quota" 0 $?
ok "ask: both pairs of percentages are in the call's record, and it may serve to say what a call costs" \
  'tail -1 "$RUN_LOG_DIR/codex-calls.jsonl" | jq -e ".quota.before.five_hours.left == 56 and .quota.after.five_hours.left == 53 and .quota.before.week.left == 79 and .quota.after.week.left == 79 and .quota.beside == false and .quota.window_back == false and .quota.usable == true and .tokens == 1234" >/dev/null'
ok "ask: and are said" 'grep -q "^codex: quota left before 56 % of five hours and 79 % of the week, after 53 % and 79 %" "$W/98q.log"'
ok "ask: read twice, outside the review lock, and the model's call is the one made" '[ "$(cat "$W/quota.n")" = 2 ] && [ ! -s "$W/quota-lock.0" ] && [ ! -s "$W/quota-lock.1" ] && grep -qxF exec "$W/args"'
ok "ask: no identifier of the account is kept or said" '! grep -rq "acct-SECRET" "$W/98q.log" "$RUN_LOG_DIR" "$W/askdir" "$W/qstate"'
# What the reviewer opened, counted from its log (atseandco/agent-delivery#74): the commands, the size of what they returned, the largest ones
cat > "$W/bin/codex" <<STUB
#!/usr/bin/env bash
case "\$1" in --version) echo "codex-cli 0.0.0-stub";; login) echo "Logged in using ChatGPT";;
  *) out=""; while [ \$# -gt 0 ]; do case "\$1" in -o) out="\$2";; esac; shift; done
     cat "$W/reads.log" >&2; echo '{"answer": "a", "read_markers": []}' > "\$out";; esac
STUB
{ printf 'OpenAI Codex v0.180.0\n--------\nmodel: stub-model\nreasoning effort: high\n--------\nuser\nexec\nthis line of the input is no command\n succeeded in 0ms:\nnor is this\ncodex\nI will read.\n'
  printf 'exec\n/usr/bin/zsh -lc "cat a.md\ncat b.md" in /tmp/copy\n succeeded in 0ms:\n%s\n\n' "$(head -c 999 /dev/zero | tr '\0' x)"
  printf 'exec\n/usr/bin/zsh -lc '"'"'rg -n nothing docs'"'"' in /tmp/copy\n exited 1 in 12ms:\n'
  printf 'exec\n/usr/bin/zsh -lc '"'"'cat big.md'"'"' in /tmp/copy\n succeeded in 1.2s:\n%s\ncodex\n{"answer": "a"}\ntokens used\n1,234\n' "$(head -c 4999 /dev/zero | tr '\0' y)"; } > "$W/reads.log"
ask "$W/clean.in" "$W/askdir/r.json" "$W/askdir/design-answer-c1-codex" "$W/ask.schema.json" >"$W/98r.log" 2>&1; expect "ask: a call whose log shows three commands" 0 $?
ok "ask: the record counts the commands and what they returned, the input's own lines left out" \
  'tail -1 "$RUN_LOG_DIR/codex-calls.jsonl" | jq -e ".readings.commands == 3 and .readings.bytes == 6001 and (.readings.largest | length) == 3 and .readings.largest[0] == {bytes: 5000, command: \"/usr/bin/zsh -lc \u0027cat big.md\u0027\"} and .readings.largest[1].bytes == 1001 and .readings.largest[2].bytes == 0" >/dev/null'
ok "ask: a command on several lines is kept on one, without the directory of the copy" 'tail -1 "$RUN_LOG_DIR/codex-calls.jsonl" | jq -e ".readings.largest[1].command == \"/usr/bin/zsh -lc \\\"cat a.md cat b.md\\\"\"" >/dev/null'
ok "ask: and it is said" 'grep -q "^codex: 3 commands returned 6001 bytes, the largest 5000" "$W/98r.log"'
for i in 1 2 3 4 5 6 7; do printf 'exec\n/usr/bin/zsh -lc "cat %s.md" in /tmp/copy\n succeeded in 0ms:\n%s\n' "$i" "$(head -c $((i * 10)) /dev/zero | tr '\0' z)"; done >> "$W/reads.log"
ask "$W/clean.in" "$W/askdir/r2.json" "$W/askdir/design-answer-c2-codex" "$W/ask.schema.json" >"$W/98r.log" 2>&1
ok "ask: the five largest only, the longest first, a long command cut" 'tail -1 "$RUN_LOG_DIR/codex-calls.jsonl" | jq -e ".readings.commands == 10 and (.readings.largest | length) == 5 and ([.readings.largest[].bytes] == [5000, 1001, 71, 61, 51]) and ([.readings.largest[].command | length] | max) <= 160" >/dev/null'
cp "$W/codex.old" "$W/bin/codex"
ask "$W/clean.in" "$W/askdir/r3.json" "$W/askdir/design-answer-c3-codex" "$W/ask.schema.json" >"$W/98r.log" 2>&1
ok "ask: a log without a command: none, not null" 'tail -1 "$RUN_LOG_DIR/codex-calls.jsonl" | jq -e ".readings == {commands: 0, bytes: 0, largest: []}" >/dev/null'
ask "$W/secret.in" "$W/askdir/s.json" "$W/askdir/s" "$W/ask.schema.json" >"$W/99.log" 2>&1; expect "ask: secret in the input" 3 $?
ask "$W/root.in" "$W/askdir/r.json" "$W/askdir/r" "$W/ask.schema.json" >"$W/99b.log" 2>&1; expect "ask: repository path in the input" 9 $?
ask "$W/clean.in" "$W/askdir/n.json" "$W/askdir/n" "$W/none.schema.json" >"$W/99c.log" 2>&1; expect "ask: no such schema" 2 $?
ask "$W/clean.in" "$W/askdir/e.json" "$W/askdir/e" "$W/ask.schema.json" high >"$W/99d.log" 2>&1; expect "ask: an effort is not taken from the command line" 2 $?
PATH="$W/bin:$PATH" bash "$R" codex "$W/clean.in" "$W/askdir/rev.json" "$W/askdir/plan-c1-codex" >"$W/100.log" 2>&1
ok "codex: no web search setting" '[ -s "$W/args" ] && ! grep -q "web_search" "$W/args"'
ok "codex: the effort that Codex used is printed" 'grep -qx "codex: reasoning effort high" "$W/100.log"'
# validate: a schema and the read markers, for the same skill
bash "$R" validate "$W/askdir/out.json" "$W/ask.schema.json" >"$W/101.log" 2>&1; expect "validate" 0 $?
echo '{"answer": 1, "read_markers": []}' > "$W/askdir/bad.json"
bash "$R" validate "$W/askdir/bad.json" "$W/ask.schema.json" >"$W/102.log" 2>&1; expect "validate: refused by the schema" 5 $?
echo 'read-marker-0123456789' > "$W/ask.markers"
bash "$R" validate "$W/askdir/out.json" "$W/ask.schema.json" --markers "$W/ask.markers" >"$W/103.log" 2>&1; expect "validate: a read marker missing" 5 $?

# obligations --out: the same array in a file, so that the skill needs no redirection (issue #17)
bash "$R" obligations "$F/h363-codex.json" --carry "$F/approve.json" "$F/h318-a3.json" --out "$W/out17.json" >"$W/out17.log" 2>&1; expect "obligations --out" 0 $?
ok "obligations --out: the file holds what stdout would" 'cmp -s "$W/out17.json" "$W/81.json"'
bash "$R" obligations "$F/h363-codex.json" --out >/dev/null 2>&1; expect "obligations --out without a file" 2 $?
bash "$R" obligations "$F/h363-codex.json" --out "$PWD/out17.json" >"$W/out17.log" 2>&1; expect "obligations --out inside the repository" 2 $?
ok "obligations --out inside the repository: refused, nothing written" 'grep -qF "refused, inside the repository" "$W/out17.log" && [ ! -e "$PWD/out17.json" ]'

# ---- issue #23: a refused output is asked for once more (ADR-ORG-017 section 5) --------------------
# The stub answers what $W/answer.json holds, with the read markers of its input where the fixture says
# "@MARKERS", keeps that input, and reports its tokens.
cat > "$W/bin/codex" <<STUB
#!/usr/bin/env bash
case "\$1" in --version) echo "codex-cli 0.0.0-stub"; exit;; login) echo "Logged in using ChatGPT"; exit;; esac
echo call >> "$W/rep-calls"; cat > "$W/rep-stdin"
out=""; while [ \$# -gt 0 ]; do [ "\$1" = "-o" ] && out="\$2"; shift; done
printf 'model: stub-model\nreasoning effort: high\ntokens used\n%s\n' "\$(cat "$W/tokens")" >&2
[ ! -e "$W/rep-fails" ] || { cp "$W/answer.json" "\$out"; exit 1; }
jq --argjson m "\$(grep -xE 'read-marker-[0-9]{10}' "$W/rep-stdin" | jq -R . | jq -s .)" 'if .read_markers == ["@MARKERS"] then .read_markers = \$m else . end' "$W/answer.json" > "\$out"
STUB
chmod +x "$W/bin/codex"; echo 1,111 > "$W/tokens"
rcalls() { if [ -f "$W/rep-calls" ]; then grep -c . "$W/rep-calls"; else echo 0; fi; }
answer() { jq '.read_markers = ["@MARKERS"]' "$F/$1" > "$W/answer.json"; }           # what Codex answers next
says() { jq --argjson m "$(jq -R . "$1.in.markers" | jq -s .)" '.read_markers = $m' "$F/$2" > "$1.json"; }  # the subagent's message
review_input() { # <prefix> [<identifiers file>]: a call's input, marked, and its identifiers
  mkdir -p "$(dirname "$1")"; { echo "Review the plan below."; seq -f 'plan line %g' 250; } > "$1.in"; cp "$1.in" "$1.orig"
  cp "${2:-$W/ids-none}" "$1.ids"; bash "$R" mark "$1.in" >/dev/null 2>&1; }
cdx() { PATH="$W/bin:$PATH" bash "$R" codex "$1.in" "$1.json" "$1" "$1.ids" >"$W/rep.log" 2>&1; }
rpt() { bash "$R" repeat "$@" >"$W/rep.log" 2>&1; }
unmarked() { grep -vxE 'read-marker-[0-9]{10}' "$1"; }
rv unasked.json approve '[]' '[]' '[["X1","resolved"],["X2","resolved"]]'

# 110. Codex: refused, then accepted. The same rule under a plan's, a breakdown's and a document's names
for step in plan breakdown documents; do
  C="$W/rep-$step/$step-c1-codex"; review_input "$C"; cp "$C.in" "$W/first.in"; cp "$C.in.markers" "$W/first.markers"; : > "$RUN_LOG_DIR/codex-calls.jsonl"
  echo 1,111 > "$W/tokens"; answer unasked.json; cdx "$C"; expect "$step: a first output that answers what it was not asked" 5 $?
  ok "$step: check says how it is asked for once more" 'grep -F "review.sh repeat" "$W/rep.log" | grep -qF "$C"'
  cp "$C.json" "$W/first.json"
  rpt "$C"; expect "$step: repeat" 0 $?
  ok "$step: the refused output and its files are kept under other names" \
    'cmp -s "$C.refused.json" "$W/first.json" && cmp -s "$C.refused.in" "$W/first.in" && cmp -s "$C.refused.in.markers" "$W/first.markers" && [ -s "$C.refused.stderr" ] && [ -s "$C.refused.call.json" ] && [ -s "$C.refused.before" ] && [ ! -e "$C.json" ]'
  ok "$step: the same input, then the check's error, and nothing else" \
    '[ -s "$C.in" ] && cmp -s <(unmarked "$C.in" | head -n 251) "$C.orig" && unmarked "$C.in" | tail -n +252 | grep -qF "not asked or answered twice X1,X2" && [ "$(unmarked "$C.in" | wc -l)" -le 256 ]'
  ok "$step: the error names no path of this machine" '! unmarked "$C.in" | tail -n +252 | grep -qF "/"'
  ok "$step: fresh read markers" '[ "$(grep -c . "$C.in.markers")" = 2 ] && [ -z "$(sort "$C.in.markers" "$W/first.markers" | uniq -d)" ]'
  echo 2,222 > "$W/tokens"; answer valid-approve.json; cdx "$C"; expect "$step: the repeat, accepted" 0 $?
  ok "$step: Codex read the repeat's input" 'cmp -s "$W/rep-stdin" "$C.in"'
  ok "$step: the accepted output has the usual name, the refused one stays" 'jq -e ".resolutions == []" "$C.json" >/dev/null && cmp -s "$C.refused.json" "$W/first.json"'
  ok "$step: both calls in the run's Codex log, in one cycle, each with its tokens" \
    'jq -se --arg s "$step" "map([.step, .cycle, .tokens]) == [[\$s, 1, 1111], [\$s, 1, 2222]]" "$RUN_LOG_DIR/codex-calls.jsonl" >/dev/null'
  n="$(rcalls)"; cdx "$C"; expect "$step: an accepted call is not made again" 12 $?
  ok "$step: Codex not called" '[ "$(rcalls)" = "$n" ]'
done

# 111. refused twice: invalid, and no third call
C="$W/rep-twice/plan-c2-codex"; review_input "$C" "$W/ids-x1-p1"
answer unasked.json; cdx "$C"; cp "$C.json" "$W/first.json" 2>/dev/null; n="$(rcalls)"
cdx "$C"; expect "a refused call is not made again without its repeat" 12 $?
rpt "$C"; expect "the repeat of a second cycle" 0 $?
cdx "$C"; expect "refused twice" 5 $?
ok "refused twice: check says that it counts as invalid" 'grep -qF "invalid" <(grep "^check: refused twice" "$W/rep.log")'
cp "$C.in" "$W/second.in"
rpt "$C"; expect "a second repeat of the same call" 12 $?
ok "a second repeat: says that the output is invalid, and changes nothing" 'grep -qF "invalid" "$W/rep.log" && cmp -s "$C.in" "$W/second.in" && cmp -s "$C.refused.json" "$W/first.json"'
cdx "$C"; expect "a third call to Codex" 12 $?
ok "one repeat, no third call" '[ "$(rcalls)" = "$((n + 1))" ]'
dec refused-twice-c1 revise plan 1 "$F/approve.json" invalid
dec refused-twice-c2 stop plan 2 "$F/approve.json" invalid

# 112. Claude: the same rule, the same files
for step in plan breakdown documents; do
  C="$W/rep-$step/$step-c2-claude"; review_input "$C" "$W/ids-c1-p1"; bash "$R" guard "$C.before" >/dev/null; bash "$R" guard "$C.after" >/dev/null
  cp "$C.in" "$W/first.in"; says "$C" unasked.json; cp "$C.json" "$W/first.json"
  bash "$R" check "$C.json" "$C.ids" --markers "$C.in.markers" >"$W/rep.log" 2>&1; expect "$step, Claude: refused" 5 $?
  rpt "$C"; expect "$step, Claude: repeat" 0 $?
  ok "$step, Claude: kept, and a new input with other markers" \
    'cmp -s "$C.refused.json" "$W/first.json" && cmp -s "$C.refused.in" "$W/first.in" && [ -e "$C.refused.before" ] && [ -e "$C.refused.after" ] && [ ! -e "$C.json" ] && ! cmp -s "$C.in.markers" "$C.refused.in.markers" && unmarked "$C.in" | tail -n 5 | grep -qF "not answered C1"'
  says "$C" c1-resolved.json; bash "$R" check "$C.json" "$C.ids" --markers "$C.in.markers" >"$W/rep.log" 2>&1; expect "$step, Claude: the repeat, accepted" 0 $?
  rpt "$C"; expect "$step, Claude: no second repeat" 12 $?
done
# the first call's message does not pass for the repeat's: its markers are the first input's
C="$W/rep-old/plan-c1-claude"; review_input "$C"; says "$C" unasked.json; rpt "$C"; cp "$C.refused.in.markers" "$W/old.markers" 2>/dev/null
jq --argjson m "$(jq -R . "$W/old.markers" 2>/dev/null | jq -s .)" '.read_markers = $m' "$F/valid-approve.json" > "$C.json"
bash "$R" check "$C.json" "$C.ids" --markers "$C.in.markers" >"$W/rep.log" 2>&1; expect "the first input's markers are refused for the repeat" 5 $?

# 113. each kind of refusal reaches the repeat, without the noise of the validator nor a path
C="$W/rep-kinds/plan-c1-claude"
kind() { # <name> <text the input must hold>, the output on stdin
  rm -rf "$W/rep-kinds"; review_input "$C"; cat > "$C.json"; rpt "$C"; expect "repeat after $1" 0 $?
  ok "  the error, alone" 'unmarked "$C.in" | tail -n +252 | grep -qF -- "'"$2"'" && ! unmarked "$C.in" | tail -n +252 | grep -qE "/home|/tmp|sha256|pnpm|counts as|review.sh"'; }
echo 'Here is my review.' | kind "a text that is not JSON" "not a JSON document"
jq 'del(.summary)' "$F/valid-approve.json" | kind "a field missing" "must have required property 'summary'"
cat "$F/verdict-disagrees.json" | kind "a verdict that disagrees" "INCONSISTENT"
cat "$F/valid-approve.json" | kind "read markers missing" "INVALID read markers"

# 114. what is not a repeat: exits 3, 4, 6, 7, 8 and 9 keep their meaning, and nothing is moved
rep_none() { ok "  nothing moved" '[ -z "$(ls "$(dirname "$C")" | grep refused)" ] && cmp -s "$C.in" "$W/first.in"'; }
C="$W/rep-valid/plan-c1-claude"; review_input "$C"; cp "$C.in" "$W/first.in"; says "$C" valid-approve.json; rpt "$C"; expect "repeat of an output that passes" 2 $?; rep_none
rm "$C.json"; rpt "$C"; expect "repeat of a review that did not come back" 2 $?; rep_none
says "$C" unasked.json; rpt "$W/rep-valid/plan-c1"; expect "repeat: a name that is no call's" 2 $?
(PATH="$W/nopnpm:$PATH"; rpt "$C"); expect "repeat: the validator fails" 7 $?; rep_none
mv "$C.ids" "$C.x"; rpt "$C"; expect "repeat without the identifiers file" 2 $?; mv "$C.x" "$C.ids"; rep_none
rpt "$REPO/plan-c1-claude"; expect "repeat inside the repository" 2 $?
C="$W/rep-secret/plan-c1-claude"; mkdir -p "$(dirname "$C")"; printf 'plan\n%s\n' "$tok" > "$C.in"; : > "$C.ids"; bash "$R" mark "$C.in" >/dev/null; cp "$C.in" "$W/first.in"; says "$C" unasked.json
rpt "$C"; expect "repeat: a secret in the input" 3 $?; rep_none
C="$W/rep-path/plan-c1-claude"; mkdir -p "$(dirname "$C")"; printf 'plan\nat %s/x\n' "$REPO" > "$C.in"; : > "$C.ids"; bash "$R" mark "$C.in" >/dev/null; cp "$C.in" "$W/first.in"; says "$C" unasked.json
rpt "$C"; expect "repeat: a path of the repository in the input" 9 $?; rep_none
# a call that failed (6), even with a partial output, is made again as it is, and is not a repeat
C="$W/rep-six/diff-c1-codex"; review_input "$C"; cp "$C.in" "$W/first.in"; answer valid-approve.json
touch "$W/rep-fails"; cdx "$C"; expect "Codex unavailable, with a partial output" 6 $?; rm "$W/rep-fails"; rep_none
cdx "$C"; expect "the refused call, made again once repaired" 0 $?

# 115. the two stops that this rule is about, replayed from their public comments on michaelatsey/saas-btp.
# "(not in the comment)" stands for each text that the schema requires and the comment does not give:
# #275's Codex obligations lack their detail, basis and priority, set to P1 since check refuses a P0 there;
# no comment gives a resolution's evidence. The repeats never ran: their outputs are suppositions.
nic="(not in the comment)"
out_() { # <file> <verdict> <obligations: [[title, criterion]]> <resolutions> <non-blocking titles>
  jq -n --arg v "$2" --argjson o "$3" --argjson r "$4" --argjson b "$5" --arg nic "$nic" '{verdict: $v, summary: $nic, blocking_findings: [],
    verification_obligations: [$o[] | {title: .[0], detail: $nic, location: null, basis: {kind: "requirement", reference: $nic}, priority: "P1", criterion: .[1]}],
    resolutions: [$r[] | {finding_id: .[0], status: .[1], evidence: $nic}],
    non_blocking_findings: [$b[] | {title: ., detail: $nic, location: null, basis: {kind: "convention", reference: $nic}, recommendation: $nic}], read_markers: []}' > "$F/$1"; }
printf 'X1\tP1\tThe notice service excludes recovery delivery and retry.\nX2\tP1\tA scheduler outage can permanently lose a daily volume alert.\n' > "$W/ids-275"
nb275='["The provider identifier needs a call result carried by CallOutcome","The notice day count'"'"'s place in the lock order","The stop-link hand-off"]'
out_ r275-claude.json approve '[]' '[["X1","resolved"],["X2","resolved"]]' "$nb275"
out_ r275-claude-again.json approve '[]' '[]' "$nb275"
out_ r275-codex.json approve '[["Carry each provider message identifier through the scheduler runner.","Integration tests exercise both SendRecordedAsync and NoticeRetries with distinct provider identifiers and verify that each identifier is stored against the correct notice and account."],["Isolate individual send failures within a batch.","An integration test uses a batch in which one send succeeds, the next throws a non-cancellation exception, and a later send succeeds."]]' '[["X1","resolved"],["X2","resolved"]]' '[]'
bash "$R" check "$F/r275-codex.json" "$W/ids-275" >"$W/rep.log" 2>&1; expect "#275: Codex's output passes" 0 $?
C="$W/r275/plan-c2-claude"; review_input "$C"; says "$C" r275-claude.json
rpt "$C"; expect "#275: the subagent's refused output is asked for once more" 0 $?
ok "#275: with the error the comment quotes" 'grep -qF "INVALID resolutions: not asked or answered twice X1,X2" "$C.in"'
says "$C" r275-claude-again.json; bash "$R" check "$C.json" "$C.ids" --markers "$C.in.markers" >"$W/rep.log" 2>&1; expect "#275: the repeat without them passes" 0 $?
dec replay-275-before stop plan 2 invalid "$F/r275-codex.json" "$W/ids-none" "$W/ids-275"
dec replay-275-now continue plan 2 "$C.json" "$F/r275-codex.json" "$W/ids-none" "$W/ids-275"
ok "#275: it goes on with Codex's two obligations" 'grep -qxF "obligations: 2" "$W/dec-replay-275-now.log"'
# #272: its Codex output said block without a blocking finding, so check, which reads the verdict first, had seen
# an unresolved identifier: which one is not in the comment. Nor is how the repeat would have stated its one point,
# and the decision depends on it.
printf 'C1\tP1\t(not in the comment)\n' > "$W/ids-272"
point="Restore the INV_ACCESS_01 no-profile assertion on the real creation path"
out_ r272-claude.json approve '[["The module TestServer runs the authorization and token endpoints in a unit of work equivalent to OpenIddictUnitOfWorkMiddleware","(1) the module TestServer wraps the authorization and token endpoints in ITransactionalUnitOfWork.ExecuteAsync"]]' '[["C1","resolved"]]' '[]'
out_ r272-codex.json block "[[\"$point\",\"$nic\"]]" '[["C1","resolved"],["O1","unresolved"],["O2","resolved"],["O3","resolved"],["O4","resolved"],["O5","resolved"]]' '[]'
C="$W/r272/plan-c2-codex"; review_input "$C"; answer r272-codex.json; cdx "$C"; expect "#272: Codex's output is refused" 5 $?
ok "#272: with the error the comment quotes" 'grep -qF "not asked or answered twice C1,O1,O2,O3,O4,O5" "$W/rep.log"'
rpt "$C"; expect "#272: asked for once more" 0 $?
dec replay-272-before stop plan 2 "$F/r272-claude.json" invalid "$W/ids-272" "$W/ids-none"
out_ r272-obligation.json approve "[[\"$point\",\"$nic\"]]" '[]' '[]'
answer r272-obligation.json; cdx "$C"; expect "#272: a repeat that keeps its obligation passes" 0 $?
dec replay-272-obligation continue plan 2 "$F/r272-claude.json" "$C.json" "$W/ids-272" "$W/ids-none"
rv r272-new.json block "[[\"P1\",false,\"$point\"]]" '[]' '[]'; rv r272-regression.json block "[[\"P1\",true,\"$point\"]]" '[]' '[]'
dec replay-272-new-p1 continue plan 2 "$F/r272-claude.json" "$F/r272-new.json" "$W/ids-272" "$W/ids-none"
dec replay-272-regression stop plan 2 "$F/r272-claude.json" "$F/r272-regression.json" "$W/ids-272" "$W/ids-none"

# 116. issue #23, #323: a container had mounted a folder of the work tree that a test run deleted. The mount
# is still there and answers [ -e ]; mountinfo alone says "//deleted", and the sandbox cannot start over it.
# A mount needs a namespace: the user's own, or sudo's where the system refuses it (GitHub's runners).
cat > "$W/dead.sh" <<'EOF'
#!/usr/bin/env bash
src="$1" at="$2"; shift 2; mount --bind "$src" "$at" && rmdir "$src" && exec "$@"
EOF
at="$W/mounted folder"; mkdir "$at"
in_dead_mount() { # <folder> <command...>
  local src="$1"; shift; mkdir -p "$src"
  if unshare -Urm mount --bind "$W" "$W" 2>/dev/null; then unshare -Urm bash "$W/dead.sh" "$src" "$at" "$@"
  else sudo -n unshare -m bash "$W/dead.sh" "$src" "$at" sudo -n -u "#$(id -u)" env "PATH=$PATH" "HOME=$HOME" "RUN_LOG_DIR=$RUN_LOG_DIR" "AGENT_PROFILE=$AGENT_PROFILE" "$@"; fi
}
C="$W/dead/diff-c1-codex"; review_input "$C"; answer valid-approve.json; n="$(rcalls)"
in_dead_mount "$REPO/review-mount-fixture" env "PATH=$W/bin:$PATH" bash "$R" codex "$C.in" "$C.json" "$C" "$C.ids" >"$W/rep.log" 2>&1; expect "a denied path whose folder was deleted" 6 $?
ok "it names the path, and the folder" 'grep -F "$at" "$W/rep.log" | grep -qF "./review-mount-fixture"'
ok "Codex not called, not even its version" '[ "$(rcalls)" = "$n" ] && ! grep -qF "0.0.0-stub" "$W/rep.log"'
ok "no lock left" '[ -z "$(ls -A "$RUN_LOG_DIR/reviews" 2>/dev/null)" ]'
in_dead_mount "$W/elsewhere" env "PATH=$W/bin:$PATH" bash "$R" codex "$C.in" "$C.json" "$C" "$C.ids" >"$W/rep.log" 2>&1; expect "a deleted folder mounted from elsewhere is not denied" 0 $?
# a denied path that merely does not exist does not stop the sandbox: a worktree whose directory is gone
if git -C "$REPO" worktree add -q --detach "$W/wt" HEAD >/dev/null 2>&1; then
  made_worktree=1; rm -rf "$W/wt"; C="$W/gone/diff-c1-codex"; review_input "$C"
  cdx "$C"; expect "a worktree whose directory is gone stops nothing" 0 $?
  ok "it is denied all the same" 'grep "^permissions:" "$W/rep.log" | grep -qF "$W/wt"'
  git -C "$REPO" worktree prune; made_worktree=0
else echo "FAIL could not create a temporary worktree"; fail=$((fail+1)); fi

# ---- issue #10: exact locations, quotes that a script looks for, and two reviewers at once ---------------
# 117. a call's output gives, for each blocking finding, an exact location and a quote with its source
E="$W/ev/plan-c1-claude"; review_input "$E"
evo() { jq --argjson m "$(jq -R . "$E.in.markers" | jq -s .)" '.read_markers = $m' "$F/c-block-p1.json" | jq "${1:-.}" > "$E.json"; }   # [<jq change>]
evc() { bash "$R" check "$E.json" "$E.ids" --markers "$E.in.markers" >"$W/ev.log" 2>&1; }
evq() { evo ".blocking_findings[0].evidence = $(jq -cn --arg s "$1" --arg q "$2" '{source: $s, quote: $q}')"; evc; }   # <source> <quote>
evo; evc; expect "a blocking finding with its place and its quote" 0 $?
for l in '"src/a.cs:12"' '"src/a.cs:12-14"' '"input:3"'; do evo ".blocking_findings[0].location = $l"; evc; expect "location $l" 0 $?; done
for l in null '""' '"Plan, step 1"' '"src/a.cs"' '"src/a.cs:0"' '"line 12"'; do evo ".blocking_findings[0].location = $l"; evc; expect "location $l is not exact" 5 $?; done
evo 'del(.blocking_findings[0].evidence)'; evc; expect "a blocking finding without a quote" 5 $?
evo '.blocking_findings[0].evidence |= del(.source)'; evc; expect "a quote without its source" 5 $?
evo '.non_blocking_findings = [{title: "t", detail: "d", location: null, basis: {kind: "convention", reference: "r"}, recommendation: "x"}]'; evc; expect "a non-blocking finding may still have no place" 0 $?

# 118. the quote is looked for where the finding says, white space apart; the report names each finding
found() { ok "$1" 'grep "^evidence: finding 1 " "$W/ev.log" | grep -qF "quote found in"'; }
absent() { ok "$1" 'grep "^evidence: finding 1 " "$W/ev.log" | grep -F "Done when item 2 has no step" | grep -qF -- "'"$2"'"'; }   # <name> <what it says>
evq input "plan line 12
   plan	line 13"; expect "a quote in the input, wrapped otherwise" 0 $?; found "  found"
evq input "plan line 200 plan line 201"; found "a quote across a read marker is found"
# a reviewer cannot always count its input's lines: the report gives the line where the quote starts
n="$(grep -nx "plan line 200" "$E.in" | cut -d: -f1)"; ok "  and the line where it starts is given" 'grep "^evidence: finding 1 " "$W/ev.log" | grep -qF "quote found in the input, line $n"'
evq input "line 240 plan line 241"; n="$(grep -nx "plan line 240" "$E.in" | cut -d: -f1)"; ok "  after a read marker too, in the input as it was given" 'grep "^evidence: finding 1 " "$W/ev.log" | grep -qF "line $n"'
evq input "plan line 999 plan line 1000"; expect "a quote that is not in the input is no refusal" 0 $?; absent "  named beside its finding" "quote NOT FOUND in the input"
ok "  the count says it" 'grep -qxF "evidence: 1 blocking finding(s), 1 without a quote that was found" "$W/ev.log"'
bash "$R" decide plan 1 "$E.json" "$F/approve.json" >"$W/ev-dec1" 2>&1; evo; bash "$R" decide plan 1 "$E.json" "$F/approve.json" >"$W/ev-dec2" 2>&1
ok "  and changes no decision" 'grep -qx "decide: revise" "$W/ev-dec1" && cmp -s "$W/ev-dec1" "$W/ev-dec2"'
evq README.md "Merging stays human. Each product repository keeps"; found "a quote in a file of the work tree"
evq ./README.md:5 "Merging stays human. Each product repository keeps"; found "  its path given with ./ and a line"
evq README.md "plan line 12 plan line 13"; absent "a quote of the input is not in that file" "quote NOT FOUND in README.md"
evq no/such/file.cs "plan line 12 plan line 13"; expect "a source that does not exist is no refusal" 0 $?; absent "  named" "no such file of the work tree"
evq "../$(basename "$W")/clean.in" "plan line 12 plan line 13"; absent "a source outside the work tree is not read" "no such file of the work tree"
ig="$REPO/.env.review-fixture"
if [ -e "$ig" ]; then echo "FAIL fixture path already exists, left untouched: $ig"; fail=$((fail+1)); else
  made_fixtures=1; echo "a value that only an ignored file holds" > "$ig"
  evq .env.review-fixture "a value that only an ignored file holds"; absent "a file that git ignores is not read" "no such file of the work tree"
  ln -s .env.review-fixture "$REPO/review-link-fixture.tmp"
  evq review-link-fixture.tmp "a value that only an ignored file holds"; absent "  nor through a link" "no such file of the work tree"
  rm -f "$ig" "$REPO/review-link-fixture.tmp"; made_fixtures=0
fi
# 119. a quote that proves nothing: empty, too short, trivial, too long. It is reported, never refused
evq input ""; expect "an empty quote is no refusal" 0 $?; absent "  proves nothing" "proves nothing: it is empty"
evq input "plan line 1"; absent "a short quote proves nothing" "proves nothing: under 15 characters"
evq input "---------- {} ---------- (); ----------"; absent "a trivial quote proves nothing" "proves nothing: under 10 letters or digits"
evq input "$(seq -f 'plan line %g' 100)"; absent "an over-long quote proves nothing" "proves nothing: over 600 characters"
evq input "$(head -1 "$E.in.markers")"; absent "a read marker is not a quote" "quote NOT FOUND in the input"
ok "the schema gives the reviewers the same bounds" \
  'jq -r ".\"\$defs\".evidence.properties.quote.description" "$HERE/review-output.schema.json" | grep -F "15 to 600 characters" | grep -qF "10 letters or digits"'
# 120. a secret-shaped value is never printed, whether in the quote or in the title
evq input "GH_TOKEN=$tok"; expect "a secret-shaped quote" 0 $?; absent "  its shape is named" "github-token shape"
ok "  and it is not printed" '! grep -qF "$tok" "$W/ev.log"'
evo ".blocking_findings[0].title = \"leak $tok\""; evc; ok "a secret-shaped title is not printed" 'grep -q "^evidence: finding 1 " "$W/ev.log" && ! grep -qF "$tok" "$W/ev.log"'
# 121. Codex's call reports its quotes too, and refuses the earlier form even when its input was not marked
C="$W/ev/plan-c1-codex"; review_input "$C"; jq '.blocking_findings[0].evidence.quote = "words that nobody wrote"' "$F/c-block-p1.json" > "$F/ev-codex.json"
answer ev-codex.json; cdx "$C"; expect "codex: a quote that is not found is no refusal" 0 $?
ok "codex: it is named" 'grep "^evidence: finding 1 " "$W/rep.log" | grep -qF "quote NOT FOUND in the input"'
earlier() { jq '.blocking_findings[] |= (del(.evidence) | .location = null)' "$1"; }
earlier "$F/c-block-p1.json" > "$F/ev-earlier.json"
C="$W/ev/unmarked"; answer ev-earlier.json; jq '.read_markers = []' "$W/answer.json" > "$W/a.tmp" && mv "$W/a.tmp" "$W/answer.json"
PATH="$W/bin:$PATH" bash "$R" codex "$W/clean.in" "$C.json" "$C" >"$W/rep.log" 2>&1; expect "codex: the earlier form is refused, its input unmarked" 5 $?
# 122. an output that an earlier version saved: read as it is, and never taken for a call's
earlier "$F/c-block-p1.json" > "$F/ev-saved.json"
bash "$R" check "$F/ev-saved.json" >"$W/ev.log" 2>&1; expect "a saved output of an earlier version, without markers" 0 $?
ok "  check says that it is one" 'grep -qF "form of a version before 1.10.0" "$W/ev.log"'
jq '.blocking_findings[0].location = null' "$F/c-block-p1.json" > "$F/ev-mixed.json"
bash "$R" check "$F/ev-mixed.json" >"$W/ev.log" 2>&1; expect "  one that has the quote has the whole new form" 5 $?
jq 'del(.blocking_findings[0].priority)' "$F/ev-saved.json" > "$F/ev-nopri.json"
bash "$R" check "$F/ev-nopri.json" >"$W/ev.log" 2>&1; expect "  and the rest of the form still holds" 5 $?
evo 'del(.blocking_findings[0].evidence) | .blocking_findings[0].location = null'; evc; expect "  with the markers of a call, it is refused" 5 $?
bash "$R" ids C "$F/ev-saved.json" >"$W/ev.log" 2>&1; ok "ids reads a saved output" 'grep -q "^C1" "$W/ev.log"'
rm -f "$W/ev.ids"; bash "$R" idsfile "$W/ev.ids" C --previous "$F/ev-saved.json" >/dev/null 2>&1; ok "idsfile too" 'grep -q "^C1" "$W/ev.ids"'
dec saved-output revise plan 1 "$F/ev-saved.json" "$F/approve.json"
bash "$R" obligations --carry "$F/ev-saved.json" >"$W/ev.log" 2>&1; ok "obligations --carry too" '[ "$(jq length "$W/ev.log")" = 1 ]'

# 123. Codex fails while the subagent's output is there: that output is kept, passes, and serves the decision
# once the same Codex call is made again (exits 6, 7 and 8)
for x in 6 7 8; do
  A="$W/keep-$x/diff-c1-claude"; C="$W/keep-$x/diff-c1-codex"; review_input "$A"; review_input "$C"; cp "$C.in" "$W/first.in"
  says "$A" valid-approve.json; cp "$A.json" "$W/kept.json"; answer valid-approve.json
  case "$x" in
    6) touch "$W/rep-fails"; cdx "$C"; r=$?; rm "$W/rep-fails" ;;
    7) (PATH="$W/nopnpm:$PATH"; PATH="$W/bin:$PATH" bash "$R" codex "$C.in" "$C.json" "$C" "$C.ids") >"$W/rep.log" 2>&1; r=$? ;;
    8) mv "$W/bin/codex" "$W/codex.kept"; printf '#!/usr/bin/env bash\ncase "$1" in --version|login) echo ok;; *) sleep 30;; esac\n' > "$W/bin/codex"; chmod +x "$W/bin/codex"
       AGENT_PROFILE="$W/bounds-short.json" cdx "$C"; r=$?; mv "$W/codex.kept" "$W/bin/codex" ;;
  esac
  expect "Codex fails with $x beside a finished subagent" "$x" "$r"
  ok "  the subagent's output is as it was" 'cmp -s "$A.json" "$W/kept.json"'
  if [ "$x" = 7 ]; then bash "$R" check "$C.json" "$C.ids" --markers "$C.in.markers" >"$W/rep.log" 2>&1; else cdx "$C"; fi; expect "  the refused call goes on" 0 $?
  bash "$R" check "$A.json" "$A.ids" --markers "$A.in.markers" >"$W/rep.log" 2>&1; expect "  the subagent's output still passes" 0 $?
  dec "after-exit-$x" continue diff 1 "$A.json" "$C.json"
done

echo "== $pass passed, $fail failed"
[ "$fail" -eq 0 ]
