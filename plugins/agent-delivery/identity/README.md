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
  the stable copy, reading the workspaces table; `workspaces.example` is that table's format.
- `github-app-token.test.sh` and `claude-agent.test.sh`: their tests, against a fake Doppler, a fake
  GitHub and a fake `claude`.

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

`status` shows `HEAD detached at <SHA>` and nothing to commit. To move it later:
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
Names only, never a secret value. The launcher refuses a table it cannot read, a line it cannot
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
