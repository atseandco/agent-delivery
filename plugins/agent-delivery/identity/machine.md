# The machine where the dispatcher runs

What `claude-agent dispatch` needs to run for real ([its usage](README.md#go-on-without-anyone-watching)). Nothing here has been run on such a machine yet.

**Not proven yet:** a product's own tests under rootless Docker. Run them there by hand first, before any session does.

## Size

Claude Code asks for [4 GB of memory](https://code.claude.com/docs/en/setup#system-requirements). The rest is the product's: its build, its tests and its containers, once per session at the
same time. That was not measured. Begin with `sessions_at_once` at 1, watch the memory and the disk, then raise it.

## Accounts

1. A Linux installation of its own, a virtual server for instance: no file, login or key of the maintainer, and no Windows side (ADR-ORG-008).
2. One user for the agents: not in the group `docker`, and without `sudo`. The maintainer administers the machine with another account.
3. [Rootless Docker](https://docs.docker.com/engine/security/rootless/) for that user, and the system's daemon disabled, its socket removed: the group `docker`
   "[grants root-level privileges](https://docs.docker.com/engine/install/linux-postinstall/)".
4. The declaration and the bounds, written by root. Every key is required, and nothing is supposed when one is missing:

   ```bash
   install -d -o root -g root -m 755 /etc/agent-delivery
   install -o root -g root -m 644 /dev/stdin /etc/agent-delivery/machine.json <<'JSON'
   { "isolated": true, "sessions_at_once": 1, "sessions_per_day": 4, "usd_per_day": 100, "usd_per_session": 25 }
   JSON
   ```

   The figures are an example. The dollars are Claude Code's own estimates at list price, not a bill, and a session [can pass its cap](https://code.claude.com/docs/en/cli-reference#cli-flags) by a little. The day is that of UTC.
5. The permission mode, by root too, in `/etc/claude-code/managed-settings.json`. A session without a terminal otherwise [starts in Manual mode](https://code.claude.com/docs/en/permission-modes#which-mode-a-session-starts-in),
   where an edit is denied. `auto` is the mode in which a supervised session starts by default; the second key forbids the mode without checks:

   ```json
   { "permissions": { "defaultMode": "auto", "disableBypassPermissionsMode": "disable" } }
   ```

## Identities

- **GitHub**: the App, a stable copy, one clone or more per product and the workspaces table, as on a workstation ([README](README.md)). The plugin is installed in each clone.
- **Claude**: `CLAUDE_CODE_OAUTH_TOKEN` in the environment of the dispatcher, from `claude setup-token`, or `ANTHROPIC_API_KEY`. The account is one person's, for that person's own products. Leave usage credits off: a quota then makes the work
  wait, where credits would be spent.
- **Codex**: its own login, for that user.

A session can read all three, and everything else that this user can: put nothing more there.

## Network

Outgoing HTTPS only, and no incoming port but the maintainer's SSH: GitHub, Doppler, OpenAI for Codex, the product's package and image registries, and [Claude Code's hosts](https://code.claude.com/docs/en/network-config#network-access-requirements).

## What it does not protect from

The file of root tells an isolated machine from another one. The stable copy, the records and the settings of the user belong to the user under which the agents work: a session that set out to change them could. What bounds the harm is the
machine, and what its identities may do.

Do not let the dispatcher and a person work on the same product from two computers: neither sees the sessions of the other before a pull request is open.

## Stop it

`claude-agent dispatch --stop` ends the dispatcher and its sessions, and frees their locks. It does not end a container that a session left: `docker ps`, then `docker stop`. If the machine no longer answers, shut it down, then suspend the App's installation and revoke the tokens.

## Erase it

1. `claude-agent dispatch --stop`, then `claude-agent daily <name>`: what was set aside, and the work that was not pushed, exist there only.
2. Revoke the Doppler service token, the Claude token or key, and the Codex login.
3. Delete the machine with its disks and its snapshots. `~/.local/state/agent-delivery/dispatch/` holds all that the sessions read, unpublished points included.
