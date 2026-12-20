# Agent identity in ATSE & Co's repositories

Agents act in the repositories of the `atseandco` organization as a GitHub App, through
installation tokens that last one hour and reach one repository
([ADR-ORG-015](https://github.com/michaelatsey/saas-btp/blob/c3d52a722ee055cb2e253a79cd5d6554a5f1f640/.claude-context/context/decisions/ai-os/ADR-ORG-015-agents-act-through-a-github-app-in-atseandco-repositories.md)).
This directory gives that identity to git and `gh` in an agent workspace: a clone of one
repository where agent sessions run.

- `github-app-token.sh`: mints the App's installation tokens for the repository of the work tree
  it runs in, caches them outside it and renews them; serves git as a credential helper, and sets
  the commit author to the App's bot account (`setup`). Usage and behaviour: its header.
- `bin/gh`: runs `gh` with a fresh token at each call.
- `github-app-token.test.sh`: its tests, against a fake Doppler and a fake GitHub.

In the commands below:

- `<workspace>` is the agent workspace's directory, and `<owner>/<repository>` its repository;
- `<agent-delivery>` is the absolute path of a clone of this repository, checked out at the commit
  the product pins in its `.claude/settings.json`. Git and `gh` run the scripts of that clone, not
  those of the installed plugin, whose path changes with each version
  ([ADR-ORG-016](https://github.com/michaelatsey/saas-btp/blob/c3d52a722ee055cb2e253a79cd5d6554a5f1f640/.claude-context/context/decisions/ai-os/ADR-ORG-016-one-agent-tooling-and-a-profile-per-repository.md)).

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

## Launch a session

```bash
cd <workspace> \
  && env -u GH_TOKEN -u GITHUB_TOKEN \
     PATH="<agent-delivery>/plugins/agent-delivery/identity/bin:$PATH" \
     claude
```

From the workspace root. `gh` resolves to `bin/gh`, which mints or reuses a token for
`<owner>/<repository>` at each call; git asks the credential helper on each push or fetch. A
session longer than one hour keeps working: a token with less than 10 minutes left is replaced.

## Rotate or revoke

[ADR-ORG-015](https://github.com/michaelatsey/saas-btp/blob/c3d52a722ee055cb2e253a79cd5d6554a5f1f640/.claude-context/context/decisions/ai-os/ADR-ORG-015-agents-act-through-a-github-app-in-atseandco-repositories.md),
§4. In short: generate a second key in the App's settings, replace `GITHUB_APP_PRIVATE_KEY` in
Doppler, check that a token is minted, then delete the old key in the App's settings. To cut the
agents off at once: suspend the App's installation, or revoke the workspace's Doppler service
token.
