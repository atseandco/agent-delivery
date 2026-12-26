# The software contract

The run comes here from `done`, step 1 of the skill: the two documents of a process are validated on `main`, and its software
contract, `contract.md`, comes next. What the skill says of a run holds here: its directory, its commands, what is never published.
In the commands below, put the issue's number for `<issue>`, and for `${CLAUDE_PLUGIN_ROOT}` the full path that the skill's own
commands show: a command holds no variable.

- The business documents are not changed here, not by a word. A contract that cannot meet a scenario, or two documents that contradict
  each other, are reported on the issue (step 3), and the run ends.
- A choice of technique is never put to the maintainer. ADR-ORG-017 section 6 says what is theirs: a business or product rule, two
  active decisions that contradict each other, an irreversible or serious security consequence, spending, a protected path.
- A contract that exists is changed: never write it anew. Issues cite its sections by number, and code rests on it.
- Its model calls are bounded, and the scripts count them: one design of six calls at most, only for structural choices; two review
  cycles, or one in `revise`; one repeat of each refused output.
- `contract.sh`'s header gives the states and the form of the request, `check-contract.sh`'s what is checked and the form of the trace: read
  both before you write one.

## 1. The state

`mode` prints it on the line `contract:`, with what it rests on.

- `write`: step 2 when it prints `request: none`; otherwise step 4, from the branch it names if that is on origin. When it says that a pull
  request was closed without merge, read why first, and say it.
- `waiting`: name each missing foundation, each unanswered question, each file not approved, the report not settled or the pull request that waits to be read, with
  its URL. End.
- `revise`: step 6.
- `validated`: name the next step it prints. End.

When `mode` prints `explore` and the issue asks for the contract of a process that `main` holds validated already, come here too, and name that
process in the request (`bp`).

## 2. What it decides

Work from an up-to-date `main` and a clean work tree. Read, whole: both documents; the invariants and the decisions they apply; the section of the
product's issues convention that says what a contract holds; its `CLAUDE.md` and the conventions that this leads to; the existing contracts, for their
shape; the code that this process touches, and the contract itself when it exists.

`mode` lists the technical questions, `T1`, `T2` ... Add in `raised` those that the documents raise and that the list does not hold: go through each
scenario and each invariant, and ask what guarantees it in production, what happens on a failure, a repetition, a lost answer and a race, and who may
do and read it. Settle each question once:

- `decision`: an active decision or convention says it. Open it before you cite it.
- `code`: what `main` holds already does it. Open the file.
- `choice`: an ordinary one, yours, which the review judges. `why_ordinary` says why it is not structural.
- `structural`: it shapes the process, the contract or a decision record, or several issues will reuse it (ADR-ORG-017 section 1). The two models
  design it first, below. In doubt, it is structural.
- `maintainer`: theirs alone, by the list at the top. One question, with its situation, two to four options, the consequence of each and a
  recommendation. Look first in the decisions and in the documents.
- `open`: a point that the contract names, and can live with. When it cannot, it is a report (step 3).

**The design**, only when a choice is structural, and before the request. One design groups all of them. When `mode` prints `design:`, it is
made: use it. Write the brief that section 1 of `${CLAUDE_PLUGIN_ROOT}/skills/design/SKILL.md` describes, with a line in `## Choices` for each
structural choice, and start it:

```bash
${CLAUDE_PLUGIN_ROOT}/skills/design-bp/bp.sh design <issue> <dir> <brief.md>
```

Then follow sections 2 to 7 of that file, with these differences to its sections 1 to 7 and no other: the design's directory is `<dir>/design`; this
command replaces its `brief` command; nobody is asked to launch it. A choice that comes out `maintainer` is a question of the request, `from` that choice, when it is
one of the list at the top; one that comes out `open` is an open point, or a report when the contract needs it. Never write its result otherwise than the
record gives it. When the design ends without a record, say so and end: its choices are not settled. When it is on hold, do what the section "On hold" of that
file says, and end: once the maintainer has taken it up and its record is posted, this command, started again, finds it.

A decision record is written with the contract only when the product's convention asks for one for that choice: name its file and the decisions index in
`paths`.

## 3. The request

It is posted once, before anything is written, even when it asks nothing: the next run reads there the branch, the files and how each question is
settled. Write `request.json`, then:

```bash
${CLAUDE_PLUGIN_ROOT}/skills/design-bp/bp.sh contract <issue> <dir> <request.json>
```

Exit `5`: correct what each line names. Read what it renders, whole, then post it:

```bash
${CLAUDE_PLUGIN_ROOT}/skills/design-bp/bp.sh post <issue> <dir> contract
```

Run `mode` again. `waiting`: give each question whole in the conversation, in the language the maintainer writes in, with the files that wait for `Paths: yes`,
the URL and the calls (`bp.sh calls`, as the skill gives it), and end. `write`: go on. A second request, the last, is only for what an answer or the review opened.

**A contract that cannot be written**: the documents contradict each other, or no contract can meet a scenario. Write `why.md`: the identifiers,
their words side by side, what fails and when, and what the maintainer may change. When `mode` prints no `contract:` line, post the request first. Then, and end:

```bash
${CLAUDE_PLUGIN_ROOT}/skills/design-bp/bp.sh blocked <issue> <dir> <why.md>
```

```bash
${CLAUDE_PLUGIN_ROOT}/skills/design-bp/bp.sh post <issue> <dir> blocked
```

## 4. Write

When `mode` prints `settled:`, read what settles the report first; if it does not, report again, more precisely, and end. Work on the branch that `mode`
names, from origin if it is there, otherwise from an up-to-date `main`. Write `contract.md`, the decision records that the request names, and
nothing else. For a change, start from the file as it is: change only what the documents, a decision or an answer changed, keep the number of every section, and leave
the rest word for word.

- The product's convention and its existing contracts give its sections, its header and its language. What this process does not need is not in it.
- It says who owns each element; the interfaces, with every refusal; the transactional and security guarantees; what happens on a failure, a
  repetition and a race; the client's obligations; the open points; the verification commands.
- Each scenario, and each invariant of `applies`, has one table row that begins with its identifier alone, with what guarantees it in production and the level
  at which that is proven. Name a level that can show it: a race is not proven where nothing runs at the same time. When a part of a
  scenario is proven in a client, mark it as the existing contracts do.
- Decisions and conventions are cited by identifier and section, never copied. No plan, no task list, no order of files.
- It is written for the code that exists: each existing element with its path, opened; what does not exist yet is said to be new.
- `validated_by` says who validates a contract, as the convention does. When it says the agreement of the reviewers and the decision is
  `draft`, put the maintainer's login there before the push: the merge is then their arbitration. That is the one line changed after the review; run the check again.

Write `trace.json` with it, then check both, until it is clean:

```bash
${CLAUDE_PLUGIN_ROOT}/skills/design-bp/check-contract.sh <dir> <trace.json>
```

If it refuses something you believe right, say which check and why, and end: do not write around it.

## 5. Review, push, pull request

"Agreement review", `${CLAUDE_PLUGIN_ROOT}/skills/fix-issue/agreement-review.md`, applies with the differences that step 4 of the skill (`${CLAUDE_PLUGIN_ROOT}/skills/design-bp/steps/write.md`) gives, and
these: `<step>` is `contract`; the check is the one above; a finding that needs the maintainer, by the list at the top, is a second
request (step 3), `opened_by` "review". ADR-ORG-017 section 4, an earlier P1 settled at the plan review, does not apply: a P1 still open after the last
cycle gives a draft, with the finding. A P0 or a regression ends the run, its work pushed with `--unfinished`. The commands `review`, `ran`,
`push`, `post` with `trace`, and `calls` are those of the skill.

Open one pull request, as step 5 of the skill says (`${CLAUDE_PLUGIN_ROOT}/skills/design-bp/steps/deliver.md`), with this body:

1. First line: the one that `push` printed, with the protected paths and their approval.
2. The short view, read in two minutes: what is built; each structural choice, with its record; what refuses, and what protects data; what stays open.
   `push` lists the choices and the open points.
3. Who validates, as the header says, and, for a draft, each finding left open.
4. The template's sections, with the output of the check, the decision of each cycle and the calls. `Refs` the issue: the breakdown comes next.

Show the short view in the conversation, in the language the maintainer writes in, with the URL. Never merge.

## 6. Revise

As step 6 of the skill, on `contract.md`, with the check above. A request that would change a business rule is not made here: reply that the documents
give it.
