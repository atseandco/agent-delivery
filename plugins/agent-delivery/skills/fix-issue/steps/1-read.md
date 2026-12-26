Read at step 1 of the skill `fix-issue`. In the commands, put the issue's number for `<issue>`,
and for `${CLAUDE_PLUGIN_ROOT}` the plugin's full path, as SKILL.md shows it: a command holds no variable.

## 1. Read the issue

First check the repository profile, `.claude/agent-profile.json` at the root of the work
tree (ADR-ORG-016). It says which logins to trust, which paths are protected, which decisions
index and issues convention apply, how to verify a change, and the run's bounds:

```bash
${CLAUDE_PLUGIN_ROOT}/skills/fix-issue/profile.sh check
```

Exit `3`: the profile is missing or invalid, and the output names each key at fault. This is a
missing setup, declared below. When the profile's bounds cannot be read, the plugin's hook refuses
this command too: its reason names the profile, and the declared stop is the only command it lets
through.

`${CLAUDE_PLUGIN_ROOT}/skills/fix-issue/profile.sh get <key>` reads one value of the profile.

Then check that every file this skill reads exists in the work tree: the pull request
template, with the headings `## Verification`, `## Review` and `## Closing`, `AGENTS.md`,
`CLAUDE.md`, the decisions index, the issues convention and each verification rule's
instructions file:

```bash
${CLAUDE_PLUGIN_ROOT}/skills/fix-issue/profile.sh files
```

Exit `3`: each missing file is named on a line `files: missing <path>`, and each missing heading on
a line `files: missing heading "<heading>" in <path>`.

After an exit `3` of either command, declare the stop with reason `setup`, which is not counted as
an attempt, and stop for the maintainer:

```bash
${CLAUDE_PLUGIN_ROOT}/skills/fix-issue/declare-stop.sh <issue> setup - - "step 1, <what is missing or invalid>, the maintainer fixes the repository, not the run"
```

Never create or repair any of it in the run: the maintainer does it in an issue they approve
(ADR-ORG-009). The plugin's README gives the required files and a reference template.

Once both pass, read the issue:

```bash
gh issue view <issue>
```

Read its Goal, Scope, Out of scope, Done when and Proof. If a point is ambiguous, or
"Done when" cannot be verified as written, ask before changing a file.

Then check the attempts bound (Bounds of a run):

```bash
${CLAUDE_PLUGIN_ROOT}/skills/fix-issue/attempts.sh <issue>
```

Exit `9`: the issue has reached its attempts; declare the stop with reason `attempts`, the
value and the limit its output line gives, and stop for the maintainer. Exit `2`: the
count could not be made; stop and say so.
