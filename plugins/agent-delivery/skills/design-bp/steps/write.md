Read at step 4 of the skill `design-bp`: the mode is `write`. It is read for `revise` too, whose review is this one. In the commands, put the issue's number for `<issue>`,
and for `${CLAUDE_PLUGIN_ROOT}` the plugin's full path, as SKILL.md shows it: a command holds no variable.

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
- A rule may rest on a proposed choice, `P<n>`, in the maintainer's words when they changed it.
- Every scenario has a Given, a When and a Then that somebody can observe. Refusals and misuse have their own
  scenarios: the Then of a misuse says what is refused, and what stays unchanged. A misuse that brings no behaviour which another
  scenario does not already show is out, in the trace, with that scenario as its reason.
- A rule without a source, an answer, a proposed choice or the maintainer's own words is not written: it is a question.

Write the trace, `trace.json`, with the documents and not after them: each rule with its source, each answer with what carries
it, each situation with its scenarios or why it is out, and in `scenarios`, for each scenario, a few words on the behaviour or the risk that no
other one covers.

Before the first review, go through the scenarios once. The same outcome with other inputs is one scenario with its cases. What
another process already guarantees is cited. A detail of implementation is left to the contract. What is out of the scope goes.
Refusals, misuse and security keep theirs. Then check both:

```bash
${CLAUDE_PLUGIN_ROOT}/skills/design-bp/check.sh <dir> <trace.json>
```

Exit `8` names each defect with its line. Correct the documents or the trace, never the meaning of an answer, and run it again
until it is clean. If it refuses something you believe right, say which check and why, and end: do not write around it.

### Review

Apply "Agreement review", `${CLAUDE_PLUGIN_ROOT}/skills/fix-issue/agreement-review.md`, read whole (One cycle, items 2
to 4, The ledger, and Deciding), with these differences and no other:

- `<step>` is `documents`, the decision is that of `decide diff`, and there is no obligation.
- This command replaces item 1: it writes, for both reviewers, the input, its identifiers and its read markers.

  ```bash
  ${CLAUDE_PLUGIN_ROOT}/skills/design-bp/bp.sh review <issue> <dir> 1
  ```

- Record what Claude Code reports for the reviewer subagent, as for an explorer, once both reviewers have ended: the
  guards refuse this command while one runs. Run it once for each call, with `--refused` for one that was asked for once more:

  ```bash
  ${CLAUDE_PLUGIN_ROOT}/skills/design-bp/bp.sh ran <dir> <cycle> [--refused] [--model <id>] [--tokens <n>] [--seconds <n>]
  ```

- No stop is declared. Where that section stops for the maintainer, say where the design stands and end.
- `revise`: change the documents and the trace, run `check.sh` again, and write `changes.md` with, under a heading
  `### <identifier>` for each blocking finding of either reviewer, what you changed. Then the second and last cycle:

  ```bash
  ${CLAUDE_PLUGIN_ROOT}/skills/design-bp/bp.sh review <issue> <dir> 2 <claude.json|invalid> <codex.json|invalid> <changes.md>
  ```

- A finding that needs a business answer, escalated or not, is a question to the maintainer, never your choice. Correct
  first the other blocking findings, those that need no answer, and run `check.sh` again. Leave the work on GitHub (below), then ask with a
  second series (step 3), `opened_by` "review", and end. When both series are used, post the question left (step 3), and end.
- After a `continue`, a change to a document is reviewed by nobody: make none.

### Whenever you end before the pull request

The next run sees only GitHub and the repository. Once a document is begun and the paths are approved, commit what
stands and push it with `--unfinished` (step 5), whatever the reason you end for, a refusal of `check.sh` included. In the
conversation, name each blocking finding still open: the next run reviews the documents again.
