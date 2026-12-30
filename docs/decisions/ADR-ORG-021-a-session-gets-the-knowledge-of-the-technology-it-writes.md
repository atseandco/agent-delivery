# ADR-ORG-021 — A session gets the knowledge of the technology it writes, from the version installed

Status: accepted
Date: 2026-12-30
Supersedes: nothing. Completes ADR-ORG-016 (what a product is stays in its profile) and the uses of the reason
`main-moved`.
Refs: atseandco/agent-delivery#82 and its signed design, decisions D1 to D4
(https://github.com/atseandco/agent-delivery/issues/82#issuecomment-8232725015); ADR-ORG-009; ADR-ORG-010; ADR-ORG-016;
ADR-ORG-017; ADR-ORG-019.

## Context
A session plans and writes a framework from what its model learned, which is of another version. The package that the
product installs holds its own documentation: Next.js does since 16.2. Nothing made a session open it before a plan, nor
told the reviewers which version they judge. A long run is compacted, and what was read at its start is then lost.

## Decision

### 1. Three owners
- **The tooling** holds one guide a technology, `skills/fix-issue/technologies/<name>.md`, of 8,000 bytes at most: an index. For each
  choice that costs speed or security it gives the question that the plan answers, the pages to open, and how to observe the result. It
  states no behaviour of an API and no ceiling, and copies no documentation. Its last section, 1,500 bytes at most, is for the reviewers.
- **The technology** says what it does, in the documentation of the installed package. A script resolves each page there. A page that is not
  found is named, and is not relied on without another. A package that cannot be read, is too old or has no documentation is refused.
- **The product** keeps its rules, its ceilings, its development server and its measuring command. Its `CLAUDE.md` and `AGENTS.md` prevail.

### 2. How the technologies of a change are found
The optional key `technologies` of the profile gives, for each, its name, root, paths and measuring command. Without it, a run is unchanged. The session
lists the places where it expects to work, before any plan, a change of one sentence included; a script matches them, and refuses a directory whose files do
not answer alike. The same comparison is made on the files of the plan, on a file outside it before its edit, and on the work tree at every step 6. What is found once
code may exist is late: it is given, the plan and the code are reworked, and both reviewers are told. No review cycle is added.

**One exception, after the rebase of step 9.** Both reviews have ended there: a guide given then would be read by no reviewer, and a third cycle is excluded
(ADR-ORG-010). A technology that only the rebase brings into the change stops the run before anything leaves the computer, with the reason `main-moved`, which already means that
`main` moved under the branch. The next attempt plans with it. Step 6 looks beforehand at the files that `main` renamed, so that this is rare. A
product that declared nothing when the run began is looked at again there: the rebase may bring its first declaration.

### 3. How it reaches the author, and survives a compaction
`technology.sh give` puts the whole text in the conversation before the plan, or asks to read its file when it is over 100 lines. A hook, after a compaction,
prints the same text: under 10,000 characters, the limit of what a hook can add. It does so only when the record of the run is open and the text is the one given.
Otherwise it says in the context what is lost and how to get it back, and work does not go on without it. A run is known by its own record, never by the file of its observer. A run without
a record cannot be told from another one: its selection begins anew, from the places, the files of the plan and the work tree.

**When in doubt, nothing is current.** A list that is refused, for its form or for what it says, takes back all that was given: nothing is restored, and no input
passes, until a list is accepted and the guide given again. A state that was lost and begun again proves nothing of when a technology was found, which then counts as
late. A guide counts as given only once all of it was printed.

### 4. How it reaches the reviewers
Both get the same text, composed from the state of the run: the technologies, their versions, what was late, the pages not found, and the guide's last section. It says
where to look, never what blocks. The script that marks an input refuses it without that text. **The state is read before the profile**: when a state exists, an
input passes only with the text composed from it, or when its selection is verified and empty, and a profile that is then missing or unreadable is a refusal. A state that lacks a field is not verified. An
input that holds two versions of the text is refused too. Without a state, a
missing profile asks nothing. The maintainer settled this point, on which the two models had not agreed.

### 5. The measure, its record and the trial (D4)
The product's command measures the pages concerned, before on the untouched branch and after at every step 6, on a production build, against the product's own ceilings. A
ceiling passed or a malformed result fails step 6; an absent first measure is said and stops nothing. The latest table goes to both reviews and to the pull request. The run record keeps, for each
technology, its version, the guide's digest and size, the step, the lateness, the restorations and the measures. A replay of a delivered issue, then three real
issues, decide: keep, with the ceilings held, script weight down by 10 % (or twice the spread, if greater) or fewer blocking defects in the first diff, for at most 10 % more time and 15 % more
tokens; remove, with no gain and nothing traced to the guide; change otherwise.

This part comes with a later issue. Until then the measuring command is asked for and checked, and nothing runs it.

## Consequences
- A product installs its dependencies before a run, and adds the key with the pin of 1.32.0 or later: an earlier version refuses a profile that has it.
- About 9,000 characters more in the context of a run that touches the technology, and again after each compaction.
- That a session lists the right places, and follows what it read, is guaranteed by no script. The comparisons and the reviewers catch a part of it.
- A new technology is one guide, its name in `profile.sh` and one hook, each checked by a test.

## Alternatives considered
- Copy the documentation into the plugin: false at the next version of the package.
- Rules of a product in the guide: they would bind the other products.
- Choose the technology from the label of an issue: a label says neither the version nor the files.
- Trust `SKILL.md` alone to read the text again after a compaction: it rests on the session's memory. It stays as the second way.
- A specialised reviewer: one more call, for what two reviewers can read.
- Require the text from a scratch file: a missing file would remove it without a word.
