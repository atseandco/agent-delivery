# The machine where the dispatcher runs

What `claude-agent dispatch` needs to run for real ([its usage](README.md#go-on-without-anyone-watching)). Nothing here has been run on such a machine yet.

**Not proven yet:** a product's own tests under rootless Docker. Run them there by hand first, before any session does.

## Size

Claude Code asks for [4 GB of memory](https://code.claude.com/docs/en/setup#system-requirements). The rest is the product's: its build, its tests and its containers, once per session at the
same time. That was not measured. Begin with `sessions_at_once` at 1, watch the memory and the disk, then raise it.

## Accounts

1. A Linux installation of its own, a virtual server for instance: no file, login or key of the maintainer, and no Windows side (ADR-ORG-008).
2. One user for the agents: in none of the [groups that give the rights of root](#groups-that-give-the-rights-of-root), and without `sudo`. The maintainer administers the machine with another account.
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

## Groups that give the rights of root

`claude-agent dispatch` refuses a user who is in one of them, or will be at the next login. The list is `ROOT_GROUPS` in [`dispatch.sh`](dispatch.sh).

| Group | What the page says |
| --- | --- |
| `docker` | "The docker group grants root-level privileges to the user" ([Docker](https://docs.docker.com/engine/install/linux-postinstall/)) |
| `lxd` | "all members of the `lxd` group can interact with the local daemon"; "you should only give such access to users who you'd trust with root access to your system" ([LXD](https://canonical.com/lxd/docs/latest/explanation/security/)) |
| `incus-admin` | the same words, of the `incus-admin` group ([Incus](https://linuxcontainers.org/incus/docs/main/explanation/security/)) |
| `libvirt` | "A read-write connection to daemons in system mode typically implies privileges equivalent to having a root shell" ([libvirt](https://libvirt.org/daemons.html)). The group gives that connection: "add the user who will manage virtual machines to the libvirt group" ([Ubuntu](https://ubuntu.com/server/docs/how-to/virtualisation/libvirt/)) |
| `disk` | "Raw access to disks. Mostly equivalent to root access" ([Debian](https://wiki.debian.org/SystemGroups)) |
| `staff` | Its members "can install executables in /usr/local/bin and /usr/local/sbin", which are run in place of the system's of the same name, by root too ([Debian](https://wiki.debian.org/SystemGroups)) |
| `sudo` | "Members of this group can execute any command with sudo or pkexec" ([Debian](https://wiki.debian.org/SystemGroups)), here with a password, which a session could wait for |

Not in the list, since their pages do not say as much: `incus`, `kvm`, `adm`, `shadow` and `kmem`. The last two read the hashes of the passwords and the memory: do not add the user to them either. A group that this machine gives other rights, in `/etc/sudoers` or a
policy of polkit, is not known here.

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
