# Working in agent-delivery

This repository holds the `agent-delivery` Claude Code plugin and its marketplace; `README.md` says
what they contain and how a product enables them. It is a product of its own tooling too: its sessions run
the version that `.claude/settings.json` pins, a merged release, never the one under change.

| Need | Read |
| --- | --- |
| Any decision, and why | `docs/decisions/decisions-index.md` |
| Titles, types, priority, body, Definition of Ready and Done | `docs/issues-convention.md` |
| Protected paths, sensitive and critical areas, bounds of a run | `.claude/agent-profile.json` |
| What a reviewer reads, and what blocks | `AGENTS.md` |

## Rules

- Every file is in English.
- Branch from an up-to-date `main`, named `<type>/<subject>`; commits follow Conventional Commits
  1.0.0.
- The maintainer alone approves and merges. Never merge, never push to `main`, never change a GitHub
  setting.
- Never route around a guard. If a test fails, fix its cause, or stop and say so.
- For a change in behaviour, write the test first and show it failing.
- Cite what you read: name the file or the page behind each claim in a pull request's body.
- Secrets never go in a file, a commit or a conversation. Never run `doppler configure` with
  `debug`, `--json` or `--all`.
- Read the provider's current documentation before wiring an external service, GitHub Actions
  included. Never pin an action from memory: pin the full commit SHA of a release read on its
  releases page, with the version in a comment.

## How a change reaches a product

Each product pins this repository by commit SHA in its `.claude/settings.json`, so a change merged
here reaches a product only through that product's own pull request. Two consequences:

- Bump `version` in `plugins/agent-delivery/.claude-plugin/plugin.json` in every pull request that
  changes the plugin: Claude Code's documentation says that it detects updates by comparing versions
  (https://code.claude.com/docs/en/plugins/loading#versions-and-updates). `README.md` says what was
  observed, and how a product updates.
- The tooling names no repository, owner, login, application path or label: those come from the
  product's profile. `tooling.test.sh` enforces it. A change to the profile's format breaks every
  product until its profile follows: say so in the pull request.

The decisions cited as `ADR-ORG-…` are in `docs/decisions/`. The older issue numbers cited in
the scripts are those of michaelatsey/saas-btp, where the tooling was written.

To move this repository's own pin, change `ref` and the version of `statusLine` in `.claude/settings.json` to a
merged release, the same one as the products: Claude Code keeps one marketplace record for a computer.

## Tests

Run all of them from the repository root before every push, and show the counts:

```bash
bash plugins/agent-delivery/tooling.test.sh
bash plugins/agent-delivery/bin.test.sh
bash plugins/agent-delivery/hooks/run-bounds.test.sh
bash plugins/agent-delivery/hooks/run-guards.test.sh
bash plugins/agent-delivery/hooks/run-record.test.sh
bash plugins/agent-delivery/hooks/run-watch.test.sh
bash plugins/agent-delivery/identity/github-app-token.test.sh
bash plugins/agent-delivery/identity/claude-agent.test.sh
bash plugins/agent-delivery/identity/claude-agent-next.test.sh   # needs `script` (util-linux)
bash plugins/agent-delivery/identity/claude-agent-dispatch.test.sh   # needs `script` (util-linux) and python3
bash plugins/agent-delivery/identity/claude-agent-update.test.sh
bash plugins/agent-delivery/skills/board/board.test.sh
bash plugins/agent-delivery/skills/board/after-merge.test.sh
bash plugins/agent-delivery/skills/board/daily.test.sh
bash plugins/agent-delivery/skills/design/design.test.sh          # needs pnpm and the npm registry
bash plugins/agent-delivery/skills/design/hold.test.sh            # needs pnpm and the npm registry
bash plugins/agent-delivery/skills/design-bp/bp.test.sh          # needs pnpm and the npm registry
bash plugins/agent-delivery/skills/design-bp/split.test.sh       # needs pnpm and the npm registry
bash plugins/agent-delivery/skills/design-bp/foundations.test.sh
bash plugins/agent-delivery/skills/design-bp/check.test.sh
bash plugins/agent-delivery/skills/design-bp/check-contract.test.sh
bash plugins/agent-delivery/skills/design-bp/contract.test.sh    # needs pnpm and the npm registry
bash plugins/agent-delivery/skills/fix-issue/codex-level.test.sh # needs pnpm and the npm registry
bash plugins/agent-delivery/skills/fix-issue/codex-quota.test.sh
bash plugins/agent-delivery/skills/fix-issue/design-checks.test.sh
bash plugins/agent-delivery/skills/fix-issue/diff-focus.test.sh  # needs pnpm and the npm registry
bash plugins/agent-delivery/skills/fix-issue/issue-areas.test.sh
bash plugins/agent-delivery/skills/fix-issue/pr-checks.test.sh
bash plugins/agent-delivery/skills/fix-issue/profile.test.sh
bash plugins/agent-delivery/skills/fix-issue/protected-paths.test.sh
bash plugins/agent-delivery/skills/fix-issue/review.test.sh      # needs pnpm and the npm registry
bash plugins/agent-delivery/skills/fix-issue/run-plan.test.sh
bash plugins/agent-delivery/skills/fix-issue/run-report.test.sh
bash plugins/agent-delivery/skills/fix-issue/run-tokens.test.sh
bash plugins/agent-delivery/skills/fix-issue/second-input.test.sh # needs pnpm and the npm registry
bash plugins/agent-delivery/skills/fix-issue/security-pass.test.sh # needs pnpm and the npm registry
bash plugins/agent-delivery/skills/fix-issue/settle.test.sh      # needs pnpm and the npm registry
bash plugins/agent-delivery/skills/fix-issue/technology.test.sh
bash plugins/agent-delivery/skills/fix-issue/verified-diff.test.sh
bash plugins/agent-delivery/skills/fix-issue/withheld.test.sh
bash ci/check-review-schema.test.sh
bash ci/check-review-schema.sh
bash ci/check-self.test.sh
bash ci/check-self.sh                                            # fetches the pinned commit when the clone lacks it
```

`review.test.sh` creates, then removes, a few files in the work tree: do not edit the repository while
it runs. `.github/workflows/test.yml` runs the same list, one step per suite, in the job `test`, in
groups that run side by side: a new suite needs its line here and its step there, in a group whose
suites do not depend on each other.
