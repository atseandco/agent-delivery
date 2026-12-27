# Agent identity in ATSE & Co's repositories

Agents act in the repositories of the `atseandco` organization as a GitHub App, through
installation tokens that last one hour and reach one repository
([ADR-ORG-015](https://github.com/michaelatsey/saas-btp/blob/46e4ce7cb33a928ea352d2df719941264d3aa1f8/.claude-context/context/decisions/ai-os/ADR-ORG-015-agents-act-through-a-github-app-in-atseandco-repositories.md)).
This directory gives that identity to git and `gh` in an agent workspace: a clone of one
repository where agent sessions run.

- `github-app-token.sh`: mints the App's installation tokens for the repository of the work tree
  it runs in, caches them outside it and renews them; serves git as a credential helper, and sets
  the commit author to the App's bot account (`setup`). Usage and behaviour: its header.
- `bin/gh`: runs `gh` with a fresh token at each call.
- `claude-agent.sh`: launches a session in an agent workspace with that workspace's identity, from
  the stable copy, reading the workspaces table; `workspaces.example` is that table's format. It also starts the
  next piece of work (`next.sh`), and runs the board, the daily sheets and the proof of a merge with that identity.
- `dispatch.sh`: the work that [goes on without anyone watching](#go-on-without-anyone-watching), in an isolated environment only; [`machine.md`](machine.md) says what that machine needs.
- `claude-agent-update.sh`: brings every clone of a product, and the stable copy, to the version that the
  product pins; `workspaces.sh` reads the table for it and for the launcher.
- `sessions.sh` tells whether a Claude Code session is open in a clone, `clone.sh` brings a clone back to an up-to-date default
  branch, and `no-identity.sh` gives the command to type where `gh` has no login: they are sourced, never run.
- `github-app-token.test.sh`, `claude-agent.test.sh`, `claude-agent-next.test.sh`, `claude-agent-dispatch.test.sh` and `claude-agent-update.test.sh`: their tests,
  against a fake Doppler, a fake GitHub and a fake `claude`.

In the commands below:

- `<workspace>` is the agent workspace's directory, and `<owner>/<repository>` its repository;
- `<agent-delivery>` is the absolute path of the stable copy: a clone of this repository, detached on
  a commit of `main` the maintainer chose, where no agent works and nothing is changed by hand
  (`~/workspace/tools/agent-delivery`, say). Git, `gh` and the launcher run the scripts of that copy,
  never those of an agent workspace, where agents change code no one has reviewed yet, nor those of
  the installed plugin, whose path changes with each version
  ([ADR-ORG-016](https://github.com/michaelatsey/saas-btp/blob/46e4ce7cb33a928ea352d2df719941264d3aa1f8/.claude-context/context/decisions/ai-os/ADR-ORG-016-one-agent-tooling-and-a-profile-per-repository.md)).

## What the workstation holds

- The App, installed on `<owner>/<repository>`, with exactly these repository permissions: Contents,
  Issues, Pull requests and Workflows in read and write, Metadata in read. A token with anything
  else is refused.
- A Doppler config with three secrets: `GITHUB_APP_CLIENT_ID`, `GITHUB_APP_INSTALLATION_ID` and
  `GITHUB_APP_PRIVATE_KEY`. The key exists only there.
- A read-only Doppler service token for that config, with an expiration date, stored with
  `doppler configure set token --scope <workspace>` for that workspace only. The maintainer renews
  it before it expires, with his Doppler login for the gesture only.
- No login of the maintainer in GitHub CLI or Doppler.

## The stable copy, once and to move it

```bash
git clone https://github.com/<owner>/<this repository>.git <agent-delivery> \
  && git -C <agent-delivery> checkout -q --detach <SHA of a commit of main> \
  && git -C <agent-delivery> status
```

`status` shows `HEAD detached at <SHA>` and nothing to commit. Later,
[`claude-agent-update.sh`](#update-the-clones-of-a-product) moves it with the clones of a product. By hand:
`git -C <agent-delivery> fetch origin && git -C <agent-delivery> checkout -q --detach <SHA of a commit of origin/main>`;
never a tracked branch, never a change by hand. The launcher refuses to start while the copy has a
local change (`git status --porcelain` not empty) or is one of the table's workspaces. After moving
the copy itself, not its commit, run `setup` again in each App workspace.

## Set up an agent workspace, once

`<workspace>` exists and is empty.

```bash
cd <workspace> \
  && git init -q -b main \
  && git remote add origin https://github.com/<owner>/<repository>.git \
  && bash <agent-delivery>/plugins/agent-delivery/identity/github-app-token.sh setup \
  && git fetch -q origin \
  && git checkout -q -B main origin/main \
  && git log --oneline -1
```

`setup` prints the repository and the bot account it commits as. `git config --local --list`
then shows an empty `credential.helper`, which resets the helpers set outside the work tree
(the maintainer's, a desktop credential manager) so that none of them is asked, then
`credential.https://github.com.helper`, `user.name` and `user.email`; no token is written to the
git configuration or the work tree. The helper is recorded by its absolute path: run `setup` again
after moving the clone of this repository.

## The workspaces table

Local to the workstation, outside every repository: `~/.config/agent-delivery/workspaces`
(`${XDG_CONFIG_HOME}` if set), or the path in `AGENT_DELIVERY_WORKSPACES`. Start from
[`workspaces.example`](workspaces.example): one line per workspace, its name, its directory (`<n>`
for numbered workspaces) and its identity, `app` or `doppler-run` with a Doppler project and config.
Names only, never a secret value. `next`, `dispatch`, `board`, `daily` and `after-merge` are commands, and name no workspace. The launcher refuses a table it cannot read, a line it cannot
parse and a field shaped like a Doppler token, naming the line.

## Launch a session

```bash
alias claude-agent="<agent-delivery>/plugins/agent-delivery/identity/claude-agent.sh"   # once, in the shell's configuration

claude-agent <name> [options]        # a workspace of the table
claude-agent <name> <n> [options]    # a numbered workspace
claude-agent [options]               # from inside a workspace or one of its subdirectories
```

The options go to `claude`, which starts in the workspace; the calling shell's directory does not
change. `GH_TOKEN` and `GITHUB_TOKEN` are unset, `GIT_TERMINAL_PROMPT=0`. Exit 2 on a bad usage, 1
when the workspace, the table, a command or the identity is missing, or a check fails; `claude`
never runs then.

- An `app` workspace: the launcher checks that its git credential helper is the stable copy's
  `github-app-token.sh` (else it names the `setup` to run) and that a token is minted, then puts
  the copy's `bin/` first on `PATH`. `gh` resolves to `bin/gh`, which mints or reuses a token for
  `<owner>/<repository>` at each call; git asks the credential helper on each push or fetch. A
  session longer than one hour keeps working: a token with less than 10 minutes left is replaced.
- A `doppler-run` workspace: `doppler run --no-fallback --project <project> --config <config> --
  claude`. Without `--no-fallback`, `doppler run` writes an encrypted snapshot of the secrets after
  each fetch, in `~/.doppler/fallback`, and serves it when the API does not answer, a revoked
  service token included ([Automatic fallbacks](https://docs.doppler.com/docs/automatic-fallbacks),
  [Service tokens](https://docs.doppler.com/docs/service-tokens)). `github-app-token.sh` asks
  Doppler through `doppler secrets get` only, which reads no snapshot (`pkg/cmd/secrets.go` of the
  Doppler CLI at 3.77.0).

Snapshots written before: `doppler run clean --all --dry-run` lists them, `doppler run clean --all`
deletes them, then `ls -A ~/.doppler/fallback` prints nothing.

## Start the next piece of work

```bash
claude-agent next <name>                 # the first item that the board says can start
claude-agent next <name> --issue <n>     # that one
claude-agent next <name> --low-quota     # even when little is left of the second reviewer's quota
```

It finds a free workspace of `<name>`, brings it to an up-to-date `main`, takes the item, shows both, and asks. Only `yes` opens the session,
with the item's command as its first prompt. It needs a terminal: nothing is started without a person.

- A workspace is free when it is on `main`, clean, without a commit of its own, when no session is open in it, no launch holds it, and none of its
  branches has an open pull request. Why each other one is not is said.
- An item is refused, or passed over for the next one when none was chosen, when it is blocked, at its attempts, or closed by an open pull request, by its text or by a link made by hand; when
  it is taken, by another launch or by a run open in a workspace of this computer; when its forecast names a protected path that is not approved; or
  beyond the [limits of the profile](../../../README.md#start-the-next-piece-of-work).
- The lock of an issue is a file under `~/.local/state/agent-delivery/locks/` (`$XDG_STATE_HOME` if set), written before the session opens and removed when it
  ends. One left by a session that died is said before the question, with its workspace: only the `yes` takes its place.
- After the `yes`, the workspace, the item and the limits are read again, on GitHub too: what changed while the question waited stops the launch.

It does not see a session on another computer, nor one opened by hand in which no run has started. The first prompt is Claude Code's own: `claude "query"`, "Start interactive session with
initial prompt" ([CLI reference](https://code.claude.com/docs/en/cli-reference)). A skill given that way starts at once, and its hooks run: seen with
`/agent-delivery:board` on Claude Code 2.1.358. The documentation names one case where a prompt that begins with `/` waits in the input box: when invisible characters were
removed from it ([Invisible characters in prompts](https://code.claude.com/docs/en/interactive-mode#invisible-characters-in-prompts)). The launcher's prompts are made of
letters, digits, `-` and `:` alone.

## Go on without anyone watching

```bash
claude-agent dispatch --dry-run <name>...        # anywhere: what it would start, and why a real run is refused here
claude-agent dispatch <name>...                  # on an isolated machine only
claude-agent dispatch --stop                     # ends everything, running sessions included
claude-agent dispatch --clear <name> <issue>     # lets it start again an item that it had set aside
```

It chooses a workspace and an item as `next` does, with the same checks, second reading and lock, then opens the session without a terminal. It goes on until a bound or `--stop`, and always exits 1: it has no normal end. Closing its terminal
stops it.

- **Where.** `/etc/agent-delivery/machine.json` declares the environment isolated, and root alone can write it. It is refused as well to root, to a member of a [group that gives the rights of root](machine.md#groups-that-give-the-rights-of-root), such as `docker` or `lxd`, to a user of `sudo` without a password, and where a root Docker's socket can be
  reached. [`machine.md`](machine.md) says what the machine needs.
- **Bounds**, in the same file: `sessions_at_once`, `sessions_per_day`, `usd_per_day`, and `usd_per_session`, since what a session spends is known at its end alone. One that cannot be read stops everything. The bounds of a day, once reached, end the dispatcher after the
  sessions under way; it is started again by hand.
- **Permissions.** It gives none: `claude -p --permission-prompts none` denies what would ask, and the mode is that of the settings. It checks that the plugin is loaded, that its hook left its trace at the start, and that its guard checked each tool call before the tool ran. If not,
  every session is ended.
- **Set aside.** An item is started once, but for the return described under Quotas. If its session ended without a pull request, `daily` names it, with why, and it is not started again until a person clears it or takes it up with `next`. So is an item that
  needs an approval before it starts, which goes on by itself once approved. A design, whose steps each end on the maintainer, is therefore cleared at each step.
- **Quotas.** A session that meets Claude's limit waits for the time given and goes on, and nothing else starts before. Every command needs the second reviewer: when its quota is exhausted, the run declares its stop, and
  nothing starts before the time that it gave. A quota without a time ends the dispatcher.
- **Coming back.** An item comes back by itself for one reason: its run declared `reviewer-unavailable` and nothing else, because of a quota whose end the reviewer gave. One minute after that time, before any other item, the same session is
  [taken up again](https://code.claude.com/docs/en/cli-reference#cli-flags) (`claude -p --resume`) in its own workspace, and goes on from the refused call. It passes the checks of any start again, `attempts_per_issue` included, and counts as one session in the
  bounds of the day. It comes back three times at most. It stays aside, its work untouched, when anything has changed in its workspace since, its index included, when its profile is not the one that `main` holds now, or once a person cleared it or took it up with `next`. What stands in the way for a time, such as attempts that are used up, a session open there or an open pull request of its branch, is tried again. `daily` names what is to come back, and what could not. The run
  record of the item was published when its session first ended: what the return did is not in it, and the daily sheet then asks to read the diff.
- **The time of a wait.** `minutes_per_run` counts the time at work. Left out: the time that a session waits for Claude's quota, and the time between the end of a session and its return. The dispatcher measures the first in the stream, from an
  [`api_retry` event with a `usage_limit`](https://code.claude.com/docs/en/headless#handle-api-retries) to the next sign of work, never beyond the time or the delay that the event gives, and not while a tool runs. In doubt, the time counts. A session cannot declare a wait: when its record
  says another time than the dispatcher measured, everything stops; so it does when a record changed between the end of a session and its return, as long as the same dispatcher runs: one that was started since has only the record to go by. The time at work before a return still counts after it. A supervised session has no such measure: all its time counts.

`daily` reads what was set aside on the computer where it runs: run it on that machine. The records and the whole stream of each session are kept there, under `~/.local/state/agent-delivery/dispatch/`, for that user alone.

## The board, the daily sheets and the proof of a merge

```bash
claude-agent board <name> [<n>] [item <issue>]
claude-agent daily <name> [<n>]
claude-agent after-merge <name> [<n>] [--post] <pull request>
```

Each runs the script of `skills/board/` of that name, from the stable copy, in the workspace and with its identity; what follows the workspace goes to the script. From inside a
workspace, its name may be left out. A computer where agents work keeps no login of the maintainer (ADR-ORG-008): a script called alone stops there, and gives the command to type.

## Update the clones of a product

Once the pull request that moves the product's pin is merged, from the stable copy:

```bash
<agent-delivery>/plugins/agent-delivery/identity/claude-agent-update.sh <name>   # a name of the table, without a number
```

The commit is the marketplace's `ref` in `.claude/settings.json` on the product's `main` on GitHub: it is
never typed. For each clone that the table finds, the command stops at the first of these that fails, and
goes on to the next clone:

1. the clone is on `main`;
2. no Claude Code session is open in it: no process of Claude Code has its working directory there, and
   `claude agents --json` lists none. It cannot tell a session of another user, container or computer, nor
   one started in another directory that works in the clone;
3. its work tree is clean. One case is repaired: `.claude/settings.json` is the only file changed, not
   staged, and it says the same as the committed file but for the marketplace's `ref`, which is what
   `claude plugin marketplace add` leaves when it is run before the merge. The difference is shown, then the
   file restored. Any other change is left alone, and named;
4. `git pull --ff-only`, then `claude plugin marketplace add` with that commit and `claude plugin update`;
5. the commit installed for the clone is that one, and the work tree is still clean.

When every clone is OK, the stable copy moves to the same commit, forward or back, if it is a commit of
its origin's `main`. With a local change or a commit of its own, it stays, and the command says so. A commit
older than 1.18.0 does not hold this command: it is said when the copy moves there.

Exit 0: the clones and the stable copy are all up to date; 1: one of them is not; 2: bad usage. Running it
again is safe: what is up to date is left as it is. It also names each other product of the table whose
`main` pins another commit, since they share one marketplace record.

It reads no secret and needs no login. git runs with `GIT_TERMINAL_PROMPT=0` and without `GH_TOKEN` or
`GITHUB_TOKEN`: a private product is read through the credential helper that `setup` recorded in its clone,
and one whose identity is `doppler-run` stops at the reading of its `main`, unless git's own
configuration on the computer opens it.

## Rotate or revoke

[ADR-ORG-015](https://github.com/michaelatsey/saas-btp/blob/46e4ce7cb33a928ea352d2df719941264d3aa1f8/.claude-context/context/decisions/ai-os/ADR-ORG-015-agents-act-through-a-github-app-in-atseandco-repositories.md),
§4. In short: generate a second key, replace `GITHUB_APP_PRIVATE_KEY` in Doppler, check that a token
is minted, then delete the old key. For an App owned by the organization, both happen in the
organization's **Settings**, **Developer settings**, **GitHub Apps**, the App's **Edit**, then
**Credentials**, then **Key pairs**: **New key** generates a key and downloads its PEM file, and
**Delete**, to the right of the old key in the same list, deletes it
([Managing private keys for GitHub Apps](https://docs.github.com/en/apps/creating-github-apps/authenticating-with-a-github-app/managing-private-keys-for-github-apps)).
To cut the agents off at once: suspend the App's installation, or revoke the workspace's Doppler
service token.
