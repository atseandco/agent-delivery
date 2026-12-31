Read at step 7 of the skill `fix-issue`. In the commands, put the issue's number for `<issue>`,
and for `${CLAUDE_PLUGIN_ROOT}` the plugin's full path, as SKILL.md shows it: a command holds no variable.

## 7. Review the diff, for correctness and against the issue

First, before any model is called, check the protected paths that the work tree changes, new files included:

```bash
${CLAUDE_PLUGIN_ROOT}/skills/fix-issue/protected-paths.sh approved <issue> --work-tree
```

Its exit codes are read as in step 2. Exit `13`: a path that the plan did not list is not open. Take the change out of that file when the issue does not
need it, run step 6 again, then the check. Otherwise stop as in step 2, the path added to the plan that is posted, and leave the change uncommitted in the
work tree; the stop says so.

Two reviews, in this order, with a security pass between them when the diff touches a sensitive area. None
replaces another: the first looks for bugs in the diff, the last checks it against the issue.

For correctness: run the built-in `/code-review` with no target, so that it covers the
uncommitted changes, new files included. It runs in the background by default, so its
findings arrive later: wait for its findings before going further, and never commit
before they are in. Fix those that affect correctness; report the others without
fixing them. `/code-review` is not part of the agreement rule. If it led to a change,
run step 6 again.

For security, then, so that what it changes is reviewed: a script says whether the diff touches an area that the
profile calls sensitive (`sensitive_areas`).

```bash
${CLAUDE_PLUGIN_ROOT}/skills/fix-issue/security-pass.sh prepare <dir>
```

- Exit `1`: it touches none, or the profile names none. Start no subagent, and go on.
- Exit `0`: start a new `agent-delivery:security` subagent with this prompt and nothing else: "Your input is the file `<input>`.
  Read all of it, in order, with as many Read calls as it takes, before you answer." Write its final message, verbatim, to
  `<output>`; both paths are printed. Then, with the values Claude Code reports for the subagent, leaving out one that it does not report:

  ```bash
  ${CLAUDE_PLUGIN_ROOT}/skills/fix-issue/security-pass.sh accept <dir> [--model <id>] [--tokens <n>] [--seconds <n>]
  ```

  Exit `5`: the answer is refused; run `prepare` again and make the same call once more. Refused twice, or no answer: the pass
  did not come back; stop and say so.
- Follow the `next:` line. A weakness that the change introduces is fixed in this run, with a test, then step 6 runs again, and
  `prepare` gives the one pass that follows a fix. There is no third, whatever the second finds: fix it and run step 6 again; the
  agreement review reads that fix. When you judge a finding wrong, or cannot fix it here, withhold it and tell the maintainer why. One that
  you judge right and cannot fix stops the run, with reason `review`.
- A weakness that `main` holds already is not fixed here. The script has withheld it (What is never published).

`3` (a secret-shaped value in the diff), `7` or `9` is read as in `${CLAUDE_PLUGIN_ROOT}/skills/fix-issue/agreement-exits.md`; any other exit code: stop for the maintainer.
`security-pass.test.sh` tests the script.

Against the issue: mark every new file with `git add -N <file>`, so that `git diff main`
contains it. Then list the quality rules that the diff touches, and the topics that its files call for:

```bash
${CLAUDE_PLUGIN_ROOT}/skills/fix-issue/diff-focus.sh <dir>
```

It calls no model, refuses nothing and stops nothing. It writes `<dir>/diff-focus.md`, which both reviewers get (One
cycle, item 1). Run it again on the revised diff before the inputs of the second cycle are built. An exit code other than
`0`: go on without it, and say in the conversation and under "To weigh before merging" that the quality rules were not listed, with the
error. When the product declares technologies, its file ends with what both reviewers get of them: if it failed, run

```bash
${CLAUDE_PLUGIN_ROOT}/skills/fix-issue/technology.sh reviewers <dir>
```

and give both inputs `<dir>/technology-reviewers.md` in place of `diff-focus.md`, when it exists. `review.sh mark` refuses an input that lacks this text (exit `2`), or the
table of the measures and the line on the development server of the latest output of step 6, and says what to run. `diff-focus.test.sh` tests the script.

Then run the agreement review (`${CLAUDE_PLUGIN_ROOT}/skills/fix-issue/agreement-review.md`, read again if it is no longer in the conversation) on `git diff main` with the latest
output of step 6, the repository root replaced by `.` (One cycle, item 1), focused on
the issue's "Done when": every item addressed, each change in behaviour covered by a
test, nothing changed outside the issue's scope, and each verification obligation of step
2 met.

A review that fails or does not come back is not a clean review: stop and say so. A
`draft` decision goes on to step 8 and opens a draft pull request in step 9.

Then run `bash ${CLAUDE_PLUGIN_ROOT}/skills/fix-issue/verified-diff.sh check <latest output of step 6>`.
If it exits `0`, the work tree has not changed since that output: say so, and go on with
it, without running the suite again (the pull request's CI runs it on every push). Any
other exit: run step 6 again.
