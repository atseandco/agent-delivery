Read at step 8, and serves steps 8 and 9, of the skill `fix-issue`. In the commands, put the issue's number for `<issue>`,
and for `${CLAUDE_PLUGIN_ROOT}` the plugin's full path, as SKILL.md shows it: a command holds no variable.

## 8. Commit

Show `git diff --stat` and the commit message before committing. One commit, in the
format the root `CLAUDE.md` prescribes. The body explains the decision, not the diff:
what was wrong or missing, why this change rather than the alternative, and any
behaviour that changed as a side effect.

## 9. Push and open the pull request

Before the push, fetch `origin/main`. If the branch does not contain it (`git merge-base
--is-ancestor origin/main HEAD` fails), rebase the branch onto `origin/main`. If the rebase
completes without conflict, run step 6 again (build and tests, output shown) before pushing. If
the rebase stops on a conflict, abort it (`git rebase --abort`), push nothing, and stop for the
maintainer with the conflicting files listed. Declare this stop with reason `main-moved`
(Bounds of a run), its `<what was done>` naming the conflicting files and the commits of `main` the
branch lacks (`git log --oneline HEAD..origin/main`); the next attempt plans again from
the `Run plan:` comment.

After a rebase, and before step 6 runs again, whatever `declared` answered in step 2, since the rebase may bring the first declaration:

```bash
${CLAUDE_PLUGIN_ROOT}/skills/fix-issue/technology.sh select <dir> rebased
```

Exit `0`, or `1` (the product declares none): go on. Exit `8`: the rebase brings the change into a technology that this run was not given, and both reviews have ended, so that nobody would read what it
asks for. Push nothing, and declare the stop with reason `main-moved`, its `<what was done>` naming that technology and its root; the next attempt plans with it.
Any other exit code: push nothing, and declare the stop with reason `failure`: no review is left to read what would be given again.

Still before the push, check the protected paths that the branch changes (ADR-ORG-009 §4):

```bash
${CLAUDE_PLUGIN_ROOT}/skills/fix-issue/protected-paths.sh approved <issue> --base origin/main
```

Its exit codes are read as in step 2; at `13`, push nothing, and stop as in step 2, the commit left on the local branch.

Push the branch alone, as one command (`git push -u origin <branch>`). The plugin's run guards
fetch `origin/main` again and refuse the push of a commit that does not contain it (Guards of a
run).

When the check above printed any path, the body's first line, above the template's first heading, is
`Changes protected paths (ADR-ORG-009 §4): <paths>. Opened by #<issue>, <how>.`, with the path of
every `open:` line in backticks, separated by commas, and `<how>` the words of the `how:` line, as they
are. When it printed nothing, the body has no such line.

Every title and body below is public: write them after What is never published (`${CLAUDE_PLUGIN_ROOT}/skills/fix-issue/withheld.md`), which replaces with one sentence each
line that these rules ask for on a withheld point, a draft's findings and a disagreement included.

Then open the pull request into `main`; when the decision of step 7 was `draft`, open it
as a draft (`gh pr create --draft`), and put, right after the protected-paths line if there
is one, the line `Draft for the maintainer's arbitration (ADR-ORG-010 §5): open P1 findings
below.` followed by one line per open finding: its identifier, title, evidence, the
criterion that resolves it and, when its quote was not found, what its `evidence:` line says. Never mark
it ready for review: that is the maintainer's.
Then, after the protected-paths line and the draft's lines when they exist, and before the first heading, one line per disagreement
carried from step 2: the `pull request:` line that `review.sh settle` printed for it, without that prefix, its last words
replaced by what step 7 found on that obligation, in one sentence: the evidence, or that it is left open.
Its title is the commit subject. Its body follows `.github/pull_request_template.md`;
"Verification" states only what was run or observed in this session, and carries the
report of step 10, so that the maintainer reviews without re-running anything; "To weigh before
merging" is described below; "Review" keeps its box unticked, since it is the maintainer's to
tick once they have read the full diff; "Closing" ends with `Closes #<issue>`.

When a technology was given, "Verification" also holds, before `### Done when`, `<dir>/measure.md` as the last step 6 wrote it, and that step's line `Development server: ...`, word for
word. Check the body, in its file, before the pull request is opened:

```bash
${CLAUDE_PLUGIN_ROOT}/skills/fix-issue/technology.sh measured body <file>
```

Exit `0`: go on. Exit `9`: take both from the latest step 6. Exit `10`: the work tree is not the one measured; run step 6 again. Exit `2`: follow what it prints, and open nothing
before it passes.

"Verification" ends with `### Done when` and a table `| Done when | Evidence |`, one row per line of the issue's "Done when" that this
session proved: its number and its text, word for word on one line, a `|` written `\|`, then the evidence, in one sentence: the test's name, the file, or the
command and what it printed. Leave out a line that nothing here proves, or that only the merge or a person can show: `after-merge.sh`,
which writes the proof after the merge, says of it "not shown by this command".

"To weigh before merging" is what the maintainer reads to decide, in ten lines at most:

- the findings left unresolved and the trade-offs accepted;
- the impact: who or what behaves differently once it is merged;
- how to go back, when reverting the commit is not enough (data, a published version, a setting);
- what only the maintainer can do or observe;
- the `pull request:` line that `diff-focus.sh` printed at its last run, when it printed one, without that prefix, ended by what the
  reviewers judged, in a few words.

It repeats none of the lines on disagreements at the top of the body. Leave out a point that has nothing to say, and write `Nothing.` when none has. Details stay in
"Verification". When the product's template has no `## To weigh before merging`, write it all the
same, as `### To weigh before merging`, the last part of "Summary", or before the template's first
heading when it has no "Summary" either: a template that lacks it never stops a run.

To change a pull request's title or body afterwards, the draft's arbitration included,
use the REST API, never `gh pr edit`, which an agent's token can be refused (issue #371 of
the tooling's repository):

```bash
gh api -X PATCH "repos/{owner}/{repo}/pulls/<number>" -F body=@<file>
```

with `-f title=<title>` for the title; nothing else of the pull request changes.

In auto mode, commit, push and pull request creation run without a permission prompt;
in manual mode they still prompt (ADR-ORG-004, section 3). A prompt is answered, never
routed around: wait for the answer, never look for another way to run the command.
