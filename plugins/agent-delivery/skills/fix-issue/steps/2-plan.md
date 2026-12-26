Read at step 2 of the skill `fix-issue`. In the commands, put the issue's number for `<issue>`,
and for `${CLAUDE_PLUGIN_ROOT}` the plugin's full path, as SKILL.md shows it: a command holds no variable.

## 2. Plan the change, unless it is trivial

First read the plan an earlier attempt left on the issue (issue #398):

```bash
${CLAUDE_PLUGIN_ROOT}/skills/fix-issue/run-plan.sh latest <issue>
```

Exit `0`: plan from that comment. Start from its plan, revise it for each blocking finding
its ledger leaves open and for each direction of the maintainer in the issue body, and say
in the conversation which comment it came from and what changed. Exit `1`: there is none.
Exit `2`: the comments could not be read; stop and say so.

Then read the checks of the designs the issue implements, into the scratch directory `<dir>`
(SKILL.md; a design comes from the skill
`/agent-delivery:design`):

```bash
${CLAUDE_PLUGIN_ROOT}/skills/fix-issue/design-checks.sh <issue> --out <dir>/design-checks.json
```

An issue names a design record and the checks it implements on a line of its body, one line
per record, exactly:

```
Implements design: <record>, checks <V1, V2 ...>
```

`<record>` is the URL of the record's first comment on an issue of this repository, not of its
details, or the path of a tracked file of the work tree that holds the record; for example
`Implements design: docs/decisions/limits.md, checks V1, V3`. Exit `1`: there is no such line;
go on without anything of what follows about designs. Exit `0`: these checks are obligations
of this step; the plan says how each is met, and every `review.sh obligations`
command ends with `--design <dir>/design-checks.json`. Exit `3` (a malformed line, an author who is neither the
maintainer nor the agent, a record or a check that is not there) or `2`: declare the stop with
reason `failure`, with the line printed, and stop for the maintainer. Never copy a check by hand.
`design-checks.test.sh` tests the script.

If the diff can be described in one sentence, skip the rest of this step and say so, after two things. List
and check the files it changes, as below: these files are checked all the same. And with design checks, write the obligations:

```bash
${CLAUDE_PLUGIN_ROOT}/skills/fix-issue/review.sh obligations --design <dir>/design-checks.json --out <dir>/obligations.json
```

Otherwise - the approach is uncertain, the change spans several files, or the code is
unfamiliar - write a short plan in the conversation, never in a repository file: the
files to touch, the order of work, the tests, and the decisions in the decisions index
(`${CLAUDE_PLUGIN_ROOT}/skills/fix-issue/profile.sh get decisions_index`) that bear on the change.
A change that needs to loosen a quality rule (a severity lowered, a warning ignored, a test skipped or deleted)
says so in the plan, with why the code cannot avoid it, so that this step judges it first.

The plan lists every file that it changes, adds, renames or deletes. Write the same list to `<dir>/plan-files.txt`, one path a line, complete
from the root, both paths of a rename, and nothing else on the line. Before the inputs of the review are built, and again each time a revision
adds a file, check that the maintainer has approved each protected path among them (ADR-ORG-009 §4):

```bash
${CLAUDE_PLUGIN_ROOT}/skills/fix-issue/protected-paths.sh approved <issue> --file <dir>/plan-files.txt
```

- Exit `0`: none is protected, and it prints nothing, or all are open, each with the URL of what opens it. Go on.
- Exit `13`: it names each path that is not open. Call no reviewer. When the plan can do without that file, as the issue allows, revise it and
  check again. Otherwise the run stops here:
  1. post the plan, its files included, with `${CLAUDE_PLUGIN_ROOT}/skills/fix-issue/run-plan.sh post <issue> stop <file>`, whose file is described below;
     a section that has nothing yet says `none`, and a change of one sentence gives that sentence and its files as its plan;
  2. declare the stop:

     ```bash
     ${CLAUDE_PLUGIN_ROOT}/skills/fix-issue/declare-stop.sh <issue> decision - - "<step reached, branch and commits if any, Run plan comment>, protected paths not approved: <paths>. Once the maintainer has posted the approval, the same session can go on from the check if asked to, until its duration bound, or a new run begins from the posted plan"
     ```

  3. print in the conversation the comment to post, as the script gave it, and say the same two ways to go on. Then end. When a text is refused
     because a path is a withheld point (exit `15`), name that path in the conversation alone.
- Exit `2`: the check was not made, and nothing is approved. Correct a list that it refuses, and run it again; for anything else, declare the
  stop with reason `failure`.

Never post an approval, edit a comment or the issue's body to obtain one, nor ask another session to. When the maintainer asks this session to go
on, run the same check again, never on their word alone: at exit `0`, go on from there, in the same step. A run whose step 2 has no review posts its plan
again first, with `continue`. `protected-paths.test.sh` tests the script.

Then run the agreement review (`${CLAUDE_PLUGIN_ROOT}/skills/fix-issue/agreement-review.md`, read whole now) on the plan, against the issue and the decisions
index. The plan reaches the reviewers through a scratch file outside the repository.
Create the branch only when the review's decision is `continue`, given by `decide` or, after
its `settle`, by `review.sh settle` (An earlier P1 left open at the plan review);
otherwise stop for the maintainer.

Before creating the branch or stopping, whatever the decision, post the plan on the issue,
so that a later attempt starts from it. Write to the scratch directory a file with three
sections, each heading on its own line: `## Plan` (the plan as last given to the
reviewers), `## Obligations` (the
content of `<dir>/obligations.json`, or `none`) and `## Ledger` (the step's ledger, The ledger).
When a disagreement is held, a fourth one, `## Question` (An earlier P1 left open at the plan review).
Then:

```bash
${CLAUDE_PLUGIN_ROOT}/skills/fix-issue/run-plan.sh post <issue> <continue|stop> <file>
```

Before you write it, classify what the reviewers found (What is never published): the comment is public.

Exit `3` or `9` (`review.sh scan` refused the file): rebuild it without the value, or with
the repository root replaced by `.`, and post once more. Exit `15`: it holds a withheld point; take it out, and post
once more. Refused again, or exit `2`: say
so in the conversation and in the declared stop if there is one; that alone does not stop
the run. `run-plan.test.sh` tests the script.

Keep the plan's verification obligations (`<dir>/obligations.json`, Deciding), the design's checks
included: step 7 checks each of them.
