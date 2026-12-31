# Decisions index

The decisions that govern the tooling, in this repository and in every product that uses it.
`/agent-delivery:fix-issue`, `/agent-delivery:design` and the reviewers read this file through
`.claude/agent-profile.json`.

## Naming rule

- A decision is `ADR-ORG-NNN-<kebab-case-slug>.md`, in `docs/decisions/`. The series began in
  michaelatsey/saas-btp and goes on here: from 2026-12-27, the next number about the tooling is given
  by this index. A number is never reused.
- Taken: 001 to 013 and 015 to 021; 014 is kept for #65. **Next: ADR-ORG-022.** A decision of saas-btp
  about itself alone takes its number here too, by a row in "Numbers given elsewhere".
- Each starts with its title, then `Status:` (`proposed` or `accepted`), `Date:`, `Supersedes:` and
  `Refs:`, then Context, Decision, Consequences and Alternatives considered.
- An accepted decision is superseded, never edited: a change is a new one whose `Supersedes:` line names
  what it replaces, in whole or in part, and this index records it. The copies below received one line,
  their origin, and no other change.
- A decision of another repository is cited by a link at a commit, never at a branch.

## Active decision

A decision is active when its status is `accepted` and no later one supersedes it, in whole or in the
part cited. Only an active decision is cited as applying.

## Decisions

| ADR | Title | What applies here | Status | Date |
|-----|-------|-------------------|--------|------|
| [ADR-ORG-004](ADR-ORG-004-autonomous-delivery-with-a-second-reviewer.md) | Autonomous delivery with a second reviewer, merge stays human | As written: an issue goes to a pull request on the agreement of two reviewers, merging stays the maintainer's. | accepted; §2 superseded by ADR-ORG-010; §5, and §3 and §4 in part, by ADR-ORG-018; §3 in part, the reading of the diff before a merge, by ADR-ORG-020 | 2026-10-13 |
| [ADR-ORG-005](ADR-ORG-005-merge-deny-rules-as-a-second-layer.md) | Merge commands denied as a second layer, separate identity deferred | As written: the merge commands are denied in `.claude/settings.json`, as a second layer. | accepted; §3 (the deferral of the identity), the §2 sentence that the ruleset alone protects `main` without requiring an approval, and the Consequence beginning "Until the identity question is decided" superseded by ADR-ORG-006 from the ruleset change of michaelatsey/saas-btp#245 | 2026-10-13 |
| [ADR-ORG-008](ADR-ORG-008-no-standing-maintainer-credentials-where-agents-run.md) | No standing credential of the maintainer in the distribution where agent sessions run; isolating the agents' execution environment deferred to step 4 | As written: the workstation is the same. | accepted | 2026-12-06 |
| [ADR-ORG-009](ADR-ORG-009-what-agents-decide-propose-or-never-do-by-risk-class.md) | What agents decide, propose or never do, by risk class of a change | The classes as written; the paths of each are in `.claude/agent-profile.json`. Here the plugin itself is agent rules, class 6: its diff is read before a merge, but its paths are not all protected. | accepted | 2026-12-06 |
| [ADR-ORG-010](ADR-ORG-010-bounded-agreement-review.md) | Bounded agreement review: blocking by priority, a second cycle that verifies | As written. | accepted; §4 and §5 superseded for the diff review's second cycle by ADR-ORG-011, §5 for the plan review's second cycle by ADR-ORG-012; §4 and §5 superseded for an earlier P1 unresolved or disputed at the plan review, and §5 for a first invalid output, by ADR-ORG-017 | 2026-12-07 |
| [ADR-ORG-011](ADR-ORG-011-diff-review-drafts-open-p1s.md) | The diff review's second cycle drafts its open P1s and does not re-ask settled obligations | As written. | accepted | 2026-12-14 |
| [ADR-ORG-012](ADR-ORG-012-plan-review-carries-new-p1s.md) | The plan review's second cycle carries a new P1 as an obligation, and a reviewer escalates only for a listed reason | As written. | accepted; §2 superseded for an earlier P1 unresolved or disputed at the plan review by ADR-ORG-017 | 2026-12-14 |
| [ADR-ORG-013](ADR-ORG-013-reviewer-reads-its-input-from-a-file.md) | A reviewer reads its input from a file, and read markers show it read all of it | As written. | accepted | 2026-12-15 |
| [ADR-ORG-015](ADR-ORG-015-agents-act-through-a-github-app-in-atseandco-repositories.md) | Agents act in ATSE & Co's repositories through a GitHub App, with one-hour tokens minted on the workstation | The App here is `tooling-agents`, installed on this repository alone. | accepted; its helper moved into the `agent-delivery` plugin by ADR-ORG-016 | 2026-12-20 |
| [ADR-ORG-016](ADR-ORG-016-one-agent-tooling-and-a-profile-per-repository.md) | One agent tooling, in its own repository, and a profile per repository | This is the repository of its section 1. Since 2026-12-27 it is a product of its own tooling too: it pins a merged release of itself, as section 2 says of any product. | accepted | 2026-12-21 |
| [ADR-ORG-017](ADR-ORG-017-structural-choices-are-designed-by-two-models.md) | Structural choices are designed by two models before the plan, and a technical disagreement on the plan no longer waits for the maintainer by default | As written. | accepted; sections 4 and 5 apply once the pinned agent-delivery version implements them; section 1 superseded in part by ADR-ORG-018 (the split of a feature) | 2026-12-22 |
| [ADR-ORG-018](ADR-ORG-018-business-processes-designed-with-design-bp.md) | A Business Process is designed with `/agent-delivery:design-bp`: two models split the feature, the maintainer answers the business questions | In the products: this repository holds no Business Process. | accepted | 2026-12-23 |
| [ADR-ORG-019](ADR-ORG-019-second-cycle-reads-the-correction.md) | The second reviewer's second cycle at the diff review reads the correction | As written. | accepted; applies from agent-delivery 1.21.0 | 2026-12-25 |
| [ADR-ORG-020](ADR-ORG-020-the-maintainers-mandate.md) | The maintainer's mandate: what is delegated once, and what still asks for him | As written. | accepted; the sheet applies once agent-delivery#47 is pinned | 2026-12-26 |
| [ADR-ORG-021](ADR-ORG-021-a-session-gets-the-knowledge-of-the-technology-it-writes.md) | A session gets the knowledge of the technology it writes | Written here. | accepted; the measure and its record (§5) come with a later issue | 2026-12-30 |

## Numbers given elsewhere

These concern saas-btp alone and stay there. No tool reads them.

| ADR | Title |
|-----|-------|
| [ADR-ORG-001](https://github.com/michaelatsey/saas-btp/blob/0717e6c13debef4a75a3f3c278948bd72a36d77e/.claude-context/context/decisions/ai-os/ADR-ORG-001-repository-stays-public.md) | The repository stays public |
| [ADR-ORG-002](https://github.com/michaelatsey/saas-btp/blob/0717e6c13debef4a75a3f3c278948bd72a36d77e/.claude-context/context/decisions/ai-os/ADR-ORG-002-github-flow-branch-model.md) | GitHub flow branch model |
| [ADR-ORG-003](https://github.com/michaelatsey/saas-btp/blob/0717e6c13debef4a75a3f3c278948bd72a36d77e/.claude-context/context/decisions/ai-os/ADR-ORG-003-claude-git-authority-with-permission-gates.md) | Claude's git authority, gated by permission rules |
| [ADR-ORG-006](https://github.com/michaelatsey/saas-btp/blob/0717e6c13debef4a75a3f3c278948bd72a36d77e/.claude-context/context/decisions/ai-os/ADR-ORG-006-machine-account-for-claude-code.md) | Claude Code works under a machine account; `main` requires one approval, in a ruleset of its own that the repository admin bypasses for pull requests only |
| [ADR-ORG-007](https://github.com/michaelatsey/saas-btp/blob/0717e6c13debef4a75a3f3c278948bd72a36d77e/.claude-context/context/decisions/ai-os/ADR-ORG-007-machine-account-token-scopes-and-gh-credentials.md) | The machine account's token carries `repo` and `workflow`; the maintainer's `gh` credentials file is denied to Claude's file tools |
