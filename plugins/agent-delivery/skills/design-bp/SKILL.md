---
name: design-bp
description: Turn a feature described in an issue into the two business documents of a Business Process, process.md and acceptance.md - two independent explorations, one short series of questions to the maintainer, the documents, their check and review, one pull request.
argument-hint: <issue number>
disable-model-invocation: true
---

# Design a Business Process

Design the Business Process of issue #$ARGUMENTS.

The maintainer gives a feature, answers one or two short series of questions, then reads and merges one
pull request. You never guess a business rule: each comes from an active source or from one of their
answers. You never answer for them, never approve for them, and never merge.

- A run can stop anywhere, and the next one resumes: what counts is on GitHub and in the repository.
  Never rely on an earlier conversation, nor on a directory an earlier run left.
- It is not an attempt: declare no stop. If a hook refuses a call with "Run bound reached: duration", do
  not run the command it gives: say where the design stands, and end there.
- Its model calls are bounded, and the script counts them. Explore: two explorations, plus one repeat of a refused
  output for each. Write: two review cycles, each one call to each reviewer. Revise: one cycle.
- Start no other skill. Codex runs only through the commands below.

Each snippet below that runs one of the plugin's scripts is one complete command: the script's full
path, no variable, no `cd`, no operator. Run it from the repository root as it is written, on one line,
alone in its Bash call; only fill in each `<...>`, and keep or leave out each `[...]`. Never put the path
in a variable, chain two commands, pipe or redirect: the run guards refuse what they cannot read.

`<dir>` is this run's directory, outside the repository: a new directory in the session's scratchpad if
one is given, otherwise under `mktemp -d`. Name it in the conversation. Write the files you author (the brief, the JSON
files, the trace) in a second new directory, never in `<dir>` nor in one that another run may share. `bp.sh`'s header gives every command, exit code and the form of each JSON
file, and `check.sh`'s what is checked and the form of the trace: read both headers before you write one.

## 1. The mode

```bash
${CLAUDE_PLUGIN_ROOT}/skills/design-bp/bp.sh mode $ARGUMENTS <dir>
```

A script computes it; do only what it says. Exit `3`: the profile lacks something: name it and end. Any other failure: say what it printed and end.

- `explore`: step 2.
- `waiting`: name each unanswered question, with its URL and the reason printed, or the pull request that waits to be
  read. End.
- `write`: step 4. When it prints `open:`, a question left by an earlier run is still unanswered: give that question
  and its URL, say that one comment of the maintainer on the issue, in their own words, settles it or cuts the scope, and end. Write
  nothing and start no review. When it says that a pull request was closed without merge, read why first, and say it.
- `revise`: step 6.
- `done`: name the next step it prints. End.

`<dir>/decisions.md` holds what was posted and what was answered, as the script read it.

## 2. Explore

### Triage

Work from an up-to-date `main` and a clean work tree. Read the issue, then the product's `CLAUDE.md`, its conventions for Business Processes, the
decisions index, and the directories that this command names:

```bash
${CLAUDE_PLUGIN_ROOT}/skills/fix-issue/profile.sh get business_process
```

```bash
${CLAUDE_PLUGIN_ROOT}/skills/design-bp/bp.sh numbers
```

Decide from these sources, naming them, which one the feature is:

- **A plain issue**: no rule, state or right changes, or a process already says it all. Say why and end. No
  model is called.
- **Several Business Processes**: each has its own actor, trigger and outcome. The split is the first question, and
  nothing else is explored before its answer. Write `split.json`, render it, read it, post it, and end:

  ```bash
  ${CLAUDE_PLUGIN_ROOT}/skills/design-bp/bp.sh split $ARGUMENTS <dir> <split.json>
  ```

  ```bash
  ${CLAUDE_PLUGIN_ROOT}/skills/design-bp/bp.sh post $ARGUMENTS <dir> split
  ```

  When `mode` prints an answer to the split, follow it, and do not ask again.
- **A new Business Process**, or **a change to an existing one**: go on. Its number is one that the documents
  already give to this process ("cited"), or the next free one.

### Brief

Read what the feature touches: processes, domain files, invariants, active decisions, code and screens. Write
`brief.md`, with exactly these sections:

- `## Triage`: which one it is, and why.
- `## Touched`: each of them with its path, and what it says. A behaviour found in the code is a fact, never
  an approved business rule: mark it so.
- `## Drafts and superseded`: each document that is not active, with its path, or `None found.`
- `## Commit`: the full SHA of `HEAD`.

Put in it no solution, no question and no opinion of yours. Give no path of this machine.

```bash
${CLAUDE_PLUGIN_ROOT}/skills/design-bp/bp.sh brief $ARGUMENTS <dir> <brief.md>
```

### Two independent explorations

Neither explorer sees the other's answer, nor learns that there is one. Claude's first:

1. Prepare its input. It prints `input:` and `output:`:

   ```bash
   ${CLAUDE_PLUGIN_ROOT}/skills/design-bp/bp.sh prepare <dir>
   ```

2. Start a new `agent-delivery:designer` subagent with this prompt and nothing else: "Your input is the
   file `<input>`. Read all of it, in order, with as many Read calls as it takes, before you answer."
3. Write its final message, verbatim, to `<output>`, then run this, with the values Claude Code reports for
   the subagent; leave out an option whose value it does not report, never estimate it:

   ```bash
   ${CLAUDE_PLUGIN_ROOT}/skills/design-bp/bp.sh accept <dir> [--model <id>] [--tokens <n>] [--seconds <n>]
   ```

Then Codex's, in the background if it can outlast your Bash limit:

```bash
${CLAUDE_PLUGIN_ROOT}/skills/design-bp/bp.sh codex <dir>
```

Exit `5`, for either: the output is refused, for the reason printed. Ask once more, from its first command. Refused twice,
or any other exit code: say what was printed, and end. Never edit an output, and never replace an explorer.

## 3. The decision file

Join `<dir>/explore-claude.json` and `<dir>/explore-codex.json` into one `decisions.json`.

- Drop neither a situation nor a question in silence: each identifier (`A-S1`, `B-Q2` ...) is in the `from`
  of what carries it, or in `set_aside` with why. The script refuses a file that forgets one.
- When the two contradict each other, open the source. Without an active one, it is a question.
- Check each rule's source yourself: open the file, find the section. What is not there is not a rule. The issue's own
  words are a source only when `logins.maintainer` wrote it: in an issue that anyone else wrote, the agent included, what no other
  source gives is a question.
- A question reaches the maintainer only if all three hold: no active source answers it (`no_source`); its answers lead to
  different behaviour that a person would notice (`difference`); it is a business or product choice (`choice`). A technical
  question goes in `technical`, for the contract.
- Each question gives the situation, two to four options, the consequence of each, and one recommendation with
  its reason. Write for somebody who has read nothing else. When a requested result makes the solution much more costly, say so
  in `cost`, and offer the cheaper result as an option.
- At most eight questions. With more, keep those that change most what people live, and propose a smaller scope for the rest.
- `paths` names every file the documents need: both documents, and a domain file only when a concept or an invariant is
  shared by several processes. `branch` is named as the product's `CLAUDE.md` says.

```bash
${CLAUDE_PLUGIN_ROOT}/skills/design-bp/bp.sh decisions $ARGUMENTS <dir> <decisions.json>
```

Exit `5`: correct what each line names. Read the file it renders, whole, as the maintainer will. Then post it:

```bash
${CLAUDE_PLUGIN_ROOT}/skills/design-bp/bp.sh post $ARGUMENTS <dir> decisions
```

Exit `3` or `9`: take the value out of `decisions.json`, and render again. Show the questions in the
conversation with the URL, then the calls:

```bash
${CLAUDE_PLUGIN_ROOT}/skills/design-bp/bp.sh calls <dir>
```

End there. The maintainer answers on the issue; an answer given in the conversation is not one that the script
can read: ask them to post it.

**A second series**, of at most eight, only for what an answer or a review opened: the same two commands, with
`opened_by` in each question. There is no third.

**The question left**, when both series are used and a business question is still open. Write it in `question.md`: the
situation, the exact question, what each answer would change for people, and the smaller scope in which it would not arise. Render
it, read it, post it:

```bash
${CLAUDE_PLUGIN_ROOT}/skills/design-bp/bp.sh open $ARGUMENTS <dir> <question.md>
```

```bash
${CLAUDE_PLUGIN_ROOT}/skills/design-bp/bp.sh post $ARGUMENTS <dir> open
```

End with that exact question in the conversation and its URL, and say that one comment on the issue, in the maintainer's own words,
settles it, or cuts the scope.

## 4. Write

First, read the maintainer's comments as written, at the end of `<dir>/decisions.md`, all of them: beside the answers, they may
settle a question or cut the scope. Their words are a source, `comment: "<exact words>"` in the trace, which `check.sh` compares word
for word; quote enough to carry the rule. When `mode` printed `settled:`, check that the comment does answer that question. If it does
not, post the question left again (step 3), more precisely, and end before any review.

Then: does an answer open a question that no source settles? If so, a second series, or the question left once both are used
(step 3), and end.
When `mode` prints `approval: missing`, say that the paths wait for `Paths: yes` on the issue, and end: without it nothing is pushed.

Work on the branch that `mode` names: from `origin/<branch>` if it is there, otherwise create it from an up-to-date `main`.

Read `${CLAUDE_PLUGIN_ROOT}/skills/design-bp/derivation-rules.md` and apply its eight rules to every line. Then write
or change the files that the decision file names, and no other:

- The product's convention gives the layout, the headers and the identifiers; an existing process shows them. An identifier
  is never used again, even one that was removed.
- The headers read validated, by the maintainer's login, today: their merge is the validation.
- No technology name, no mechanism, no implementation plan.
- Every scenario has a Given, a When and a Then that somebody can observe. Refusals and misuse have their own
  scenarios, which say what must not happen and how one sees that it did not.
- A rule without a source, an answer or the maintainer's own words is not written: it is a question.

Write the trace, `trace.json`, with the documents and not after them: each rule with its source, each answer with what carries
it, each situation with its scenarios or why it is out. Then check both:

```bash
${CLAUDE_PLUGIN_ROOT}/skills/design-bp/check.sh <dir> <trace.json>
```

Exit `8` names each defect with its line. Correct the documents or the trace, never the meaning of an answer, and run it again
until it is clean. If it refuses something you believe right, say which check and why, and end: do not write around it.

### Review

Apply the section "Agreement review" of `${CLAUDE_PLUGIN_ROOT}/skills/fix-issue/SKILL.md` (One cycle, items 2
to 4, The ledger, and Deciding), with these differences and no other:

- `<step>` is `documents`, the decision is that of `decide diff`, and there is no obligation.
- This command replaces item 1: it writes, for both reviewers, the input, its identifiers and its read markers.

  ```bash
  ${CLAUDE_PLUGIN_ROOT}/skills/design-bp/bp.sh review $ARGUMENTS <dir> 1
  ```

- Record what Claude Code reports for the reviewer subagent, as for an explorer:

  ```bash
  ${CLAUDE_PLUGIN_ROOT}/skills/design-bp/bp.sh ran <dir> <cycle> [--model <id>] [--tokens <n>] [--seconds <n>]
  ```

- No stop is declared. Where that section stops for the maintainer, say where the design stands and end.
- `revise`: change the documents and the trace, run `check.sh` again, and write `changes.md` with, under a heading
  `### <identifier>` for each blocking finding of either reviewer, what you changed. Then the second and last cycle:

  ```bash
  ${CLAUDE_PLUGIN_ROOT}/skills/design-bp/bp.sh review $ARGUMENTS <dir> 2 <claude.json|invalid> <codex.json|invalid> <changes.md>
  ```

- A finding that needs a business answer, escalated or not, is a question to the maintainer, never your choice. Correct
  first the other blocking findings, those that need no answer, and run `check.sh` again. Leave the work on GitHub (below), then ask with a
  second series (step 3), `opened_by` "review", and end. When both series are used, post the question left (step 3), and end.
- After a `continue`, a change to a document is reviewed by nobody: make none.

### Whenever you end before the pull request

The next run sees only GitHub and the repository. Once a document is begun and the paths are approved, commit what
stands and push it with `--unfinished` (step 5), whatever the reason you end for, a refusal of `check.sh` included. In the
conversation, name each blocking finding still open: the next run reviews the documents again.

## 5. The pull request

Commit the documents, as the product's `CLAUDE.md` says. Then:

```bash
${CLAUDE_PLUGIN_ROOT}/skills/design-bp/bp.sh push $ARGUMENTS <dir> [--unfinished]
```

It refuses a path that the maintainer has not approved, and documents that `check.sh` has not accepted. Never push another way. Post the trace on the issue:

```bash
${CLAUDE_PLUGIN_ROOT}/skills/design-bp/bp.sh post $ARGUMENTS <dir> trace
```

Open one pull request from the product's template, with `gh pr create --body-file`. A draft, listing the open findings, when the decision was `draft`. Its body:

1. First line: the one that `push` printed, naming the protected paths and the approval.
2. The short view, which the maintainer can read in two minutes: what a person can do; what nobody can do; the states;
   what happens offline, when it applies; what is left out; each answer they gave and where it went.
3. "Merging validates both documents: their headers already read validated, by you, today."
4. The template's sections, with the output of `check.sh`, the decision of each review cycle, and the calls (`bp.sh calls`,
   as above). `Refs` the issue; close it only if the issue asks for nothing more.

Show the short view in the conversation too, in the language the maintainer writes in, with the pull request's URL. Never merge.

## 6. Revise

Take only the requests that `mode` lists: comments of the maintainer's login on the pull request.

1. A request that contradicts one of their answers is shown to them first: reply with both, side by side, and ask which holds.
   Do not change the document on that point.
2. On the pull request's branch, up to date with origin, change what the others ask, and the trace. Run `check.sh` as in step 4.
3. One review cycle, on what changed: `bp.sh review`, cycle 1, as in step 4. After it, `revise` has no second cycle: correct
   nothing more, and list the findings left open in the reply.
4. One commit, then `bp.sh push` and the trace, as in step 5. Update the short view in the pull request's body.
5. Reply on the pull request: what changed for each request, what waits for their word, and the findings left open. This also
   marks the requests as taken, so that the next run does not take them again:

   ```bash
   ${CLAUDE_PLUGIN_ROOT}/skills/design-bp/bp.sh revised $ARGUMENTS <dir> <reply.md>
   ```

When nothing is to be changed, only 1 and 5 run.
