# agent-delivery

Tooling of ATSE & Co's agent delivery pipeline: the `agent-delivery` Claude Code plugin, which takes
one GitHub issue to one reviewed pull request, and the marketplace that lists it,
`atseandco-agents`. Merging stays human. Each product repository keeps its own profile and pins
this tooling at a commit.

Imported from [michaelatsey/saas-btp at `c3d52a7`](https://github.com/michaelatsey/saas-btp/commit/c3d52a722ee055cb2e253a79cd5d6554a5f1f640)
(michaelatsey/saas-btp#460). The decisions behind it are in [`docs/decisions/`](docs/decisions/decisions-index.md):
[ADR-ORG-015](docs/decisions/ADR-ORG-015-agents-act-through-a-github-app-in-atseandco-repositories.md)
(the agents' GitHub App) and
[ADR-ORG-016](docs/decisions/ADR-ORG-016-one-agent-tooling-and-a-profile-per-repository.md)
(one tooling, a profile per repository) first. This repository applies its own tooling to itself, at the release that
`.claude/settings.json` pins. The older issue numbers cited in the scripts are those of michaelatsey/saas-btp.

## What the plugin holds

In `plugins/agent-delivery/`:

| Path | Content |
| --- | --- |
| `skills/fix-issue/` | The skill `/agent-delivery:fix-issue <issue>`: plan, change, tests, verification, agreement review, commit, pull request. `SKILL.md` holds the rules of the whole run and the map of the steps; the files of `steps/`, and those beside it, are read at the step that needs them: see [What enters the context](#what-enters-the-context). Its scripts check the profile (`profile.sh`), count attempts and declare stops (`attempts.sh`, `declare-stop.sh`), keep plans (`run-plan.sh`), list protected paths, and check that the maintainer has approved them (`protected-paths.sh`, with `protected-paths.jq`: see [What opens a protected path](#what-opens-a-protected-path)), extract the checks of a design that the issue implements (`design-checks.sh`), tell whether a diff is still the verified one (`verified-diff.sh`), run the agreement review (`review.sh`, with the reviewers' output schema, `review-output.schema.json`, and `codex-level.sh`, which finds the level of each call to Codex among those of `codex-levels.json`: see [The levels of the calls to Codex](#the-levels-of-the-calls-to-codex); and `second-input.sh`, which builds what Codex reads in the second cycle of a diff: see [The second cycle of the diff review](#the-second-cycle-of-the-diff-review); an earlier P1 left open at the plan review is settled there too) and note that the pull request is open, or read its checks (`pr-checks.sh`). `security-pass.sh`, with `security-output.schema.json`, bounds the security pass, and `withheld.sh`, with `withheld.jq`, keeps a weakness out of public texts: see [Security in a delivery](#security-in-a-delivery). `run-tokens.sh`, with `run-tokens.jq`, says where the tokens of a session went: see [Measure what a session spent](#measure-what-a-session-spent). `run-report.sh`, with `run-report.jq`, measures how runs follow the skill: see [Measure how runs follow the skill](#measure-how-runs-follow-the-skill). `diff-focus.sh`, with the texts of `topics/`, lists the quality rules that a diff touches and picks what its reviewers look at: see [The quality rules a diff touches](#the-quality-rules-a-diff-touches). `issue-areas.sh`, with `issue-areas.jq`, reads where an issue is expected to work, and names the pairs that overlap: see [The code areas of an issue](#the-code-areas-of-an-issue). |
| `skills/design/` | The skill `/agent-delivery:design <issue or brief file> [local\|structural]`: Claude and Codex design one decision together, before any plan. See [Design a decision](#design-a-decision). Its script, `design.sh`, builds what each designer is given, refuses what they may not answer, computes the version they sign, the outcome of each choice and the record; its three `*.schema.json` are the forms of an answer, a proposal and a verdict. |
| `skills/design-bp/` | The skill `/agent-delivery:design-bp <issue>`: from a feature to the business documents of a Business Process, then to its software contract. See [Design a Business Process](#design-a-business-process). `bp.sh` computes the mode, bounds the calls, reads the answers and refuses an unapproved push (`view.jq` reads the comments); `foundations.sh` checks the answer that says whether what the product has is enough to carry the feature; `split.sh`, with `split.jq` and the three `split*.schema.json`, holds the split of a feature by two models, its record and its issues; `check.sh` checks the documents and their trace without a model; `contract.sh` holds the states and the request of the software contract, `check-contract.sh` checks it, `software-contract.md` gives its steps, and `check-common.sh` is what both checks share; `derivation-rules.md` is given to every explorer, writer and reviewer; `exploration.schema.json` is the form of an exploration; `gh-stub.sh` stands in for GitHub in the tests and in a trial. |
| `agents/reviewer.md` | The first reviewer, the subagent `agent-delivery:reviewer`. The second is Codex, run by `review.sh codex`. |
| `agents/security.md` | The security pass, the subagent `agent-delivery:security`, read-only. |
| `agents/designer.md` | The Claude designer, the subagent `agent-delivery:designer`, read-only. The other is Codex, run by `review.sh ask`. |
| `hooks/` | `run-bounds.sh` stops a run that exceeds its duration, and refuses every tool call while the profile's bounds cannot be read, except the declared stop `setup`; `run-guards.sh` refuses an edit of the work tree while a reviewer runs, a push of a commit that does not contain a freshly fetched `origin/main`, a bypass of Git hooks, and a commit, a push or a `gh` command that publishes a withheld point (its header says what each guard recognises; a [PreToolUse](https://code.claude.com/docs/en/hooks) hook with `"onFailure": "block"`, which needs Claude Code 2.1.295 or later); `run-watch.sh`, with `run-watch.jq`, observes the step of a run and its loops, which the status line shows: see [See a run while it runs](#see-a-run-while-it-runs); `run-record.sh` prints that line, and publishes a record of each run on its issue. It is published at session end (`run-record.sh session-end`) only in a session launched by `identity/claude-agent.sh`, which raises Claude Code's 1.5-second SessionEnd budget to the hook's `timeout`: a plugin hook's `timeout` does not raise it ([SessionEnd](https://code.claude.com/docs/en/hooks-reference#sessionend)). In any other session, it is published at the next session start in the workspace (`run-record.sh session-start`). |
| `templates/` | `pull_request_template.md`, the reference pull request template: see [What a product must hold](#what-a-product-must-hold). |
| `bin/` | The commands a product's own skills call: see [Commands on the Bash tool's PATH](#commands-on-the-bash-tools-path). |
| `identity/` | The GitHub App identity of an agent workspace, for git and `gh`, `claude-agent.sh`, the launcher of agent sessions, which also [starts the next piece of work](#start-the-next-piece-of-work) and [goes on without anyone watching](#go-on-without-anyone-watching), and `claude-agent-update.sh`, which brings the clones of a product to the version it pins; both run from a stable copy of this repository: see [its README](plugins/agent-delivery/identity/README.md). |

The scripts need `bash`, `git`, `gh` and `jq`; the agreement review and both designs also need `pnpm` and the Codex
CLI, and the identity needs `curl`, `openssl`, `flock` and the Doppler CLI.

## Commands on the Bash tool's PATH

Claude Code puts a plugin's top-level `bin/` on the Bash tool's `PATH` while the plugin is enabled
([Executables](https://code.claude.com/docs/en/plugins/components#executables)). This plugin has nine
commands there:

| Command | Runs |
| --- | --- |
| `agent-delivery-review` | `skills/fix-issue/review.sh` |
| `agent-delivery-profile` | `skills/fix-issue/profile.sh` |
| `agent-delivery-withheld` | `skills/fix-issue/withheld.sh` |
| `agent-delivery-areas` | `skills/fix-issue/issue-areas.sh` |
| `agent-delivery-report` | `skills/fix-issue/run-report.sh` |
| `agent-delivery-tokens` | `skills/fix-issue/run-tokens.sh` |
| `agent-delivery-board` | `skills/board/board.sh` |
| `agent-delivery-daily` | `skills/board/daily.sh` |
| `agent-delivery-after-merge` | `skills/board/after-merge.sh` |

A product's own skill calls them by name, with the script's arguments, never through a path to the
plugin:

```bash
agent-delivery-profile check
agent-delivery-review scan <input>
```

`bin/` comes after the user's own `PATH` entries, so a command there cannot replace a system tool:
each one is named `agent-delivery-*`. The `gh` of `identity/bin/` is not one of them; it is put first
on `PATH` by `identity/claude-agent.sh` when the session is launched. claude.ai and Cowork do not install a plugin that has a
top-level `bin/`.

## A refused output

When a reviewer's output fails its checks, `review.sh repeat` asks for it once more, in the same cycle: the same input, the
check's error, new read markers. The refused output stays beside the accepted one, as `<call>.refused.json`. Refused twice, it
is one blocking finding, as before
([ADR-ORG-017](docs/decisions/ADR-ORG-017-structural-choices-are-designed-by-two-models.md), section 5).

## An earlier P1 left open at the plan review

When a plan's second cycle leaves nothing to stop for but earlier P1s, `decide` answers `settle` in place of `stop`
([ADR-ORG-017](docs/decisions/ADR-ORG-017-structural-choices-are-designed-by-two-models.md), section 4). For each point the author
revises the plan, and the reviewer who raised it checks its own points once (`review.sh targeted`), or disputes it. `review.sh settle` then
closes what is resolved, and carries to the diff review, with the reviewer's own criterion, a disagreement whose choice is
local and reversible: the author's written answers say so, and no path is protected by the profile. Any other one stops the
run with one question to the maintainer. The pull request begins with each disagreement carried.

It is the plan review of `fix-issue` only. A diff, an issue breakdown and business documents are decided as before.
In the run record, a targeted check is the step `plan-targeted`, with a `null` cycle, and `review_cycles` leaves it out.

## How long a review takes, what it costs, what it rests on

Both reviewers of a cycle work at the same time, and the cycle waits for the last one. When one fails, the output of the
other is kept, and only the call that failed is made again.

The run record gives, for each call to Codex, its step, cycle, exit code, tokens, seconds, level, the model asked (`model_asked`), the model
and the reasoning effort that Codex printed (`model`, `effort`), the version of its CLI, the number of blocking findings, what was left of its quota before and after (`quota`, see [What is left of the second reviewer's quota](#what-is-left-of-the-second-reviewers-quota)), what its commands returned (`readings`: how many commands, how many bytes, and the five that returned most, counted from the log of the call), and what a second cycle of the diff review was given (`input`, `input_rule`) (`codex.calls`), and for each review of the subagent its step, cycle and seconds (`claude_reviews`), a repeat being an entry
of its own. What could not be read is `null`. The format stays `run-record/1`: a version only adds keys, so
that a reader of the earlier records reads these too, and the reverse.

The record also gives when GitHub created the pull request that it names (`pull_request_opened_at`, `null` when it names none). `ended_at` and
`duration_seconds` stay those of the session, a correction that the maintainer directs afterwards included.

Which model Codex uses, and with which effort, depends on the call: see [The levels of the calls to Codex](#the-levels-of-the-calls-to-codex).

A blocking finding gives an exact place, `<path>:<line>` or `input:<line>`, and quotes the words it rests on. `review.sh check`
looks for them where the finding says, white space apart, and prints `evidence:` lines. A quote that is not found, or that proves
nothing (under 15 characters, under 10 letters or digits, over 600 characters), is named in the ledger and in the pull
request. It changes no decision: the finding blocks all the same. An output that an earlier version saved is still read,
and `check` accepts it when it is given no read markers; one that a call gives must have the new form.

## What is left of the second reviewer's quota

A subscription gives the second reviewer two limits, one for five hours and one for the week, and a call that meets either stops its
work halfway. `skills/fix-issue/codex-quota.sh` reads both without a model: it asks `codex app-server` for `account/rateLimits/read`,
which Codex CLI 0.180.0 answers. An older CLI is not asked.

```bash
bash plugins/agent-delivery/skills/fix-issue/codex-quota.sh check    # both limits, and when each comes back
```

It is read before work starts, and what it says is shown as it is:

- `claude-agent next`, before its question. Below the threshold of refusal nothing starts, unless the person adds `--low-quota`.
- `claude-agent dispatch`, before each start: below that threshold nothing starts, and it is looked at again a few minutes later.
- `/agent-delivery:design`, before the design is given its place: `design.sh dir` ends with `16`, unless the maintainer asks for `--low-quota`.

Below the threshold of warning it warns. When other work that calls the reviewer is under way, a launch that `claude-agent` holds for
the product or a call on this computer, more is needed, and the warning names that work. A quota that is not known (an old CLI, no
login, no answer in 12 seconds, a missing window) is said, and refuses nothing.

The thresholds are in [`codex-quota.json`](plugins/agent-delivery/skills/fix-issue/codex-quota.json), in percent left of each window:

| | Five hours | The week |
|---|---|---|
| `refuse`: below it, nothing starts | 40 | 20 |
| `warn`: below it, a warning | 60 | 40 |
| `beside`: below it, a warning when other work is under way | 80 | 60 |

They are provisional: a percentage does not say how many tokens it is, and no record held one before 1.29.0. So each call to Codex is
now measured: `review.sh` reads the quota before and after it, outside the minutes of the call, and the call's record keeps
`quota`: `{before, after, beside, window_back, usable}`, each window being `{left, back}`, the percentage left and the time at which
it comes back, or `null`. `usable` is `false` when another call ran on this computer meanwhile, when a window came back during the
call, or when an end is not known: such a measure says what the account can still carry, never what one call costs. A run record
has it for each of its calls, and a design's record says what was left before its first call to Codex and after its last. The
thresholds are set again once ten runs hold their percentages.

What it does not see: work on another computer with the same account. The account's identifier, which the CLI gives with the
limits, is never written.

## The levels of the calls to Codex

Each call to Codex has one of three levels, each a model and a reasoning effort. They are written in one file,
[`codex-levels.json`](plugins/agent-delivery/skills/fix-issue/codex-levels.json), whose form is `codex-levels.schema.json`:

| Level | Model | Effort |
| --- | --- | --- |
| `critical` | gpt-6.3-astra | high |
| `careful` | gpt-6.2-sol | high |
| `routine` | gpt-6.2-sol | medium |

`review.sh` finds the level itself, without a model, from the call's name and from files. The first line that applies wins:

| Call | Level |
| --- | --- |
| A design, an exploration, a split (`design`, `design-bp`) | `critical` |
| The plan, first cycle | `careful` when its list of files, `plan-files.txt`, touches a critical area, a sensitive area or a protected path; `routine` otherwise |
| An issue breakdown, first cycle | `careful` |
| The diff, first cycle | `critical` when it touches a critical area; `careful` when it touches a sensitive area or a protected path; `routine` otherwise |
| Any second cycle | `critical` when a finding of the first is a P0, or when the diff touches a critical area that no critical call has read; `careful` when a P1 of the first is located in a critical area, or when Codex's first output was invalid; `routine` otherwise |
| The targeted check of the plan | `routine` |
| Any other call, such as the first review of business documents or of a software contract | `critical` |

So a diff that touches a critical area is read at least once by the critical level, whatever the plan announced. A file moved out of an area, and a new
file, count. A repeat has the level of the call it repeats. A list, a diff, a first output or a profile that cannot be read gives `critical`. When the file of levels is missing or
invalid, the call stops (`2`) before anything is sent.

A product says where its risk is, never which model reads it. One optional key of its profile does it, in the form of `sensitive_areas`. Without it, the
sensitive areas are read as critical. An example, with invented values:

```json
"critical_areas": [
  { "paths": ["src/auth/**"], "stake": "who may read and change what" }
]
```

Nobody gives a level, a model or an effort on a command line, neither a person nor an agent. **To change a level, open a pull request here** that changes
`codex-levels.json`, and the first table above, which a test compares with it. A product gets it with the version it pins.

Each call prints one line, `codex: level <level>, <model> at <effort>; rule: <rule>; decided by: <path>`. After an answer, the model that Codex printed is compared
with the one asked, a replacement that it reports (`model rerouted:`) included: `codex: MODEL DIFFERS` or `codex: MODEL NOT PRINTED` says so, and the output is kept all the same. A model that
the account refuses makes Codex unavailable (`6`): the call is not made again, and no other model takes its place.

The calls need a Codex CLI whose `codex exec` has `--effort`; 0.180.0 has it, and says that the former setting, `-c model_reasoning_effort`, is deprecated.
`agent-delivery-report` gives, for each level, its calls, tokens, seconds and blocking findings, and how many of its reviews needed a second cycle.

## The second cycle of the diff review

In the first cycle, both reviewers read the whole diff. In the second, which verifies, the subagent reads it whole again, and Codex reads the
correction. `review.sh version` keeps the version that Codex reads in the first cycle, in the run's scratch directory; `review.sh second` compares it
with the work tree, and builds Codex's input from its own answer (`second-input.sh`). It prints one line, `second: <word>; rule: <rule>; decided by: <what>`:

| Word | What Codex gets |
| --- | --- |
| `same` | Nothing: the work tree has not changed since an approval that left nothing open. Codex is not called, and `decide` takes its first output |
| `correction` | The issue, the maintainer's change of scope, what Codex left open with what the author changed for each point, the difference between the two versions, the list of the files of the whole diff, the output of the verification and the quality rules. It may read the whole change in its copy of the work tree, and still reports a material defect found anywhere |
| `whole` | The same with the whole diff, as before |

It is `whole` when one of these holds:

- Codex's first output was refused, or either reviewer found a P0;
- `main` is another commit;
- the correction touches a file of a critical area, a sensitive area or a protected path that the first diff did not touch, or changes a binary file;
- the diff touches a critical area, and the first call was not made at the level `critical`;
- the correction has more changed lines than half of the first diff's;
- nothing changed, but Codex's first output leaves something open;
- the first version is missing, incomplete, altered or not the tree that Codex read; the versions cannot be compared; the profile or the
  subagent's first output cannot be read.

Nobody gives the word. `review.sh codex` refuses (`2`) a second-cycle input that the script did not build, or that changed since. The level of
the call does not depend on it. The run record keeps the word and the rule of each call (`input`, `input_rule`); after `same` there is no call, so only
the pull request says it. `agent-delivery-report` gives, for `correction` and `whole`, the calls, their median tokens and their blocking findings.

## What follows the pull request

Once its pull request is open, a `fix-issue` run notes it, reports and ends: it waits for no check, and declares no stop any more. The last
lines of its report say where the checks are read, and give the command that reads them without waiting, each failed one with its
annotations, from the repository root:

```bash
<plugin>/skills/fix-issue/pr-checks.sh --now <pull request number>
```

A red check is corrected on the branch, at the maintainer's word, before the merge. It is verified, reviewed and checked before its push, as
the change was. The same session can do it until its duration bound, `minutes_per_run` after it started; past it, a new session does.

The App has no permission on [checks](https://docs.github.com/en/rest/authentication/permissions-required-for-github-apps), and its token
is refused with one more than its list (`identity/README.md`): do not add it. A public repository's checks are read without it;
where GitHub refuses, the command says so in one line. Commit statuses are read only for the checks that are given to it by name.

A stop `reviewer-unavailable` leaves the change uncommitted in the work tree. Its comment says what to repair, and until when
the same session can go on from the refused call: `minutes_per_run` after that session started. Without anyone watching, the dispatcher takes it up again by itself when the reviewer's quota is back.

## What opens a protected path

A `fix-issue` run changes a path of the profile's `protected_paths` only once the maintainer has approved it on the issue. `protected-paths.sh
approved` checks it, without a model: on the files of the plan before its review, on the work tree before the reviews of the diff, and on the
branch before the push. A path that is not open stops the run with reason `decision`, before any reviewer is called, and the run gives the comment to post.
Once it is posted, ask the same session to go on, until its duration bound, or start a new run, which begins from the posted plan. That stop
counts as an attempt.

Two texts open a path, both from the login `logins.maintainer` alone:

- a comment on the issue whose first line begins with `Approved`, `Approval` or `Maintainer approval`;
- the text under `## Scope` of an issue whose author is that login, up to the next heading of that level, its two forecast lines left out.

Each opens the paths that it names in backticks, complete from the root:

| Written | Opens |
| --- | --- |
| `` `docs/orders/process.md` `` | that file |
| `` `docs/orders/` `` or `` `docs/orders/**` `` | all that the directory holds |
| `` `docs/decisions/012-<slug>.md` `` | a file whose name is not known yet: a `<placeholder>` stands for characters of one name, never for a `/` |
| `` `process.md` `` | a file of the root, and no other |

Anything else is taken as it is written: `*` is no pattern, and `**` or `/` alone opens nothing. A quoted line, a code block and a hidden comment open nothing either.
An example, ready to copy:

```
Approved (ADR-ORG-009 §4). This issue may change these protected paths:
- `docs/orders/process.md`
- `docs/decisions/012-<slug>.md`
```

An agent whose token can write may edit a text of the maintainer. GitHub's GraphQL API
[says who edited an issue or a comment last](https://docs.github.com/en/graphql/reference/issues): one last edited by anyone else opens nothing, and the
check names it. Post a new comment then. What the check cannot see: an earlier edit that the maintainer's own later one covers, and what the words around a path
say. "Approved, except" followed by a path opens that path, and an approval of one section opens the whole file for the check; the reviewers judge the rest.
`design-bp` keeps its own approval, `Paths: yes`.

## See where the work stands

`/agent-delivery:board` says, for the current repository, what waits for the maintainer, what can start now with its command, and what is
blocked. `/agent-delivery:board <n>` says it for one issue or pull request, and why; followed by a request in plain words, it says at which
station the request enters and what comes next. From a terminal, with the identity of a [workspace](plugins/agent-delivery/identity/README.md#the-board-the-daily-sheets-and-the-proof-of-a-merge):

```bash
claude-agent board <name> [<n>]
```

Where one identity reads several products, `<plugin>/skills/board/board.sh <clone of a product> <clone of another>` shows them together.

It only reads: GitHub by GET, and the default branch, fetched into a temporary repository, so that no clone changes. What the identity cannot read, such as the checks
of a private repository with an App's token, is said to be unknown, never green. It starts and posts nothing, and a script decides, not a model, except for a request
in plain words. The state is GitHub's alone: a run in progress shows only once its pull request is open. The rules are at the top of `board.sh`, and in `board.jq`.

A product tells how it marks its issues in the optional key `board` of its profile. A mark is a label, an issue type or a value of a
single-select field, so that a repository classified by labels and one classified by native types use the same key:

```json
"board": {
  "feature": "<mark of a feature a Business Process is designed from>",
  "priorities": ["<the most urgent>", "<the next>"],
  "by_hand": "<mark of an issue no agent can do>",
  "headings": ["Goal", "Done when"]
}
```

Without the key, every item is still listed, none is ranked, and no feature is told from other work. Versions before 1.22.0 refuse a profile that has it: the key
and the pin go in the same pull request.

## See each day what is ready to merge

```bash
claude-agent daily <name> [<n>]    # agent-delivery-daily in a session
```

It prints the board, then one sheet for each open pull request that waits for the maintainer. No model takes part, and it only reads. A sheet gives its issue, the risk
class of the paths, the checks, what the record of the run says of both reviews, and what is under "To weigh before merging". It ends with `You may merge on this sheet`,
only when all of these hold (ADR-ORG-020, michaelatsey/saas-btp#548), or with `Read the diff` and each reason:

- the class is 1, 2 or 3, and no path, former names included, is in a sensitive or critical area, by the profile that the default branch holds;
- every check has passed, among them each one that the base branch requires, from the App that it names;
- the second reviewer's last review of the diff left nothing open, the first one read that cycle too, the run declared no stop, and the pull request holds
  one commit, made before the run ended and not replaced since it was opened;
- its body carries no open point, and says `Nothing.` under "To weigh before merging"; it is not a draft.

What cannot be read counts against the sheet: with an App's token, that is every check of a private repository. The run record does not hold what the first reviewer left
open: the sheet says that it deduces it from a run that opened no draft and declared no stop. Dependabot's exception to the class of `.github/` (ADR-ORG-009 §3) is not applied.

The profile's `protected_paths` give the classes of the protected paths alone. The optional key `risk_classes`, of the same form, gives the others; a path that neither names is then
code, class 3. Without the key, the class of such a path is not known, and its diff is to be read:

```json
"risk_classes": [
  { "class": 4, "patterns": ["<the API contract>", "<the database scripts>/**"] },
  { "class": 2, "patterns": ["package.json"] },
  { "class": 1, "patterns": ["docs/**", "README.md"] }
]
```

## After a merge

From a terminal, once the runs of the merge have ended:

```bash
claude-agent after-merge <name> [<n>] 123           # shows what it would do, and writes nothing
claude-agent after-merge <name> [<n>] --post --time "2 review" --time "17:23-17:32 gesture: <what>" 123
```

1. **The proof**, a comment on each issue that the merge closes: the merge commit, the last run of each workflow on it, the last deployment of it to each environment named by the profile's optional key
   `deployments` (`"deployments": ["staging"]`), and each line of "Done when" with the evidence that the pull request gives for it, or `not shown by this command`. The evidence is read in the
   table `| Done when | Evidence |` that `fix-issue` writes under `### Done when`, at the end of "Verification", where a row names its line by its text, word for word; nothing is guessed from the rest. The proof is not posted while a run or a deployment has failed, is not
   finished or cannot be read, nor in the three minutes after the merge or the last run, since a workflow may start another. GitHub gives a run that another workflow started the last commit of the default branch, not the
   one that it is for ([`workflow_run`](https://docs.github.com/en/actions/reference/workflows-and-actions/events-that-trigger-workflows#workflow_run)): one that began as a run of another commit ended is left aside with its deployments, when this commit already has its own run of that workflow. The proof names it, with its result. In doubt it counts.
2. **The maintainer's minutes**, one comment per `--time`, in the form `Maintainer time: <minutes> min, <kind>` of the product's issues convention, which names the kinds. Two times of the day in place of the minutes,
   or a `~` before them, mark the comment `Estimated.`.
3. **The clean-up** of that clone: back to an up-to-date default branch, the merged branch deleted. It is refused, with nothing changed, when there is uncommitted work, an ignored file that the default branch now holds, a commit that neither the
   pull request nor the default branch holds, or an open Claude Code session: the one that would run it counts, hence the terminal.

A second run posts nothing twice, and a proof that a login of the profile wrote by hand counts as posted; minutes noted by hand are not recognised. It merges, approves, closes and creates nothing. It runs with the identity of the
clone: with an App's token, the runs of a private repository cannot be read, so that its proof is shown, and not posted.

## Start the next piece of work

```bash
claude-agent next <name>
```

It opens, after a yes, a session in a free workspace with the command of the first item that the board says can start, and shows before its question [what is left of the second reviewer's quota](#what-is-left-of-the-second-reviewers-quota): see
[the launcher's README](plugins/agent-delivery/identity/README.md#start-the-next-piece-of-work). A product may bound what is under way, in the optional key `launch_limits` of its profile, with one of these or both:

```json
"launch_limits": { "in_progress": 3, "exclusive": ["staging"] }
```

- `in_progress`: how many issues may be under way at once. An issue is under way while a session works on it on this computer, and as long as an open pull request closes it.
- `exclusive`: names of `shared_resources` that one issue at a time may take, by the line `Shared resources (forecast)` of each issue. One that lacks the line is said, and holds nothing back.

Protected paths are read in the line `Code areas (forecast)`: a file, or a directory of which every path is protected, needs the maintainer's [approval](#what-opens-a-protected-path) before the launch. Anything finer is
left to the check that `fix-issue` makes at its plan.

## Go on without anyone watching

`claude-agent dispatch <name>...` starts one item after another, within bounds, and sets aside what needs the maintainer, which `claude-agent daily` then names. An item that the second reviewer's quota interrupted comes back by itself. It runs in an environment that root declared isolated, and refuses any other, where
`--dry-run` says what it would start. `claude-agent dispatch --stop` ends everything. See
[the launcher's README](plugins/agent-delivery/identity/README.md#go-on-without-anyone-watching) and [what the machine needs](plugins/agent-delivery/identity/machine.md).

## See a run while it runs

In a `fix-issue` run, the status line begins with the issue, the step, its review cycle when there is one, the minutes since that step
began and the attempt out of its limit; then comes what it gives outside a run:

```
#289 · 7 review c2 12 min · attempt 1/3 · context 210k · Opus 5.6 · est. $14.5 · 63 min
LOOP 3x fails: dotnet test · #289 · 6 verify 25 min · attempt 1/3 · context 210k
```

`context` is the size of the conversation at the last request, in tokens, as Claude Code gives it (`context_window.total_input_tokens`,
[Status line](https://code.claude.com/docs/en/statusline)). It is not shown before the first request. A line that would pass 100 columns loses the model first, then the cost, then this size.

The step is observed, never declared: a hook reads the tool calls of the session once they are done
([PostToolBatch](https://code.claude.com/docs/en/hooks)), in the background, so that no call waits for it. The agent is told nothing, and a
subagent's calls move nothing. A step that nothing shows is not guessed: the line keeps the last one seen.

| Step | Shown as | What shows it |
| --- | --- | --- |
| 1 | read | `/fix-issue` was typed |
| 2 | plan | `run-plan.sh`, `design-checks.sh`, `protected-paths.sh` on the files of the plan, `review.sh` on a plan, whose files give the cycle; `plan-targeted` for a targeted check |
| 3 | branch | `git switch` or `git checkout` to a branch other than `main` |
| 4 | change | the first edit in the work tree on that branch, or a work tree that a command has left changed |
| 5 | tests | nothing: writing a test and writing the change are the same event, so the line stays at step 4 |
| 6 | verify | `profile.sh verify`, `verified-diff.sh record` |
| 7 | review | `protected-paths.sh` on the work tree, `/code-review`, `security-pass.sh`, `review.sh` on a diff, whose files give the cycle |
| 8 | commit | `git commit` |
| 9 | push | `git push`, `git rebase`, `protected-paths.sh` on the branch, `gh pr create` |
| 10 | opened | `pr-checks.sh --opened`, or the form that waited, before 1.34.0; `stopped (<reason>)` once `declare-stop.sh` has posted a stop |

`LOOP` warns the maintainer, and nobody else: it refuses no call and stops no run. It says what repeats and how many times, and goes away when the
run moves on. Each signal is computed from the calls, and raised at the third time:

| Signal | It counts | It does not count |
| --- | --- | --- |
| `fails` | the same command fails, with nothing done since that could change its result | a suite run again after an edit or another command; a wait for a lock, a time or the CI |
| `refused` | the same refusal by a guard or a bound, in one step | refusals for different reasons, or a second try |
| `back and forth` | a file goes again from one content to another, as it did before | a change taken out once to see a test fail, or several different ones |

Replayed on the 121 past `fix-issue` runs whose transcripts were on the maintainer's computer on 2026-12-24, this would have warned in one run, for three
refusals in a row by the duration bound, rightly. What it does not see: a failure that a command hides, as in `dotnet test | tail`, one of a command left in the
background, a file that a command rewrites, and a run that changes something each time without getting closer.

The run record holds the steps, each with when it began (`steps`), and the alerts, with their kind and count (`alerts`), never the text of a command. A record without
these keys was made by a version that did not measure.

## Measure what a session spent

On the computer that ran it, without a model, and without writing anything:

```bash
agent-delivery-tokens [--json] [--from <epoch>] [--to <epoch>] [--top <n>] <session id | transcript.jsonl>
```

It reads the session's transcript, in Claude Code's own directory, and gives, for each step of `fix-issue` and for each subagent, the requests and their input,
cache read, cache write and output tokens; then what entered the context, by tool, and the largest results, with how many requests carried each. It prints numbers, and names of
tools, known programs, scripts, subagents and models: never a text of the transcript, a path or an argument, and it writes no file. A session without `fix-issue` is one step, `session`.

The run record holds the same totals under `claude_tokens`: `models`, `steps`, `subagents`, `context_first`, `context_peak` and `compactions`; `null` when the transcript could not be read,
never zero. A request counts for the last step that its own commands show, so that a step may begin one request away from its `began_at` in `steps`. Claude Code writes the transcript
"asynchronously" ([Hooks](https://code.claude.com/docs/en/hooks)): the last request of a run may be missing. Three things to know when reading the numbers: a cache write for an hour costs 2 times an input token, a
cache read 0.05 times with Opus 5.5 and 5.6, an output token 5 times ([Pricing](https://platform.claude.com/docs/en/about-claude/pricing)).

### What enters the context

"Claude Code sends your full conversation with every request" ([Costs](https://code.claude.com/docs/en/costs#why-usage-climbs-in-a-long-session)), and after a compaction it keeps "the first 5,000 tokens" of a
skill ([Skills](https://code.claude.com/docs/en/skills#skill-content-lifecycle)). So each `SKILL.md` of this plugin is under 12,000 bytes, the plugin's path written in full: 5,000 tokens at the 2.4 bytes per token
measured on three sessions. The rest is read at its step, and read again after a compaction. `tooling.test.sh` holds that size, and that each file named exists.

`fix-issue` also sends long outputs to a file. Claude Code's setting `bashOutputMaxChars` does it for every command, but it "sizes the inline ceiling and the read-back window together", and a
command that fails is shown from that window "with no file path" ([Output limits](https://code.claude.com/docs/en/tools-reference#output-limits)): a low value can hide the failure of a long test run. This plugin does not ask for it.

## Measure how runs follow the skill

From the product's work tree, without a model, and without writing anything on GitHub:

```bash
agent-delivery-report fetch --since 2026-12-15 --out <traces.json>
agent-delivery-report report [--json] <traces.json>
```

`fetch` saves the comments `Run record:`, `Run plan:` and `Run stopped:` of the profile's two logins, and the pull requests that the records name. `report` reads that file
alone, and the same file gives the same report. For each rule of `fix-issue` that these traces can prove or refute, it gives its section, how many runs followed it, how many did not
and which ones. What a record lacks is "not measured", never a failure, and a trivial change is not a run without a plan. It lists the rules that no trace shows, with what it
would take, then gives the runs of the period: outcomes, reasons of the stops, review cycles, the median minutes, Codex tokens and estimated cost, and what each [level](#the-levels-of-the-calls-to-codex) of the calls to Codex cost and gave.

Two limits. The rules are those of the installed version, while the runs may have followed an earlier one. A pull request is read as it is when it is fetched, so that an edit made
since then, by the maintainer for instance, is read as the run's.

## Design a decision

```
/agent-delivery:design <issue number | brief file | directory of a design on hold> [local | structural]
```

Only a person starts it: a design costs 200,000 to 400,000 Codex tokens. It changes no file of the
repository. The session writes a brief, whose observable end state the maintainer gives when the sources
do not. Claude and Codex each answer it without knowing of the other; the facts that can change a choice
are checked; one proposal takes the best of both; Codex gives a verdict on each choice of that exact
version, identified by its sha256. A defect that leaves the approach standing becomes a check. At level
`structural`, a choice whose approach fails is revised once and judged once more. At
most four model calls at level `local`, which has no revision, and six at `structural`, plus one repeat
of a refused output for each call.

Each choice ends `signed`, with its checks (`V1`, `V2` ...); `maintainer`, with a question that only the
maintainer can answer, and checks that hold once it is answered; or `open`. The record is posted on the
issue as two comments, or printed when there is none. The first begins with
`Design record: <signed|partial|open>` and holds the decisions and the checks; the second, `Design record
details`, holds the rejected options, the evidence, the assumptions and what would reopen it. If either
is too long for a comment, nothing is posted.

### A design on hold

When Codex is unavailable, at its usage limit for instance, and gave no answer, the design is not lost: it is on hold. The session
stops, and gives what Codex reported, with the time of the reset when there is one, the calls already done, and the
line to type once Codex is back:

```
/agent-delivery:design <the design's directory>
```

It works in a new session, or in the same one while its `minutes_per_run` allows. The design goes on from the call that got no answer,
which is not counted; no accepted call is made again. Only the maintainer takes a design up: the session never asks Codex
again by itself. When it is the last verdict that is missing, the maintainer may also have the record at once, on the first version.
A call that Codex answered before its error, or that exceeded its bound, still ends the design as before.

The brief, the facts and the outputs must be those that were accepted, and the clone must be on the design's commit. When
`main` has moved, the command changes nothing and says how to go back: `git switch --detach <SHA>`, in a clean clone.

A design is kept in `~/.local/state/agent-delivery/designs/<owner>__<name>/<issue or brief>-<date>-<random>/design`
(`AGENT_DESIGNS_DIR` or `XDG_STATE_HOME` moves it): a scratchpad and `/tmp` may be emptied while it waits, and the repository
must not change during a design. The directory above `design` belongs to that design alone, with the inputs of the Claude
designer. Nothing removes it. Once the record is posted, or the design given up, look at it, then remove it:

```bash
rm -r ~/.local/state/agent-delivery/designs/<owner>__<name>/<issue or brief>-<date>-<random>
```

Claude Code asks before it reads or writes there, since it is outside the working directory. To read without
being asked, add the path to [`permissions.additionalDirectories`](https://code.claude.com/docs/en/permissions).

### Implement its checks

An issue that implements some of these checks says so on a line of its body, and `fix-issue` then
verifies them on the diff like its other obligations:

```
Implements design: <URL of the record's first comment, or path of a tracked file>, checks V1, V2
```

Each Codex call is bounded by the profile's `minutes_per_codex_review`; the profile's format does not
change.

## Design a Business Process

```
/agent-delivery:design-bp <issue number>
```

Only a person starts it. The issue holds a feature in a few sentences; the result is one pull request for each
Business Process, with `process.md` and `acceptance.md`, which the maintainer merges. A business rule comes from an active
source or from one of the maintainer's answers, never from a model. Start the same command again after each
answer: a script reads GitHub and `main`, and prints the mode.

| Mode | When | What the run does |
| --- | --- | --- |
| `explore` | No decision file is posted | Triage; [the foundations](#the-foundations); the split (below); two independent explorations, Claude's and Codex's; one decision file on the issue, with at most eight questions |
| `waiting` | A foundation is missing, a question has no answer, a proposed choice is refused or questioned without other words, or the pull request waits to be read | Names it, and ends |
| `write` | Every question of the series is answered, no pull request is open | Ends at once if a question left is still unanswered (below). Otherwise the documents and their trace, a check without a model, at most two review cycles, one pull request |
| `revise` | The maintainer asked for a change on the pull request | Those changes, one review cycle, one commit |
| `done` | Both documents are validated on `main` | Goes on to the software contract (below) |

Whether a feature is one process or several is never asked. Claude and Codex each propose a split without knowing of the
other. When both see one process, that is the split. Otherwise Claude writes a common version and Codex gives one verdict on it; a defect,
which must have a source, is corrected or answered once, then judged once more. What still stands is checked at its source by the
session, and a script gives the result: at most three calls to each model, plus one repeat of a refused output for each call. A call
that fails does not stop the split. Several processes are recorded in one comment, `BP split: <n> processes`, which asks nothing. The issue
keeps the process of its own goal. For each other one, the run uses the open issue that carries it already, whoever opened it: it links it, names it in
the record and leaves one comment there, and changes nothing else of it. When there is none, it opens one after the product's issues convention. It goes on
with the first that depends on no other. To have it split again, the maintainer comments on that issue, before its decision file, with
`Split:` and their own words. The issues of a process that is dropped stay open, named for them.
Until the new split is recorded, an issue that comes from the contested one is not designed, unless its decision file is already posted.
On the same condition, an issue that the last split does not name is not designed on its own: `mode` names the issue that was split, where the
next run names it again, or the maintainer closes it.

The decision file also holds small choices, P1, P2 ..., proposed instead of asked: nothing that touches a right, security,
money, personal data or a legal duty. `P2: <their own words>` changes one; one left without a word, or agreed to
(`P2 ok`), stands, and the merge validates it. Anything else said of one, `P2 no` or a question, waits for an answer in the maintainer's own words.

The maintainer answers in a comment on the issue, for example `Q1 a, Q2 b, Q3: only the owner`, with `Paths: yes` on
a line of its own to approve the protected paths that the file names. Only the login `logins.maintainer`
is read. An answer that is missing, or that names no option and has no text of its own, leaves the question open. So does a
range: `Q1-Q4 a` answers none of the four, each is answered on its own.

There are at most two series of questions. When a business question is still open after both, the run posts it on
the issue and ends. One comment of the maintainer there, in their own words, settles it or cuts the scope; until
then a new run names the question and ends before any review.

A rule's source is an active document, an answer, or the maintainer's exact words: in the issue's body when that login wrote it, in the body of
the issue whose recorded split names this one, on the same condition, or in
a comment on the issue after the first decision file, quoted lines excluded. The agent's own words are never a source.

It needs one key in the product's profile, optional for everything else. Without it, `design-bp` stops
and names it. An example, with invented values:

```json
"business_process": {
  "directory": "docs/processes",
  "domain": "docs/domain",
  "situations": ["no network", "a parcel that arrives late", "two people acting at once"],
  "forbidden_terms": ["PostgreSQL", "REST", "webhook"]
}
```

`situations` are examined by both explorations of every feature, besides five misuses: acting for somebody else, outside one's right, after
a right was withdrawn, on another company's data, by repetition. A misuse that is kept is a situation like the others, whose scenario says what
is refused and what stays unchanged; one that brings no new behaviour is out, with its reason. `forbidden_terms` may not appear in the business documents, whatever their case.

### The foundations

After the triage and before any design, the run says whether what the product has is enough to carry the feature: a provider, storage, security, cost, a
quota, a shared component. The session answers alone: no model is called, and nothing is asked. A script checks the form of the answer, and that `main` holds each
path. The answer is one of two:

- **What exists is enough**: each foundation that the feature needs, reused, or extended with why reuse does not do, with its paths. Nothing is posted; the
  decision file shows it under "What it stands on".
- **Something is missing**: the run posts `BP foundations: <n> missing, the design waits`, and ends. Each line says what is missing, what was looked at, and the one thing that
  it needs: an issue, by its number or by the title of one to open, or a decision. How to make it is not said there: `/agent-delivery:design` designs it. GitHub marks the
  feature as blocked by each issue named.

An absent business rule is no foundation: it is a question of the decision file. A later step that finds a foundation missing, in the documents or in the contract, comes back to this one,
and its record makes that mode wait too. A line that names an issue by its number waits until that issue is closed. A comment of the maintainer with a line that begins with
`Foundations:` and their own words, without a question, settles the whole record: what was decided, which issue carries it, or that the feature goes without. No other comment does. Start the command again then: it looks at the foundations again, and goes on where it was. The agents never take a blocked-by link off: to do without
an issue named, say so on the feature and take off its link.

The [board](#see-where-the-work-stands) shows it, from the record and without a model: `waits for a foundation: storage, #12`, under "Blocked", or under "Waits for you" when a line has no issue.

### The software contract

Once both documents are validated on `main`, the same command writes `contract.md`, in one pull request of its own. `mode` adds a line, `contract:`,
read from GitHub and `main` alone:

| State | When | What the run does |
| --- | --- | --- |
| `write` | Nothing is asked, or all of it is answered and approved | Settles each technical question, designs the structural choices, posts one request, writes, checks and reviews the contract, opens the pull request |
| `waiting` | A question has no answer, a file is not approved, a report is not settled, or the pull request waits to be read | Names it, and ends |
| `revise` | The maintainer asked for a change on the pull request | Those changes, one review cycle, one commit |
| `validated` | The contract is validated on `main` | Names the next step, the breakdown into issues |

Each technical question that the decision file left to the contract, and each that the documents raise, is settled once: by an active decision, by the
existing code, by an ordinary choice that the review judges, or by a structural choice that Claude and Codex design first, all in one design made by the
scripts of `/agent-delivery:design`. The comment `BP contract: ...` on the issue records it. It asks the maintainer only what is theirs: a rule, two decisions that
contradict each other, an irreversible or serious security consequence, spending, a protected path. A choice of technique is refused there.

For a new process, the decision file asks for `contract.md` with the two documents: one `Paths: yes` approves all three. A decision file
posted by an earlier version did not name it, and stays readable: the request then asks for it.

A process validated before this version, or whose issue holds no decision file, gets its contract the same way: from the issue that the header of its documents
names (`issue: 7`), or from an issue that asks for it. A contract that exists is changed, never written anew. A process whose contract cannot meet a scenario, or whose documents
contradict each other, is reported in `BP blocked: ...`, which the maintainer settles in their own words there, or by a change to the documents.

`check-contract.sh` checks, without a model: the header and each reference of `applies`; one guarantor and one proof, once, for each scenario and each invariant;
the identifiers cited; each technical question; the numbered sections, none of which an existing contract may lose; the client's marks; the paths. It does not check what one
product alone decides: the titles of the sections, the names of the proof levels and of the clients, whom `validated_by` names. From a product's work tree, it reads a
contract as it stands and writes nothing:

```bash
<plugin>/skills/design-bp/check-contract.sh --read BP-001
```

## The code areas of an issue

Two runs that work side by side, and change the same place or take the next number of the same series, cost a rebase or a lost
attempt. Each issue derived from a contract says where it is expected to work, in two lines of its `## Scope`:

```
- Code areas (forecast): `src/orders/create.cs`, `src/billing/**`, `src/returns/**` (new)
- Shared resources (forecast): migration-number, staging
```

They are in Scope because it says what the issue covers, every agent reads it before it plans, and a line there adds no heading. An
area is a path from the root, a directory being all it holds, or a glob with the profile's syntax; `(new)` follows one that does not exist yet, a new directory being written `src/returns/`.
`none` is written, never left out. It is a forecast, not a permission: it opens no protected path, and a run that needs another file goes on as
the rest of the Scope allows.

A shared resource is what two issues cannot take or change at the same time although their areas differ, or that nearly every issue changes: the next
number of a series, a generated file, a lockfile, an index, one test environment. Only the product knows them: its profile names them, with their paths when they
have some. An example, with invented values:

```json
"shared_resources": [
  { "name": "migration-number", "what": "the next number of a database script", "paths": ["db/scripts/**"] },
  { "name": "lockfile", "what": "the lockfile of every package", "paths": ["pnpm-lock.yaml"] },
  { "name": "staging", "what": "the one test environment" }
]
```

Two commands read the lines, without a model, from the product's work tree. They never write to GitHub, and never pick an order:

```bash
agent-delivery-areas check <breakdown directory>
agent-delivery-areas conflicts [--json] <breakdown directory> [<issues.json>]
gh issue list --state open --limit 1000 --json number,title,state,body,blockedBy > <issues.json>
```

- `check` refuses (exit `8`) a new sub-issue without its two lines or with another form; a path that does not exist and is not said to be new, and the reverse; an area
  that covers more than half of the tracked files; a resource that is not declared; one whose paths an area covers, and that is not named. Without the profile's key, it checks the form and the areas, and
  says that no resource is declared.
- `conflicts` names each pair of open issues that overlaps, by an area or by a resource, with what they share, unless one waits for the other, directly or
  through others, as `blocked_by` says between issues. Two features that wait do not count: their sub-issues get started together all the same. An overlap refuses nothing (exit `0`): some are right, and the answer is to work one after the other. `--json` gives the same
  to a program; the header of [`issue-areas.sh`](plugins/agent-delivery/skills/fix-issue/issue-areas.sh) describes it.
- An issue that exists and has no such lines is `unknown`, never without conflict. So is one whose lines cannot be read, in `conflicts`.

What it does not see: a file that nobody forecast. No overlap is not a proof that two issues can run together. On ten closed issues of
michaelatsey/saas-btp, forecasts written without the diff covered 71 % of the files changed from the first body, and 80 % from the body at the start of the work.
The pull request that adds this section gives the detail and its limits.

The breakdown is written by the product's own skill. What `/deliver-bp` adds to its `SKILL.md`, ready to be copied:

> At step 4, end the Scope of each new sub-issue with its two lines, `- Code areas (forecast): ...` and `- Shared resources (forecast): ...`, in the form that the plugin's README gives:
> take the paths and the owners that the contract names, then look in the repository for the tests, the generated files and the guides that change with them, and write `none` when there is none.
> At step 5, run `agent-delivery-areas check <scratch>/breakdown` after `$D check`, correct the breakdown until it exits `0`, then run `agent-delivery-areas conflicts <scratch>/breakdown` and add both
> outputs to each reviewer's input. The reviewers look at whether an area is as narrow as the contract allows, whether a place or a resource that the work needs is missing, and whether an overlap hides a missing dependency.

## Security in a delivery

A product may name its sensitive areas in its profile. An example, with invented values:

```json
"sensitive_areas": [
  { "paths": ["src/auth/**", "db/policies/**"], "stake": "who may read and change what" },
  { "paths": ["src/billing/**"], "stake": "what a customer pays" }
]
```

When the diff of a `fix-issue` run touches one, a file moved out of it included, one subagent, `agent-delivery:security`, reads that diff after
`/code-review` and before the agreement review, and looks for paths from something an attacker controls to a harm. What the change introduces is fixed
in the run, then read once more, never twice. When the diff touches none, or the profile has no such key, `security-pass.sh` says so and no
model is called. Codex is not called for it. It is no audit, and no penetration test: finding nothing proves nothing.

Whoever finds it, a weakness that `main` holds, or that a change leaves open, is not published. It is written outside git, in
`~/.local/state/agent-delivery/withheld/<owner>__<name>/` (`AGENT_WITHHELD_DIR` or `XDG_STATE_HOME` moves it), one file a point, and the maintainer reads it in
the conversation. In public the run says only "A point of this run waits for the maintainer." `withheld.sh` checks each text before it is posted,
and the run guards check commits, pushes and `gh` commands. **Delete the file once the weakness is fixed or refuted**: until then its title, quotes and
line are refused in every run of that repository on the machine. A private repository is not concerned: GitHub is asked, and no answer means public.

What the check does not do: recognise the same point in other words; read a quote in the lines that a push adds, which `main` may hold; see what a
script of the product posts by itself, or a program other than `gh`; look at the output of the CI. A skill of the product that posts checks its text with
`agent-delivery-withheld check <file>`: exit `15` is a refusal, `2` a text that could not be checked.

The check takes about 3 seconds for 1 MB. After 25 seconds (`AGENT_WITHHELD_SECONDS`) it gives up and refuses, and says so: a text is then made
shorter, and a push is left to the maintainer.

## The quality rules a diff touches

A run that a rule blocks can make it pass by loosening it. The files that hold these rules are not protected paths: most of their changes are
ordinary, and a protected path stops every run. Instead, `diff-focus.sh` reads the diff before the agreement review of step 7, without a model, and lists:

- each changed file that the profile names as holding quality rules, new, renamed or deleted ones included, with its changed lines;
- in any other file, each added line that silences a rule or takes a test out of the run, in C#, MSBuild files, TypeScript, JavaScript, shell, YAML,
  `.editorconfig` and `package.json`: `#pragma warning disable`, `NoWarn`, `eslint-disable`, `@ts-ignore`, a test skipped or made exclusive, for instance;
- each test file deleted, or renamed so that no test runner takes it.

It refuses nothing and stops nothing. Both reviewers get the list. A loosening that the issue does not ask for, and that the code could avoid, is a blocking
finding; a narrow suppression with its reason beside it, a rule made stricter or a file changed for another purpose is not one by itself, and the
reviewer says which it is. The pull request names the files in one line, under "To weigh before merging".

The same script picks what the reviewers look at, from the files of the diff: silent failures, tests, database, accessibility. Each topic is one text of 12
lines at most in `skills/fix-issue/topics/`, given to both reviewers only when a changed file calls for it. It adds no call, no reviewer and no cycle, and changes nothing of what
blocks. What the product's `AGENTS.md` or `CLAUDE.md` says prevails.

One key of the profile gives the paths of each topic, and those of the quality rules. Each topic is optional. An example, with invented values:

```json
"review_topics": {
  "quality-rules": [".editorconfig", "**/eslint.config.js", "tests/architecture/**"],
  "silent-failures": ["src/**"],
  "tests": ["tests/**", "e2e/**"],
  "database": ["db/scripts/**", "src/**/persistence/**"],
  "accessibility": ["src/ui/**"]
}
```

What the list does not see: a test taken out of a file that stays; a rule loosened in a file that the profile does not name, in a form that the script does not know; a
suppression that moves within its own file, which is only counted. It reads each line alone, so that a line of a string or of a comment that spans several lines may be listed for nothing.

## The technology a change is written in

A session writes a framework from memory, and its memory is of another version. When a product says which technologies it uses, a `fix-issue` run gets a
short guide for each one that its change touches, before it plans: the choices that cost speed or security, the question to answer for each, and the pages of the
documentation that the installed package holds, by their real path. The guide holds no rule of the framework and no ceiling: the documentation of the installed
version says the first, the product's `CLAUDE.md` and `AGENTS.md` the second. The plan says what was chosen, from which page, with the lines quoted. The decision is
[ADR-ORG-021](docs/decisions/ADR-ORG-021-a-session-gets-the-knowledge-of-the-technology-it-writes.md). An example, with invented values:

```json
"technologies": [
  { "name": "nextjs", "root": "web", "paths": ["web/**"], "measure": "pnpm --dir web run measure" }
]
```

`name` is that of a guide of `skills/fix-issue/technologies/`: `nextjs` is the only one yet. `root` is the application whose `node_modules` are read, `paths` its files, `measure` the one
command that shows the result. Two applications are two entries.

`technology.sh` finds what a change touches three times: from the places where the work is expected, before the plan; from the files of the plan; from the work tree,
at step 6. What is found late is given all the same, the plan and the code are reworked, and both reviewers are told. They get a text of their own, where to look and
never what blocks; `review.sh mark` refuses an input that lacks it, even when the profile is lost during the run. After a compaction, a hook puts the same text back in the conversation, or says what is missing and how to get it back.

### What a change weighs

A run measures before its first change, on the untouched branch, then at every step 6. The tooling knows no page and no ceiling: the command `measure` builds for production,
chooses the pages, and compares. What it must do:

- it runs from the root of the repository. On its **standard input** it gets the files concerned that `paths` matches, one a line, complete from the root; a file may
  not exist, deleted or still to come. Nothing is added to the command itself;
- it prints, each alone on its line, `measure: {"what": "/sign-in, scripts", "value": 190, "unit": "kB", "ceiling": 200}` for each value, or the single line `measure: no-page` when
  no page is affected. The four keys, no other; a value and a ceiling of zero or more; one line for each pair of `what` and `unit`. Its other lines are left aside;
- it exits `0` when no value is above its ceiling and `1` when one is. Any other exit is a failure;
- it leaves the work tree as it found it, but for ignored files.

`what` and `unit` are published in the pull request. They hold no `|`, backtick, `<` nor `>`, and no path of the computer, which is the actual root of the repository, the home directory or the
scratch directory of the run: a page named `/home` is accepted, and so is one under `/app` when the repository is there and holds nothing of that name.

A ceiling passed, a failure or an answer of another form fails step 6. A first measure that is missing is shown as `not measured`, with its reason, and stops nothing. The table goes with the commit
of the first measure to both reviewers and in "Verification", beside one line on the errors of the development server. A step 6 that begins takes the earlier table back, so that
`verified-diff.sh`, `review.sh mark` and the check of the body refuse it.

The run record holds, under `technologies`, one entry for each installation given, in the order in which they were found: `name`, `version`, `guide_sha256`, `bytes` (what the delivery put in the
conversation), `step`, `late`, `restorations` and `measures`, the counts `runs`, `before`, `after` and `over`. Two entries of one name are two applications. It holds no command, no page and no
path. `[]`: the selection was verified, and is empty. `null`: not known, because the state of the run is missing, cannot be read or was begun again, or because
nothing was given while the selection was refused or held a technology that could not be given. No key: nothing was declared, or the version did not
record it.

What a product needs first:

- the package installed where a run works, before it starts, and at a version whose package holds its documentation: Next.js 16.2 or later;
- the measuring command, which the key asks for and which must do what is said above from 1.33.0 on, and the product's own ceilings, in its `CLAUDE.md` or `AGENTS.md`;
- the pin at 1.32.0 or later, in the same pull request as the key or before it.

When a run stops on it: a package that cannot be read is installed once, then the run stops with the reason `failure`; a rebase that brings another technology into the change
stops it with `main-moved`, before the branch leaves the computer. A text over the 10,000 characters that a hook can give back is refused before the plan (exit `7`): give the
applications shorter paths, or declare fewer of them for one change, and say so in an issue of this repository.

What is not guaranteed: that the session lists the right places, which the plan's files, then the work tree, catch; that it follows what it read, which the reviewers judge.

## Enable it in a product

One pull request in the product's repository.

1. `.claude/settings.json` names the marketplace at a commit and enables the plugin:

   ```json
   {
     "extraKnownMarketplaces": {
       "atseandco-agents": {
         "source": {
           "source": "github",
           "repo": "atseandco/agent-delivery",
           "ref": "<full 40-character SHA of a commit on this repository's main>"
         }
       }
     },
     "enabledPlugins": {
       "agent-delivery@atseandco-agents": true
     }
   }
   ```

   A SHA in `ref` needs Claude Code 2.1.324 or later
   ([marketplace reference](https://code.claude.com/docs/en/plugins/marketplace-reference#fields-by-type)).

2. `.claude/agent-profile.json`, the product's profile, format `agent-profile/1`: the repository, the
   agent's and the maintainer's logins, the decisions index, the issues convention, the protected
   paths, the verification rules and the run bounds; `business_process`, for `design-bp`, `sensitive_areas`, for the [security pass](#security-in-a-delivery), `critical_areas`, for the [levels of the calls to Codex](#the-levels-of-the-calls-to-codex), `shared_resources`, for the [code areas](#the-code-areas-of-an-issue), `review_topics`, for the [quality rules and the topics of a review](#the-quality-rules-a-diff-touches), `risk_classes`, for the [daily sheets](#see-each-day-what-is-ready-to-merge), `deployments`, for the [proof of a merge](#after-a-merge), `launch_limits`, for the [next piece of work](#start-the-next-piece-of-work), and `technologies`, for [the technology a change is written in](#the-technology-a-change-is-written-in), are optional. The header of
   [`profile.sh`](plugins/agent-delivery/skills/fix-issue/profile.sh) describes every key;
   `profile.sh check`, run in the product's work tree, names each key at fault. A run stops at
   step 1 when the profile is missing or invalid.

3. `.claude/settings.json` also holds the status line, which runs `run-record.sh statusline` from the
   installed copy of the pinned version:

   ```json
   {
     "statusLine": {
       "type": "command",
       "command": "\"${CLAUDE_CODE_PLUGIN_CACHE_DIR:-$HOME/.claude/plugins}\"/cache/atseandco-agents/agent-delivery/<version>/hooks/run-record.sh statusline",
       "refreshInterval": 30
     }
   }
   ```

   `<version>` is the `version` in `plugins/agent-delivery/.claude-plugin/plugin.json` at the commit
   that `ref` pins. Claude Code copies a marketplace plugin into `cache/<marketplace>/<plugin>/<version>/`
   under its plugins root, which is `~/.claude/plugins` unless `CLAUDE_CODE_PLUGIN_CACHE_DIR` sets
   another ([Plugin loading reference](https://code.claude.com/docs/en/plugins/loading#find-plugins-on-disk),
   [Environment variables](https://code.claude.com/docs/en/env-vars)); the command runs in a shell,
   which expands the variable ([Status line](https://code.claude.com/docs/en/statusline)). `ref` and
   this version move together, in one pull request of the product: otherwise the status line runs the
   copy of another version, which Claude Code removes 14 days after an update
   ([Cleanup of previous versions](https://code.claude.com/docs/en/plugins/loading#cleanup-of-previous-versions)).
   `refreshInterval` runs it again every 30 seconds, besides Claude Code's own events
   ([Status line](https://code.claude.com/docs/en/statusline)): without it, the minutes shown stand still while a run waits, for a reviewer for
   instance. They are whole minutes, so a shorter interval shows nothing more. One refresh takes about 13 ms, reads one small local file, and calls neither git nor the
   network. With it, a session that ends without its `SessionEnd` hook has its run recorded as ended at its last refresh, idle time included, as one that ends normally does.
   Without the status line, a run record carries no cost, recorded as not read, never as zero
   ([ADR-ORG-016](docs/decisions/ADR-ORG-016-one-agent-tooling-and-a-profile-per-repository.md), §6).

4. `.gitignore` ignores `.claude/logs/`, where the hooks keep their state, and `AGENTS.md` at the root
   says what makes a review finding blocking: both reviewers apply it.

5. `.github/pull_request_template.md`: when the product has none, copy
   [the plugin's reference](plugins/agent-delivery/templates/pull_request_template.md), then adapt it
   freely. Only the headings named in [What a product must hold](#what-a-product-must-hold) are
   required. Nothing synchronises the copy afterwards.

6. Before opening the pull request, [check the product against the pinned
   version](#check-a-product-against-a-version).

Then, once in each clone of the product: open Claude Code, accept the workspace trust dialog, so that
the marketplace is registered, and run

```bash
claude plugin install agent-delivery@atseandco-agents --scope project
```

Enabling a plugin in a repository's settings does not install it
([Require plugins per repository](https://code.claude.com/docs/en/plugins/org#require-plugins-per-repository)).

## What a product must hold

`profile.sh files` checks all of it, and names each missing file or heading. Step 1 of `fix-issue` runs
it: a run stops there with the reason `setup`, which is not counted as an attempt, and the maintainer
fixes the repository.

| Required | First required by |
| --- | --- |
| `.claude/agent-profile.json`, valid (`agent-profile/1`) | 1.0.0 |
| The `instructions` file of each `verification` rule of the profile | 1.0.0 |
| `.github/pull_request_template.md` | 1.3.0 |
| `AGENTS.md` and `CLAUDE.md`, at the root | 1.3.0 |
| The profile's `decisions_index` and `issues.convention` files | 1.3.0 |
| The headings `## Verification`, `## Review` and `## Closing` in the pull request template | 1.5.0 |
| For `design-bp` only: the profile's key `business_process`. `profile.sh files` does not ask for it | 1.6.0 |
| For `design-bp` only: an agent's token that may open issues, and set their labels, type, parent and dependencies; `issues.labels` that allows the labels which the issues convention gives to a Business Process. What is refused is named, and does not stop a run | 1.7.0 |
| Nothing new. The App's permissions stay as they are: where they do not let the run read a pull request's checks, it says so and goes on. A skill of the product that applies the "Agreement review" section gets the repeat with it, and finds files named `<call>.refused.*` beside the usual ones | 1.8.0 |
| Nothing new. For `design-bp`, the agent's token also comments on an issue that existed before the split, with the permission it already uses to comment | 1.9.0 |
| Nothing new, and `AGENTS.md` does not change: the reviewers learn the place and the quote of a blocking finding from the schema and from the plugin. A skill of the product that applies the "Agreement review" section starts both reviewers together with it | 1.10.0 |
| Nothing new, and `AGENTS.md` does not change: the input of a targeted check says what that call is. The pull request template does not change either. A skill of the product that applies the "Agreement review" section keeps its decisions: `settle` is given at the plan review only. A reader of the run records may meet a call whose `step` is `plan-targeted` and whose `cycle` is `null` | 1.11.0 |
| Nothing: `sensitive_areas` is optional, and without it no security pass runs. **An earlier version refuses a profile that has it**: add the key in the pull request that moves the pin to 1.12.0 or later, never before, and take it out in one that moves the pin back. A `SECURITY.md` that says how to report a weakness in private is advised. A skill of the product that posts by itself checks its text with `agent-delivery-withheld` | 1.12.0 |
| Nothing new: the profile, the template and the App's permissions stay as they are. For `design-bp`: a product whose contracts are numbered `## 1. Title`, with one table row for each scenario and invariant, begun by its identifier, passes the check as it is; `check-contract.sh --read` says so beforehand | 1.13.0 |
| Nothing: `shared_resources` is optional, and issues without the two lines are worked on as before. **An earlier version refuses a profile that has the key**: add it in the pull request that moves the pin to 1.14.0 or later, never before, and take it out in one that moves the pin back. The product's own skill writes the lines: see [The code areas of an issue](#the-code-areas-of-an-issue) | 1.14.0 |
| Nothing. In the status line, `"refreshInterval": 30` is advised: see [Enable it in a product](#enable-it-in-a-product). The run record has two more keys, `steps` and `alerts`: a product that documents its format may add them | 1.15.0 |
| Nothing: `review_topics` is optional. Without it, the suppressions and the deleted tests are still listed, no file is one of rules, and no topic is picked. **An earlier version refuses a profile that has it**: add the key in the pull request that moves the pin to 1.16.0 or later, never before, and take it out in one that moves the pin back. `AGENTS.md` and the template do not change | 1.16.0 |
| Nothing in the repository, and no new permission of the App: the check reads the issue and its comments through GraphQL. **Approvals are now read by a script**: a comment that approves a protected path begins with `Approved`, `Approval` or `Maintainer approval`, and names each path in backticks, complete from the root. An approval in other words, or a file named without its directory, no longer opens anything: see [What opens a protected path](#what-opens-a-protected-path) | 1.17.0 |
| Nothing. The clones are updated by `identity/claude-agent-update.sh`: see [Update it in a product](#update-it-in-a-product) | 1.18.0 |
| Nothing. A design of `/agent-delivery:design` is now kept under `~/.local/state/agent-delivery/designs/`, and one whose Codex call got no answer can be taken up: see [A design on hold](#a-design-on-hold) | 1.19.0 |
| Nothing: `critical_areas` is optional, and without it the sensitive areas are read as critical. **An earlier version refuses a profile that has it**: add the key in the pull request that moves the pin to 1.20.0 or later, never before, and take it out in one that moves the pin back. The Codex CLI of each computer needs `codex exec --effort`, and an account that may use the models of [the levels](#the-levels-of-the-calls-to-codex). In the run record, each entry of `codex.calls` has four more keys | 1.20.0 |
| Nothing. In the second cycle of the diff review, Codex reads the correction, or the whole diff when a rule asks for it: see [The second cycle of the diff review](#the-second-cycle-of-the-diff-review). In the run record, each entry of `codex.calls` has two more keys | 1.21.0 |
| Nothing. **The text of the skills moved**: a skill of the product that applies the "Agreement review" section now reads `skills/fix-issue/agreement-review.md` of the plugin, and `agreement-exits.md` at an exit code other than `0`; "What is never published" is in `withheld.md`. `SKILL.md` keeps both headings, with the files' names. The run record has one more key, `claude_tokens`, and the status line shows the size of the context | 1.23.0 |
| Nothing: `risk_classes` and `deployments` are optional. Without the first, no sheet of `daily.sh` is enough for a path that is not protected; without the second, a proof reports no deployment. **An earlier version refuses a profile that has one of them**: add them in the pull request that moves the pin to 1.24.0 or later, never before, and take them out in one that moves the pin back. A `Run stopped:` comment counts as an attempt only from a login of the profile | 1.24.0 |
| Nothing: `launch_limits` is optional, and without it nothing limits `claude-agent next`. **An earlier version refuses a profile that has it**: add it in the pull request that moves the pin to 1.25.0 or later, never before, and take it out in one that moves the pin back. In the workspaces table of a computer, `next`, `board`, `daily` and `after-merge` can no longer name a workspace. A run record tells a stop only when a login of the profile declared it | 1.25.0 |
| Nothing. In the workspaces table of a computer, `dispatch` can no longer name a workspace. `claude-agent dispatch` needs a machine of its own: see [Go on without anyone watching](#go-on-without-anyone-watching) | 1.26.0 |
| Nothing. On the machine of the dispatcher, the stable copy and the product's pin move together: an item [comes back by itself](plugins/agent-delivery/identity/README.md#go-on-without-anyone-watching) only with both at 1.27.0 or later. Its user leaves the groups that `machine.md` lists | 1.27.0 |
| Nothing: the profile does not change. **A run no longer waits for the checks of its pull request**: it ends once the pull request is open, and the maintainer reads them: see [What follows the pull request](#what-follows-the-pull-request). `pr-checks.sh <number>` is gone; `pr-checks.sh --now <number>` reads them once. A run record has one more key, `pull_request_opened_at`, and the status line shows step 10 as `opened` | 1.34.0 |
| Nothing without the key `technologies`. **With it, the command `measure` is now run**, and must first do what [What a change weighs](#what-a-change-weighs) asks: until it does, every step 6 of a run that touches the technology fails. Correct it before the pin moves to 1.33.0, or in the same pull request. A published run record has one more key, `technologies` | 1.33.0 |
| Nothing: `technologies` is optional, and without it a run is what it was: see [The technology a change is written in](#the-technology-a-change-is-written-in). **An earlier version refuses a profile that has it**: add the key in the pull request that moves the pin to 1.32.0 or later, never before, and take it out in one that moves the pin back | 1.32.0 |
| Nothing: the profile does not change. A published run record now holds `quota` and `readings`, which 1.29.0 and 1.30.0 kept in `codex-calls.jsonl` alone; of `readings`, sizes only, never the text of a command | 1.31.1 |
| Nothing: the profile does not change. Every call to Codex, review, design or contract, is made with `--web-search disabled --no-subagents --no-read-memories`: it reads its input and the copy of the repository, nothing else. Codex CLI 0.180.0 or later is needed: an older one that does not know these options refuses the call | 1.31.0 |
| Nothing: the profile does not change. Each entry of `codex.calls` in a run record has one more key, `readings`, and the output of a call says how many commands the reviewer ran and what they returned | 1.30.0 |
| Nothing: the profile does not change. `claude-agent next`, `dispatch` and `/agent-delivery:design` read [what is left of the second reviewer's quota](#what-is-left-of-the-second-reviewers-quota) before they start, with Codex CLI 0.180.0 or later, and each entry of `codex.calls` in a run record has one more key, `quota`. The stable copy of the launcher has to be at 1.29.0 too | 1.29.0 |
| Nothing: the profile does not change. For `design-bp`, each issue is asked for its [foundations](#the-foundations) before its split or its exploration; one whose decision file is posted goes on as before. The agent's token sets a blocked-by link, with the permission that a split already uses; without it, the link is named as refused, and the record still makes the design wait | 1.28.0 |

"First required" is the first version in which a run stops without it. Versions before 1.3.0 already used
the files listed at 1.3.0, without checking that they exist. The template's `## To weigh before merging`
is not required: without it, `fix-issue` writes that part at the end of the summary.

### Check a product against a version

Before opening the pull request that pins a version, run that version's own check. In a clone of this
repository, outside the product:

```bash
git fetch origin
git switch --detach <SHA>
```

Then, in the product's work tree, on the branch that pins it:

```bash
<clone>/plugins/agent-delivery/skills/fix-issue/profile.sh files
```

Exit `0` and `files: present`: the product holds what that version needs. Exit `3`: each line says what
to add or fix, in the same pull request. It also checks the profile, as `profile.sh check` does.

## Update it in a product

First read [What a product must hold](#what-a-product-must-hold) for what the new version requires, add
what is missing (the reference template when the product has none), and [check the product against that
version](#check-a-product-against-a-version). Do it before opening the pull request.

A pull request in the product changes `ref` to a later commit of `main` and, in the status line's
command, `<version>` to the `version` of `plugin.json` at that commit. Once it is merged, the
maintainer runs one command, from the stable copy of this repository, with the product's name in the
[workspaces table](plugins/agent-delivery/identity/README.md#the-workspaces-table):

```bash
<agent-delivery>/plugins/agent-delivery/identity/claude-agent-update.sh <name>
```

It reads the commit on the product's `main` on GitHub, brings each clone of the product to it, then the
stable copy, and prints one line for each: `OK` with the commit and the version, or `STOP` with the
reason and what to do. It exits 0 only when all are up to date. Before the merge it finds the former pin,
and has nothing to do. [Its README](plugins/agent-delivery/identity/README.md#update-the-clones-of-a-product)
says what it checks.

Behind it are two commands of Claude Code, which can be typed in one clone, on an up-to-date `main`, with
the SHA its `.claude/settings.json` now holds:

```bash
claude plugin marketplace add "atseandco/agent-delivery#<SHA>" --scope project
claude plugin update agent-delivery@atseandco-agents --scope project
```

The first command fetches the marketplace at that commit and leaves `settings.json` as it is, when the
file already holds that SHA. Before the pin is merged and pulled, it rewrites the file: the new `ref`, and
`enabledPlugins` moved (Claude Code 2.1.358). Without
it, the second reported "already at the latest version" on the former commit (Claude Code 2.1.353).
`gitCommitSha` in `~/.claude/plugins/installed_plugins.json` is the commit installed. Start a new
session to load it.

Two properties of Claude Code to know:

- Its documentation says that updates are detected by comparing versions, so that a `ref` moved
  without a change of `version` in `plugin.json` leaves the installed copy in place
  ([Host and maintain a marketplace](https://code.claude.com/docs/en/plugins/host-marketplace)).
  Claude Code 2.1.353 did replace it, with the commands above. Every change to the plugin bumps
  `version` all the same, so that no product depends on that difference.
- It keeps one record of known marketplaces per user, not per project
  ([Plugin loading reference](https://code.claude.com/docs/en/plugins/loading#check-which-stage-a-plugin-reached)).
  Products used on the same machine share the marketplace `atseandco-agents`: pin them to the same
  commit.

## Tests

From the repository root; nothing reaches GitHub, Doppler or Codex, which the tests replace with
stubs. `review.test.sh`, `codex-level.test.sh`, `settle.test.sh`, `diff-focus.test.sh`, `design.test.sh`, `hold.test.sh` and `bp.test.sh` need `pnpm` and download `ajv-cli` from the npm registry.

```bash
for t in $(git ls-files '*.test.sh'); do echo "## $t"; bash "$t" | tail -n 1; done
bash ci/check-review-schema.sh
```

`ci/check-review-schema.sh` checks every output schema, the review's, the design's and the exploration's, against the rules of OpenAI's Structured
Outputs strict mode, which Codex applies to it. `.github/workflows/test.yml` runs every suite and this
check on each pull request and on `main`.
