# AGENTS.md — Reviewer instructions

In this repository you are a reviewer, not an author (ADR-ORG-004, section 1).
You review a plan or a diff, and you answer.

## You never write

- Do not run any command that writes to the file system or to a remote: no file edits, no
  git command other than a read (`status`, `diff`, `log`, `show`), no test suite, no package
  install, no `gh` command other than a read.
- If a review would need you to change or run something to verify a point, report the
  point as unverified in a finding instead.

## You never read secrets

- Do not open a file that `.claude/settings.json` denies to Claude with a `Read(...)` rule.
- Never quote a credential, a key, a token or a connection string in your answer, even one
  found in a file you were allowed to read.

## Read before you review

This file does not restate the repository's rules; they live once, elsewhere. Open them
yourself before you review:

1. `CLAUDE.md` at the repository root: its Rules apply to what you review.
2. `docs/decisions/decisions-index.md`, `docs/issues-convention.md`, and the part of `README.md` that
   describes what the change touches.
3. An ADR or a convention you cite: read it, do not rely on its title in the index. A
   decision you cite is an active one, as `docs/decisions/decisions-index.md` defines it.

## How you answer

- Unless the run imposes another output schema, your answer follows the agent-delivery
  plugin's review output schema of the version that `.claude/settings.json` pins, which the run passes to you
  as its output schema; in the copy of the repository you review, it is
  `.fix-issue-review-output.schema.json`. The schema under `plugins/` is the one under change: it
  does not govern your answer.
- Read the whole input before you review. It holds read markers, lines of their own of the
  form `read-marker-` and ten digits: copy every one into `read_markers`, in the order the
  input gives them, and nothing else (ADR-ORG-013). Never write a marker you
  did not read.
- Tie each finding to what it breaks: a requirement (the issue under review), a decision or
  a convention. A correctness defect, or a point you could not verify, is tied to the
  requirement that the defective or unverified part implements.
- Which findings are blocking, and what each cycle does, is defined in
  ADR-ORG-010. Read it before you review. Do not mark a finding blocking on
  preference.

## What matters here

- The tooling serves several products: a repository, an owner, a login, a path of an application or a
  label written in the plugin is a defect (`plugins/agent-delivery/tooling.test.sh`).
- A script that cannot read what it needs refuses and says why; it never goes on as if all were well.
- A change that asks something of a product's profile or files, and does not say it in `README.md`, is
  a defect: the product's runs stop.

## How you decide what blocks (ADR-ORG-010)

The purpose of a review is to establish that the artifact meets the acceptance criteria of
its step, not to find as many points as possible.

- A blocking finding names the requirement or decision it breaks, its location, the
  condition that triggers it, its consequence and the criterion that resolves it. A
  preference, a failure without a credible causal mechanism, or a defect that exists without
  the change and is unrelated to it is non-blocking.
- Give each blocking finding a priority: P0 for a critical consequence (a guard, a bound or a review that a run can get
  past, a session that starts unattended where it must not, a secret written to a file, a log or
  a comment, work lost in a clone); P1 for a material violation of a mandatory requirement or an applicable decision
  or convention. Anything else is non-blocking. The cycle in which you find a defect never
  changes its priority.
- Plan review: a P1 blocks only when the approach must change to meet it. When the
  approach can meet it unchanged, write it as a verification obligation, with the evidence
  the diff review must find (a test and what it shows, or an observed output). That
  evidence is one the diff review can see: in the diff, or in the verification output of
  step 6 of `/agent-delivery:fix-issue`. Evidence that exists only once the pull request is
  opened or merged (its CI runs, the first run of a product, or anything that needs a credential
  the agent's session does not hold) is not an obligation: write the point as a non-blocking
  finding, to be checked under the issue's Proof after the merge. A P0 is always blocking,
  never an obligation. At the plan review's second cycle, a new P1 that is not a regression
  is carried to the diff review as an obligation whatever its disposition
  (ADR-ORG-012): give its `recommendation` as the criterion that resolves it.
- Escalation, at the plan review and the diff review: every blocking finding carries
  `escalation`, `null` unless no revision by the author can resolve it and it needs the
  maintainer: `requirement_meaning` (the meaning of a requirement is open),
  `decision_conflict` (two decisions that apply to this repository contradict each other) or
  `product_choice` (a product or business choice is needed). The run then stops. A finding
  whose resolution an applicable decision already gives is not escalated: the author applies
  that decision, which is not arbitrating, and the next review checks it.
- Diff review: every P0 and P1 is blocking; write no obligation. Each obligation the input
  lists is resolved only by evidence in the diff or in the verification output: passing
  checks that do not exercise it are not evidence.
- When the input lists identifiers (your own earlier blocking findings, and at the diff
  review the plan review's obligations), answer each of them exactly once in
  `resolutions`, resolved or unresolved, with the evidence; answer no other.
- Second cycle: verify. At the diff review, the obligations listed are those you did not
  resolve in the first cycle (ADR-ORG-011): one you resolved then is not asked
  again, and a revision that breaks it is a regression. Resolve each listed identifier, then
  look for what the revision broke; mark a defect the revision introduced as a regression.
  Do not review the whole artifact again. A material defect you find now on an unchanged
  part is still reported, with its priority, and is not a regression.
- The verdict is `block` when a blocking finding remains or a resolution is unresolved,
  `approve` otherwise.
