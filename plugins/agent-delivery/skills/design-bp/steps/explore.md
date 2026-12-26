Read at step 2 of the skill `design-bp`: the mode is `explore`. In the commands, put the issue's number for `<issue>`,
and for `${CLAUDE_PLUGIN_ROOT}` the plugin's full path, as SKILL.md shows it: a command holds no variable.

## 2. Explore

### Triage

Work from an up-to-date `main` and a clean work tree. Read the issue, then the product's `CLAUDE.md`, its conventions for Business Processes, the
decisions index, and the directories that this command names:

```bash
${CLAUDE_PLUGIN_ROOT}/skills/fix-issue/profile.sh get business_process
```

```bash
${CLAUDE_PLUGIN_ROOT}/skills/design-bp/bp.sh numbers
```

Decide from these sources, naming them, which one the feature is:

- **A plain issue**: no rule, state or right changes, or a process already says it all. Say why and end. No
  model is called.
- **Anything else**: go on. Whether it is one Business Process or several, new or existing, is not yours to decide,
  nor the maintainer's: two models decide it below, on evidence, and always reach a result. Ask nobody.

### The foundations

Read `${CLAUDE_PLUGIN_ROOT}/skills/design-bp/steps/foundations.md` and do what it says, before the split. The split and the explorations are refused without
its answer in their `<dir>`: a process of a split that is taken up in a new one gets its own, before its brief.

### The split

Write `split-brief.md`, with exactly these sections:

- `## Needs`: each thing the issue asks for, on a line of its own, numbered from 1 without a gap, in the issue's exact words:
  `- N1: "<words>"`. Leave out no need. The words with which the maintainer asks for another split are added by the script.
- `## Touched`: what the feature touches, each with its path, and what it says; a behaviour of the code is marked as a fact.
- `## Drafts and superseded`: each document that is not active, with its path, or `None found.`
- `## Commit`: the full SHA of `HEAD`.

Put in it no classification, no split, no solution and no opinion of yours. When a source suggests how to split, leave that out and
write, under `## Touched`, that you left it out and where it is. Give no path of this machine.

```bash
${CLAUDE_PLUGIN_ROOT}/skills/design-bp/bp.sh split <issue> <dir> <split-brief.md>
```

The split takes at most three calls to each model, plus one repeat of a refused output for each call: the script refuses more. From here
each command ends with a line `split:`, whatever its exit code, which names the next step. Do that one, and no other, until it says `split: result` or `split: none`.

| `split: next,` | What you do |
| --- | --- |
| `proposal, Claude` | The first command below, a new subagent, then `accept` |
| `common version, Claude` | The second, a new subagent, then `accept` with `common` |
| `revision, Claude` | The third, a new subagent, then `accept` with `revision` |
| `proposal`, `verdict` or `last verdict, Codex` | The command of that name below |
| `settle, the session` | Check the defects that it lists, at their sources |

For Claude, one of these prints `input:` and `output:`:

```bash
${CLAUDE_PLUGIN_ROOT}/skills/design-bp/bp.sh prepare <dir> proposal
```

```bash
${CLAUDE_PLUGIN_ROOT}/skills/design-bp/bp.sh prepare <dir> common
```

```bash
${CLAUDE_PLUGIN_ROOT}/skills/design-bp/bp.sh prepare <dir> revision
```

Start a new `agent-delivery:designer` subagent with this prompt and nothing else: "Your input is the file `<input>`. Read all of
it, in order, with as many Read calls as it takes, before you answer." Write its final message, verbatim, to `<output>`; write
nothing when it fails or gives none. Then run this, with `common` or `revision` in
place of `proposal` for those calls, and with the values Claude Code reports, never an estimate:

```bash
${CLAUDE_PLUGIN_ROOT}/skills/design-bp/bp.sh accept <dir> proposal [--model <id>] [--tokens <n>] [--seconds <n>]
```

For Codex, in the background if it can outlast your Bash limit:

```bash
${CLAUDE_PLUGIN_ROOT}/skills/design-bp/bp.sh codex <dir> proposal
```

```bash
${CLAUDE_PLUGIN_ROOT}/skills/design-bp/bp.sh codex <dir> verdict
```

```bash
${CLAUDE_PLUGIN_ROOT}/skills/design-bp/bp.sh codex <dir> last-verdict
```

A refused output, a failed call and a model that does not take part do not end the split: the line says what follows. Never
edit an output, never tell a model that another answers, and never add to its input.

**settle.** For each defect listed, open its source yourself and write in `checks.json` what you found: `confirmed`, the source
shows the defect; `not_confirmed`, it shows that there is none; `not_established`, it settles neither; with `read`, what you read
and where. Judge the defect, not which split you would rather have. The script, not you, then gives the result:

```bash
${CLAUDE_PLUGIN_ROOT}/skills/design-bp/bp.sh settle <dir> <checks.json>
```

- `split: result, 1 process`: nothing is posted, the decision file will say it. Go to "Brief of the exploration".
- `split: result, <n> processes`: read `<dir>/split.md`, then post this record. It asks nothing, and nothing waits for an answer.

  ```bash
  ${CLAUDE_PLUGIN_ROOT}/skills/design-bp/bp.sh post <issue> <dir> split
  ```

- `split: none`: neither model gave a split. Say so, with what was printed, and end: the next run starts again.

### The issues, and the next process

This issue keeps the process that carries its own goal. Each other one gets its own, and an open issue may carry it already, whoever
opened it. Look for it before you write anything: list the open issues, then read whole each one that could be it.

```bash
gh issue list --state open --limit 1000 --json number,title
```

An issue carries a process when it asks for the same outcome, whatever its words and even with a point more or less: not when it only
touches the same subject. In doubt it does not: open one, and name the other in `not_carried`. Then read the product's issues
convention, at the path that `issues` gives in the profile, and write `issues.json`, one entry for each other process:

- An open issue carries it: `process` and `issue`, its number, and nothing else. It is linked and named in the record, and one comment there
  says where it comes from. Its title, body, labels, type and parent stay as they are.
- None does: its title, labels, type, parent and body as that convention says. The body quotes each need the process carries, word for word,
  and names this issue as `#<number>`. `searched` says what you looked for, and `not_carried` why none of the issues found carries it.

The dependencies come from the split.

```bash
${CLAUDE_PLUGIN_ROOT}/skills/fix-issue/profile.sh get issues
```

```bash
${CLAUDE_PLUGIN_ROOT}/skills/design-bp/bp.sh issues <issue> <dir> <issues.json>
```

It uses the issues that an earlier run opened or named, so it can always be run again. Exit `5`: correct what each line names. Say each `refused:` line, which does not end the run,
and each `dropped:` one: an issue that the split no longer has, which only the maintainer closes. Then:

```bash
${CLAUDE_PLUGIN_ROOT}/skills/design-bp/bp.sh next <issue> <dir>
```

Go on with the process it names, in this same session. Whether it is this issue or another, do "The foundations" before its brief when `<dir>` holds no `foundations.json`. When it is another issue than the one given, say its number, take that
number in place of <issue> and a new `<dir>` in every command that follows, and start with step 1 there.

A maintainer who wants another split says so without being asked: a comment on the issue that was split, before its decision file,
that begins with `Split:` and their own words. The next run then splits again, and `mode` says so.

### Brief of the exploration

Read what the feature touches: processes, domain files, invariants, active decisions, code and screens. Write
`brief.md`, with exactly these sections:

- `## Triage`: the process, as the split gives it, new or a change to an existing one. Its number is one that the documents already
  give to it ("cited"), or the next free one.
- `## Touched`: each of them with its path, and what it says. A behaviour found in the code is a fact, never
  an approved business rule: mark it so.
- `## Drafts and superseded`: each document that is not active, with its path, or `None found.`
- `## Commit`: the full SHA of `HEAD`.

Put in it no solution, no question and no opinion of yours. Give no path of this machine.

```bash
${CLAUDE_PLUGIN_ROOT}/skills/design-bp/bp.sh brief <issue> <dir> <brief.md>
```

### Two independent explorations

Neither explorer sees the other's answer, nor learns that there is one. Claude's first:

1. Prepare its input. It prints `input:` and `output:`:

   ```bash
   ${CLAUDE_PLUGIN_ROOT}/skills/design-bp/bp.sh prepare <dir>
   ```

2. Start a new `agent-delivery:designer` subagent with this prompt and nothing else: "Your input is the
   file `<input>`. Read all of it, in order, with as many Read calls as it takes, before you answer."
3. Write its final message, verbatim, to `<output>`, then run this, with the values Claude Code reports for
   the subagent; leave out an option whose value it does not report, never estimate it:

   ```bash
   ${CLAUDE_PLUGIN_ROOT}/skills/design-bp/bp.sh accept <dir> [--model <id>] [--tokens <n>] [--seconds <n>]
   ```

Then Codex's, in the background if it can outlast your Bash limit:

```bash
${CLAUDE_PLUGIN_ROOT}/skills/design-bp/bp.sh codex <dir>
```

A way in which today's product can be misused already is not a situation to design: withhold it, as
`${CLAUDE_PLUGIN_ROOT}/skills/fix-issue/withheld.md` (What is never published) says, which applies to every text of this skill. Exit `15` of a script: a text holds a withheld point.

Exit `5`, for either: the output is refused, for the reason printed. Ask once more, from its first command. Refused twice,
or any other exit code: say what was printed, and end. Never edit an output, and never replace an explorer.
