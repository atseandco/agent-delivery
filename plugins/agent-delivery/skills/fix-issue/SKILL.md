---
name: fix-issue
description: Take one GitHub issue from reading to pull request - branch, change, tests, verification, agreement review with a second reviewer, commit, push, pull request. Merging stays human.
disable-model-invocation: true
---

# Fix one issue

Work on GitHub issue $ARGUMENTS, from reading it to opening its pull request.

One issue, one branch, one pull request. Anything you find that the issue does not
list is a separate issue: report it, do not fix it here.

Each snippet, here and in the files below, that runs one of the plugin's scripts is one complete command: the script's
full path, no variable, no `cd`, no operator. Run it from the repository root as it is written, on
one line, alone in its Bash call; only fill in each `<...>`, and keep or leave out each `[...]`.
Never put the path in a variable, chain two commands, pipe or redirect: during a review the run
guards refuse all of it (Guards of a run). For the same reason, a text given as an argument
holds no double quote, backtick, `;`, `&`, `|`, `<`, `>` or `$(`.

## The steps

Their files are in `${CLAUDE_PLUGIN_ROOT}/skills/fix-issue/`. Read a step's file, whole, before you begin the step, and not earlier; after a compaction, of which this file alone
comes back, read it again, with `agreement-review.md` when a review is under way, and the ledger. What `technology.sh give` gave in step 2 comes back by itself, or a message says how to get it back; if neither is there, read `<dir>/technology-<name>.md`. Do nothing else first. Take the steps in order: none is left out but as its file says.

| Step | What it does | Its file |
| --- | --- | --- |
| 1 | Check the profile and the required files, read the issue, count the attempts | `steps/1-read.md` |
| 2 | Plan, check the protected paths, agreement review of the plan, post it | `steps/2-plan.md` |
| 3 | Create the branch | `steps/3-change.md` |
| 4 | Change only what the issue lists | `steps/3-change.md` |
| 5 | Cover the change with tests, the test first | `steps/3-change.md` |
| 6 | Verify | `steps/3-change.md` |
| 7 | `/code-review`, the security pass, agreement review of the diff | `steps/7-review.md` |
| 8 | One commit | `steps/8-deliver.md` |
| 9 | Rebase, push, open the pull request | `steps/8-deliver.md` |
| 10 | Note the open pull request, report, end. Wait for no check. Do not merge | `steps/10-report.md` |

Read at their moment, all in full:

- `${CLAUDE_PLUGIN_ROOT}/skills/fix-issue/agreement-review.md`: before a review, in steps 2 and 7; `${CLAUDE_PLUGIN_ROOT}/skills/fix-issue/agreement-exits.md`: at an exit code other than `0` in one; `${CLAUDE_PLUGIN_ROOT}/skills/fix-issue/agreement-settle.md`: when its decision is `settle`.
- `${CLAUDE_PLUGIN_ROOT}/skills/fix-issue/withheld.md`: as soon as a point is to be withheld, and before the first public text.
- `${CLAUDE_PLUGIN_ROOT}/skills/fix-issue/stops.md`: before a stop is declared.

## Scratch directory

Once per run, use a scratch directory outside the repository: the session's scratchpad
if one is given, otherwise `mktemp -d`. Name it in the conversation. Every input,
output and record of the review lives there; `review.sh` refuses a path inside the
repository.

## What enters the conversation

All of it is sent again with every request, until the run ends.

- The output of a build, a test, a linter or any command that may print more than 100 lines goes to a file of the scratch directory:
  `<command> > <dir>/<name>.log 2>&1; echo "exit $?"`. The conversation gets the exit code, the counts and each failure, taken from the file. Nothing is lost: the reviewers still get all of it.
- Of a file, read the lines that you need, found with a search. Do not print several files in one command, nor again what is there already.
- Calls that do not depend on each other go in one message.

## What is never published

A weakness that `main` holds already, or that the change leaves open, appears in no issue, pull request, commit, branch name, `Run
plan:` comment, declared stop, or test output that the CI prints. This holds for every finding of steps 2 and 7, whoever made it:
the `reviewer` subagent, Codex, `/code-review`, the security pass, or you. One that the change introduced and that you fixed before
any push may be named. You classify each finding; in doubt, withhold it.

Then follow `${CLAUDE_PLUGIN_ROOT}/skills/fix-issue/withheld.md`. Before the run ends, however it ends, it gives the maintainer each point withheld.

## Bounds of a run

A run is bounded by attempts per issue, by its duration and by the time of each call to the second reviewer. Never change a bound, nor any hook, to
get past one. At a refusal that begins "Run bound reached: duration", run only the command that it gives, report the same in the conversation and stop.
Every stop before the pull request is opened, whatever its cause, is declared on the issue, once `stops.md` is read:

```bash
${CLAUDE_PLUGIN_ROOT}/skills/fix-issue/declare-stop.sh $ARGUMENTS <reason> <value> <limit> "<what was done>"
```

## Guards of a run

The plugin's hooks (`${CLAUDE_PLUGIN_ROOT}/hooks/run-guards.sh`) refuse, with a reason that
begins "Run guard:", what a run must not do:

- an edit of a file in the work tree while a reviewer runs (the `reviewer` subagent, the security pass or
  `review.sh codex`), and, meanwhile, any Bash command but the declared stop, `review.sh`, `withheld.sh` and a
  few read-only commands. Wait for the review to end: the refusal ends with it;
- a push of a commit that does not contain `origin/main`, which the guard fetches itself just
  before; rebase as step 9 says;
- a bypass of Git hooks: `--no-verify`, `git commit -n`, a `core.hooksPath` override, a
  `GIT_CONFIG_*` variable, a change under `.git/`. Fix what a hook reports instead;
- once a point is withheld, a commit message, a push or a `gh` command that writes, when it holds the point or when its text cannot be read:
  give the text in a file, and run the command alone (What is never published).

What a guard cannot read with certainty, it refuses: run the command alone, plainly, with no
alias, wrapper, substitution or shell given a string. A message (`git commit -m`, `gh pr create
--body`) given as `"$(cat <<'EOF' ... EOF)"`, its delimiter quoted, is plain text to the guards;
any other substitution in it is not. When a refusal's reason says that the refused text may be a
message, it is a retry, not a stop: write the message to a file in the scratch directory and run
the same command with the file (`git commit -F <file>`, `gh pr create --body-file <file>`).
Never look for another way to run a refused command, nor change a hook or a lock to get past one;
if any other refusal is wrong, stop and say so.

## Agreement review (steps 2 and 7)

A step that needs approval advances without the maintainer on the decision of the agreement rule, within two cycles, by two reviewers: the
subagent `agent-delivery:reviewer` and Codex, run only through `review.sh codex`. Its text is in `agreement-review.md`, above.
