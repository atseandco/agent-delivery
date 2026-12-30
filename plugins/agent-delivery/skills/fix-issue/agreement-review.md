Read before the first cycle of a review. It serves steps 2 and 7, and the reviews of the other skills. In the commands, put the issue's number for `<issue>`,
and for `${CLAUDE_PLUGIN_ROOT}` the plugin's full path, as SKILL.md shows it: a command holds no variable.

# Agreement review (steps 2 and 7)

A step that needs approval advances without the maintainer on the decision of the
agreement rule, within two cycles (ADR-ORG-010; ADR-ORG-011 for the diff review's second
cycle; ADR-ORG-012 for the plan review's second cycle and for escalated findings; ADR-ORG-017
section 4 for an earlier P1 left open at the plan review). What makes a finding blocking, its
priority and its disposition are defined there and in `AGENTS.md`; the output contract is
`${CLAUDE_PLUGIN_ROOT}/skills/fix-issue/review-output.schema.json`; `review.sh decide` gives the
decision of each cycle.

The reviewers:

- the plugin's `reviewer` subagent (`agent-delivery:reviewer`, limited to `Read`,
  `Glob` and `Grep`);
- the second reviewer, Codex, run only through `review.sh codex`.

`review.sh` (next to this file) holds the mechanical checks, and `review.test.sh`, `settle.test.sh` and `second-input.test.sh` test
them.

### One cycle

A cycle is one evaluation by each reviewer. A step has at most two cycles.

1. Build one input file per reviewer: a first line stating the task ("Review the plan
   below against issue #N and the decisions index." in step 2; "Review the diff below
   against issue #N, focused on its Done when: every item addressed, each change in
   behaviour covered by a test, nothing changed outside its scope." in step 7); then
   the issue body
   (`gh issue view N --json body -q .body`); then, when the maintainer has directed a
   change of scope during the run, that direction, verbatim; then the plan (step 2) or
   `git diff main`
   (step 7); then, in step 2, the content of `<dir>/technology-reviewers.md`, when there is one, as the script wrote it and the same in
   both inputs; then, in step 7, the latest output of step 6, with every occurrence of the
   repository root replaced by `.`, since test and build output carries absolute paths:

   ```bash
   root="$(git rev-parse --show-toplevel)"; out="$(cat <step 6 output>)"
   printf '%s\n' "${out//"$root"/.}"
   ```

   then, in step 7, the content of `<dir>/diff-focus.md`, as the script wrote it and the same in both inputs, or nothing when it is
   empty; then, in step 7, the verification obligations of step 2, each under its identifier
   (`O1`, `O2` ...: `<dir>/obligations.json`), with its criterion: all of them in the first
   cycle; in the second, only those that reviewer did not resolve in the first, as this
   command lists them (`invalid` in place of an output that `check` refused twice):

   ```bash
   ${CLAUDE_PLUGIN_ROOT}/skills/fix-issue/review.sh pending <dir>/obligations.json <dir>/<step>-c1-<reviewer>.json
   ```

   One it resolved is not asked again, and a
   revision that breaks it is a regression (ADR-ORG-011). Then, from the second cycle on,
   that reviewer's own earlier blocking findings, each under the identifier `review.sh ids` gives
   it (`C` for the `reviewer` subagent, `X` for the second reviewer), with what the author
   changed for it. Before either reviewer runs, write each reviewer's identifiers file
   with `review.sh idsfile`, never by hand (issue #445), `C` for the `reviewer` subagent and `X`
   for the second reviewer:

   ```bash
   ${CLAUDE_PLUGIN_ROOT}/skills/fix-issue/review.sh idsfile <dir>/<step>-c<n>-<reviewer>.ids <C|X> [--obligations <dir>/obligations.json] [--previous <dir>/<step>-c1-<reviewer>.json]
   ```

   with `--obligations` in step 7 only, `--previous` in the second cycle only (`invalid` in
   place of an output that `check` refused twice). It writes the obligations that reviewer has
   not resolved, then its earlier blocking findings, one per line (identifier, priority,
   title), and an empty file when there is none. The input lists exactly the identifiers
   that file holds: that reviewer must answer each of them, and no other, in its
   `resolutions`. Within a cycle, neither input holds the other reviewer's output.

   The plan or the diff given to the reviewers names no finding identifier (`C<n>`, `X<n>`,
   `O<n>`): what the author changed for each finding goes only in that reviewer's own
   section of its input, under its identifier, so that no reviewer is led to answer an
   identifier its input did not list (issue #422). In step 2, before building the inputs of
   a cycle, run this on the plan as it will be given:

   ```bash
   ${CLAUDE_PLUGIN_ROOT}/skills/fix-issue/review.sh noids <plan file>
   ```

   Exit `10` names the identifiers and their lines: rebuild the plan without them, and run it
   again. In step 7, write none into the diff (a comment, a test name, a message); `noids` is not run on
   `git diff main`, whose code may hold such a word for its own reasons.

   In step 7, the second reviewer reads the whole diff once, then its correction (ADR-ORG-019). When the
   inputs of the first cycle are built, and before either reviewer runs, keep the version that it reads:

   ```bash
   ${CLAUDE_PLUGIN_ROOT}/skills/fix-issue/review.sh version <dir>/diff-c1
   ```

   Run it again when the diff changes before that review has started. An exit code other than `0`: go on, the second
   cycle gets the whole diff. In the second cycle, a script builds the second reviewer's input, its identifiers file and its
   markers, never you: for that input, it takes the place of what this item says, `idsfile` and `mark` included, and it runs
   `scan` too. <issue file> holds the issue's body, and `<dir>/changes.json` one text for each identifier that it asks, `{"X1": "what
   you changed for it"}`; without any, leave `--changes` out:

   ```bash
   ${CLAUDE_PLUGIN_ROOT}/skills/fix-issue/review.sh second <dir>/diff-c2 <issue> --issue <issue file> --output <latest output of step 6> [--changes <dir>/changes.json] [--direction <file of the maintainer's change of scope>]
   ```

   Its `second:` line gives one word, with the rule that decided it. `correction`: the input holds the difference with the version
   it read, and the list of the files of the whole diff. `whole`: it holds the whole diff, as in the first cycle. `same`: nothing changed since
   an approval that left nothing open, there is no input, and the second reviewer is not called (Deciding, below). Nobody chooses the word, you
   included: never build or edit that input, which `review.sh codex` then refuses (`2`), and never give the whole diff in place of
   a correction, nor the reverse. Exit `2` names what is missing in the files you gave, `10` an identifier to take out of what changed; `3`,
   `7` and `9` are read as item 4 says. The `reviewer` subagent gets the whole `git diff main` in both cycles, in the input that you build as above.

   Once an input that you built is complete, and before either reviewer runs, mark it, then change it no
   more (ADR-ORG-013):

   ```bash
   ${CLAUDE_PLUGIN_ROOT}/skills/fix-issue/review.sh mark <dir>/<step>-c<n>-<reviewer>.in
   ```

   It inserts random read markers, each on a line of its own, through the input and at its
   end, and lists them in `<dir>/<step>-c<n>-<reviewer>.in.markers`; `check` requires the
   reviewer's `read_markers` to be every one of them, in order. An input is marked once
   (`2` otherwise): an input to change, as after the scan's exit `9`, is rebuilt from the
   start, its markers file removed, and marked again.
2. Both reviewers, at the same time. First, both inputs are built, marked and scanned; an exit `3` or `9`
   here is read as item 4 says, and neither reviewer has started:

   ```bash
   ${CLAUDE_PLUGIN_ROOT}/skills/fix-issue/review.sh scan <dir>/<step>-c<n>-claude.in
   ```

   ```bash
   ${CLAUDE_PLUGIN_ROOT}/skills/fix-issue/review.sh scan <dir>/<step>-c<n>-codex.in
   ```

   Then the subagent (below) and `review.sh codex` (item 3) start together, in one message, neither
   waiting for the other: `review.sh codex` in the background, since it can outlast your Bash limit. The
   cycle waits for both: decide, revise and declare nothing before the last one has ended, except the
   stop that "Run bound reached: duration" asks for. Take in each output as soon as its own reviewer ends,
   whichever is first. A refused output is asked for once more at once: its repeat does not wait for the
   other reviewer, and stays in this cycle.

   A failure of one does not lose the other. When a call fails, let the other reviewer end, and take in its
   output, its check and its repeat included, before you stop: that output is kept under its usual
   name. When the same session goes on (item 4), only the call that failed is made again; the reviewer whose
   output is there is not asked again.

   The `reviewer` subagent:
   - record the work tree, before either reviewer starts:

     ```bash
     ${CLAUDE_PLUGIN_ROOT}/skills/fix-issue/review.sh guard <dir>/<step>-c<n>-claude.before
     ```

   - delegate to the `agent-delivery:reviewer` subagent with this prompt, whatever the input's size, and
     nothing else: "Review the input in the file `<dir>/<step>-c<n>-claude.in`. Read all of
     it, in order, with as many Read calls as it takes, before you review." Never paste the
     input into the prompt (ADR-ORG-013);
   - write its final message, verbatim, to `<dir>/<step>-c<n>-claude.json`;
   - record the work tree again, compare, then check the output, one command after the other:

     ```bash
     ${CLAUDE_PLUGIN_ROOT}/skills/fix-issue/review.sh guard <dir>/<step>-c<n>-claude.after
     ```

     ```bash
     ${CLAUDE_PLUGIN_ROOT}/skills/fix-issue/review.sh compare <dir>/<step>-c<n>-claude.before <dir>/<step>-c<n>-claude.after
     ```

     ```bash
     ${CLAUDE_PLUGIN_ROOT}/skills/fix-issue/review.sh check <dir>/<step>-c<n>-claude.json <dir>/<step>-c<n>-claude.ids --markers <dir>/<step>-c<n>-claude.in.markers
     ```

3. The second reviewer, started with the subagent:

   ```bash
   ${CLAUDE_PLUGIN_ROOT}/skills/fix-issue/review.sh codex <dir>/<step>-c<n>-codex.in <dir>/<step>-c<n>-codex.json <dir>/<step>-c<n>-codex <dir>/<step>-c<n>-codex.ids
   ```

   It scans the input for secret-shaped values before
   anything reaches Codex; copies every file
   git does not ignore (tracked and untracked) into its own `mktemp -d`, outside the
   repository and the scratch directory, and refuses (`2`) when that copy would hold a
   `.codex/` entry; records the authentication; guards the working tree around the run;
   runs `codex exec --ephemeral --ignore-user-config --skip-git-repo-check -C <copy>`
   with the model and the reasoning effort of the level that the script finds, never a default,
   with a permission profile passed through `-c` (extends `:read-only`, denies every
   path that reaches the repository root, every other worktree of the repository and
   the common git directory, found from `/proc/self/mountinfo`, selected with
   `default_permissions`) and no `--sandbox`, which would drop the profile;
   `--output-schema <copy>/.fix-issue-review-output.schema.json
   -o <output> - < <input>` (the plugin's schema, copied into the copy); removes the copy; and checks the output against the
   identifiers and the input's read markers. The level comes from the call's name and from files, `<dir>/plan-files.txt` or
   the diff, by the rules of `codex-level.sh`; the `codex: level` line gives it, with the rule and the path that decided it. Keep the usual
   names, since a call that no rule knows costs the strongest level. Nobody gives a level, a model or an effort, you included. A line
   `codex: MODEL DIFFERS` or `codex: MODEL NOT PRINTED` refuses nothing: report it. The repository path reaches Codex only through `-c`: never put it in an
   input. The scan also refuses (`9`), before anything reaches Codex, an input holding any
   path the profile denies, and names its lines.
4. Read the exit code of each command. At any exit code other than `0`, and when a reviewer returns nothing, read `${CLAUDE_PLUGIN_ROOT}/skills/fix-issue/agreement-exits.md` before anything
   else: it says which ones stop the run, and which output is asked for once more.

   When an output passes, `check`, alone or inside `review.sh codex`, says on its `evidence:` lines whether the words
   that each blocking finding quotes are where the finding says, in the input or in a file of the work tree.
   A quote that is not found, or that proves nothing, changes no exit code and no decision: the finding still
   blocks. Say so beside the finding wherever you report it, and never correct a quote.

### The ledger

Keep a ledger in the scratch directory, per step. Each blocking finding has the identifier
`review.sh ids` gives it from its first-cycle output: `C1`, `C2` ... for the `reviewer` subagent,
`X1`, `X2` ... for the second reviewer; a point both raised keeps both identifiers, is
revised once, and goes back to each reviewer under its own. For each record its origin,
priority, basis, the author's change and its resolution per cycle. Record the obligations
of step 2 under their identifiers (`<dir>/obligations.json`), every non-blocking finding and what
was done with it, each refused output with the check's error, the `evidence:` line of each blocking
finding, each cycle's `decide` output, and, for a point settled at the plan review, both positions, the
author's answers and what `settle` printed.

### Deciding

After each cycle, run, with `invalid` in place of an output that `check` refused twice:

```bash
${CLAUDE_PLUGIN_ROOT}/skills/fix-issue/review.sh decide <plan|diff> <cycle> <dir>/<step>-c<n>-claude.json <dir>/<step>-c<n>-codex.json [<dir>/<step>-c<n>-claude.ids <dir>/<step>-c<n>-codex.ids]
```

and apply its first line; the lines after it give the reasons, and `obligations: <n>`
counts the plan's obligations. In the second cycle, give both identifiers files of that
cycle: `decide` reads from them the priority of an identifier a reviewer left unresolved;
without them, any unresolved identifier stops.

- `continue`: the step goes on. In step 2, write the obligations of both cycles' outputs
  that passed `check`, which step 7's inputs list:

  ```bash
  ${CLAUDE_PLUGIN_ROOT}/skills/fix-issue/review.sh obligations <outputs...> --out <dir>/obligations.json
  ```

  When `decide` printed `carried:` lines (step 2, second cycle;
  ADR-ORG-012), revise the plan to meet each carried P1's recommendation, record the change
  in the ledger, and write the obligations with this command instead (each output that passed
  `check`):

  ```bash
  ${CLAUDE_PLUGIN_ROOT}/skills/fix-issue/review.sh obligations <outputs...> --carry <dir>/<step>-c2-claude.json <dir>/<step>-c2-codex.json --out <dir>/obligations.json
  ```

  Each carried P1 becomes an obligation with `"origin": "plan-c2"`,
  verified in step 7 like the others. This is not a third review of the plan. With design checks
  (step 2), either command ends with `--design <dir>/design-checks.json`: each check becomes an
  obligation numbered after the others, with its criterion and an `"origin"` that names the design.
- `revise` (first cycle only): revise the plan or the diff for each blocking finding and
  each unresolved obligation, and record the change in the ledger. In step 7, run step 6
  again, so that the second cycle carries the current verification output. Then run the
  second cycle with both reviewers, including one that approved the first; it verifies
  (ADR-ORG-010 §4). An invalid output leaves nothing to revise: record the author's change
  as "none: invalid output", and give that reviewer the `check` error, without identifier,
  in the second cycle's input.
- In the second cycle of step 7, after the word `same` (One cycle, item 1), give `decide` `<dir>/diff-c1-codex.json` in place of the second
  reviewer's second output, with `<dir>/diff-c2-codex.ids`. It refuses that output (`2`) after any other word.
- `draft` (step 7, second cycle only): a P1 is left open, new, earlier or an obligation,
  with no P0, regression or invalid output (ADR-ORG-011). Go on to step 8, and open the
  pull request as a draft listing the open findings (step 9).
- `settle` (step 2, second cycle only): nothing stops but the earlier P1s on the `open:` lines. Go on
  with `${CLAUDE_PLUGIN_ROOT}/skills/fix-issue/agreement-settle.md`; the `carried:` lines are read as after `continue`.
- `stop`: stop for the maintainer. An escalated finding stops the plan review and the diff
  review at either cycle, with its reason (ADR-ORG-012).
- A blocking finding the author disputes: a disagreement, stop for the maintainer,
  whatever the decision. One exception, at the plan review: a P1 that the author disputes at the first cycle, whose decision
  is `revise`, goes to the second cycle with the author's evidence, which the reviewer can check, in place of what
  the author changed; left unresolved there, it is settled as `${CLAUDE_PLUGIN_ROOT}/skills/fix-issue/agreement-settle.md` says. The author never dismisses a blocking finding, never changes a
  priority, a disposition or a resolution, and never edits an output.

A blocking finding or an obligation is resolved only when a reviewer's `resolutions`
says so with its evidence: the finding's own reviewer for a finding, both reviewers for
an obligation, each in the first cycle or, if not then, in the second.

### Stopping

To stop for the maintainer: state the reason, the ledger and the scratch directory,
declare the stop on the issue (Bounds of a run), and wait.
