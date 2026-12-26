---
name: design-bp
description: Turn a feature described in an issue into the two business documents of a Business Process, process.md and acceptance.md, then its software contract, contract.md - a split into processes decided by two models, two independent explorations, one short series of questions to the maintainer, the documents, their check and review, one pull request; then the technical choices, the contract, its check and review, one pull request.
argument-hint: <issue number>
disable-model-invocation: true
---

# Design a Business Process

Design the Business Process of issue #$ARGUMENTS.

The maintainer gives a feature, answers one or two short series of questions, then reads and merges one
pull request. You never guess a business rule: each comes from an active source or from one of their
answers, except a small choice proposed under a number (step 3), which they can change and which their merge
validates. You never answer for them, never approve for them, and never merge.

- A run can stop anywhere, and the next one resumes: what counts is on GitHub and in the repository.
  Never rely on an earlier conversation, nor on a directory an earlier run left.
- It is not an attempt: declare no stop. If a hook refuses a call with "Run bound reached: duration", do
  not run the command it gives: say where the design stands, and end there.
- Its model calls are bounded, and the script counts them. Split: three calls to each model.
  Explore: two explorations. Each may repeat a refused output once. Write: two review cycles, each one call to each reviewer, plus one repeat of a refused output. Revise: one cycle.
- Start no other skill. Codex runs only through the commands below.

Each snippet, here and in the files below, that runs one of the plugin's scripts is one complete command: the script's full
path, no variable, no `cd`, no operator. Run it from the repository root as it is written, on one line,
alone in its Bash call; only fill in each `<...>`, and keep or leave out each `[...]`. Never put the path
in a variable, chain two commands, pipe or redirect: the run guards refuse what they cannot read.

`<dir>` is this run's directory, outside the repository: a new directory in the session's scratchpad if
one is given, otherwise under `mktemp -d`. Name it in the conversation. Write the files you author (the brief, the JSON
files, the trace) in a second new directory, never in `<dir>` nor in one that another run may share. `bp.sh`'s header gives every command, exit code and the form of each JSON
file, and `check.sh`'s what is checked and the form of the trace: read both headers before you write one.

## The steps

The mode gives the step to begin with. The files are in `${CLAUDE_PLUGIN_ROOT}/skills/design-bp/`. Read a step's file, whole, before you begin the step, and not earlier; after a compaction, of
which this file alone comes back, read it again.

| Step | What it does | Its file |
| --- | --- | --- |
| 1 | The mode | below |
| 2 | Triage, foundations, split, issues, brief, two explorations | `steps/explore.md` |
| 2, and any later step | Whether what the product has is enough to carry the feature | `steps/foundations.md` |
| 3 | The decision file, a second series, the question left | `steps/decide.md` |
| 4 | The documents, their check and their review, and what to leave on GitHub when a run ends | `steps/write.md` |
| 5, 6 | The pull request; what the maintainer asks on it | `steps/deliver.md` |

- A weakness of today's product that nobody has published is withheld from every public text: `${CLAUDE_PLUGIN_ROOT}/skills/fix-issue/withheld.md`. In doubt, withhold it.
- The output of a command that may print more than 100 lines goes to a file of your second directory; the conversation gets the exit code, the counts and
  each failure. Of a file, read the lines that you need, unless the step says whole. All that enters the conversation is sent again with every request.
- Whenever you end once a document is begun, what stands is committed and pushed first, as the end of `steps/write.md` says.

## 1. The mode

```bash
${CLAUDE_PLUGIN_ROOT}/skills/design-bp/bp.sh mode $ARGUMENTS <dir>
```

A script computes it; do only what it says. Exit `3`: the profile lacks something: name it and end. Any other failure: say what it printed and end.

- `explore`: step 2, `steps/explore.md`. Its `split:` lines say whether the feature is split already. `split: none yet` or `to make`: from the
  triage, unless the issue asks for the contract of a process validated already: `software-contract.md` says what to do. A recorded split where this issue is `this issue`: go to "The issues, and the next process", which also resumes it. An issue that
  is a process of another one's split: go to "The foundations", then "Brief of the exploration".
  When a `split:` line says that the maintainer contests the split that this issue comes from, and that nothing is designed here:
  give the comment's URL, name the issue that was split, on which the next run is to be started, and end.
  When it says that the last split does not name this issue, and that nothing is designed here: give the record's URL, name the issue that was
  split, on which `issues` is run again, or say that this one is dropped, and that only the maintainer closes it. End.
- `waiting`: name each missing foundation (`foundation:`) with what it waits for: its issue closed, or a comment `Foundations: <their own words>` of the maintainer, which no other comment replaces. Name each unanswered question, and each proposed choice refused or questioned, with its URL and the reason printed, or the pull request that waits to be
  read. End.
- `write`: step 4, `steps/write.md`. When it prints `open:`, a question left by an earlier run is still unanswered: give that question
  and its URL, say that one comment of the maintainer on the issue, in their own words, settles it or cuts the scope, and end. Write
  nothing and start no review. When it says that a pull request was closed without merge, read why first, and say it.
- `revise`: step 6, `steps/deliver.md`, then `steps/write.md` for its check and its review.
- `done`: both documents are validated. When a line `contract:` follows, read `${CLAUDE_PLUGIN_ROOT}/skills/design-bp/software-contract.md` whole, and go on
  there, in this same run: it takes the place of steps 2 to 6.

In any mode, a line `foundations: to look at again` says that what was missing is settled: do `steps/foundations.md` first, with the maintainer's words, then the
mode's own step. And when a foundation turns out to be missing, whatever the step, go to `steps/foundations.md`: never design it, never work around it.

`<dir>/decisions.md` holds what was posted and what was answered, as the script read it.
