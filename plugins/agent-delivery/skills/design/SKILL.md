---
name: design
description: Design one decision with two designers, Claude and Codex, who sign the same proposal or say what stays open - brief, two independent answers, checks, one proposal, a verdict per choice, a record. Changes nothing in the repository.
argument-hint: <issue number | brief file | directory of a design on hold> [local | structural]
disable-model-invocation: true
---

# Design one decision

Design the subject `$0`, at level `$1` (`structural` when none is given). When `$0` is a directory, it is
a design to take up: read what comes before section 1, then go to [Take up a design](#take-up-a-design) instead of section 1.

Two architects who must agree to move on, not two debaters: each answers alone, one proposal takes the
best of both, and both sign the same version of it. You, the session, are neither: you write the brief,
check facts and run the script. You never decide a choice, never edit an output, never write a
designer's answer in its place.

- A design changes no file of the repository, creates no branch and is not an attempt: it declares no
  stop. If a hook refuses a call with "Run bound reached: duration", do not run the command it gives:
  say where the design stands, with its directory, and end there.
- It costs 200,000 to 400,000 Codex tokens, within four model calls at level `local` and six at
  `structural`, plus one repeat of a refused output for each call.
- `local`: a choice that touches one place and is easy to undo. `structural`: anything else.

Each snippet below that runs one of the plugin's scripts is one complete command: the script's full
path, no variable, no `cd`, no operator. Run it from the repository root as it is written, on one line,
alone in its Bash call; only fill in each `<...>`, and keep or leave out each `[...]`. Never put the path
in a variable, chain two commands, pipe or redirect: the run guards refuse what they cannot read.

`<dir>` is the design's directory, one per design. For a new design, this makes its place and prints it:

```bash
${CLAUDE_PLUGIN_ROOT}/skills/design/design.sh dir [<issue number>]
```

It is under `~/.local/state/agent-delivery/designs/` (`AGENT_DESIGNS_DIR` or `XDG_STATE_HOME` moves it):
outside the repository, whose work tree a design leaves as it is, and never in the session's scratchpad
or in `/tmp`, which a cleanup or a restart may empty while a design is on hold. Name it in the
conversation. Remove no design's directory, this one or another: when one is no longer needed, the maintainer removes the
directory that holds it, `<dir>` without its last part, `/design`.

The scratch directory, for `brief.md`, `facts.md` and experiments, is another one: the session's
scratchpad, or one of `mktemp -d`. `design.sh`'s header describes every
command and exit code; `design.test.sh` tests them.

## 1. Brief

Read the subject: the issue (`gh issue view <n>`) or the file. Read what it relies on in the
repository, and the decisions index if there is one (`${CLAUDE_PLUGIN_ROOT}/skills/fix-issue/profile.sh get decisions_index`).
Write
`brief.md` in the scratch directory, with exactly these sections:

- `## Need`: the problem and who has it, from the sources.
- `## What must be true at the end`: observable facts, one per line.
- `## Constraints`: what the solution may not break, with its source, or `None found.`
- `## Active decisions`: the decisions that bear on the subject, each with its path, or `None found.`
- `## Commit`: the full SHA of `HEAD`.
- `## Choices`, only when the subject is too broad for one choice: `- D1: ...`, `- D2: ...`, each
  one able to be settled without the others.

Leave out any solution already envisaged, in the sources or by you, and any hint of one: both
designers start from the need. When the sources mention one, say in the conversation that you left it
out. Give no path of this machine: paths are relative to the repository root.

If the sources do not say what must be true at the end, or give only a wish that nobody could observe,
ask the maintainer now, before any model call. Never write it for them.

```bash
${CLAUDE_PLUGIN_ROOT}/skills/design/design.sh brief <dir> <local|structural> <brief.md> [<issue number>]
```

Exit `10`: the brief lacks what the line names; find it in the sources or ask the maintainer.

## 2. Two independent first answers

Claude's, then Codex's. Neither prompt says that there is another.

A call to the Claude designer is always these three steps, `<call>` being `answer` here:

1. Prepare its input. It prints `input:` and `output:`:

   ```bash
   ${CLAUDE_PLUGIN_ROOT}/skills/design/design.sh prepare <dir> <call>
   ```

2. Start a new `agent-delivery:designer` subagent, never one that already answered, with this prompt
   and nothing else: "Your input is the file `<input>`. Read all of it, in order, with as many Read
   calls as it takes, before you answer."
3. Write its final message, verbatim, to `<output>`, then run this, with the values Claude Code
   reports for the subagent; leave out an option whose value it does not report, never estimate it:

   ```bash
   ${CLAUDE_PLUGIN_ROOT}/skills/design/design.sh accept <dir> <call> [--model <id>] [--tokens <n>] [--seconds <n>]
   ```

A call to Codex is one command, run in the background (it can outlast the Bash tool's time limit):

```bash
${CLAUDE_PLUGIN_ROOT}/skills/design/design.sh codex <dir> answer
```

While it runs, the plugin's run guards refuse edits of the work tree and most commands: wait for it. Exit `6`: see [On hold](#on-hold).

## 3. Check

Read both answers in `<dir>` (`answer-claude.json`, `answer-codex.json`) and list the facts that can
change a choice: those a designer asked to check, and those on which the two contradict each other.
Check only these, in the code, the decisions, official documentation, or a small isolated experiment
in the scratch directory. Write `facts.md` there: each fact, true, false or not established, with
its source (a path relative to the repository root, a URL, or the command and its output). State facts,
no preference between the answers. When no fact can change a choice, say so in the file.

```bash
${CLAUDE_PLUGIN_ROOT}/skills/design/design.sh facts <dir> <facts.md>
```

## 4. One proposal

The Claude designer's three steps (section 2), with a new subagent and the call `proposal`.

## 5. Codex's verdict

In the background:

```bash
${CLAUDE_PLUGIN_ROOT}/skills/design/design.sh codex <dir> verdict
```

The script gives Codex the sha256 of the proposal and
refuses a verdict that carries another one. Its last line says what comes next: `revision` or `record`.

## 6. One revision, at level structural and only when a choice fails

When the script says `revision`: the Claude designer's three steps with a new subagent and the call
`revision`, then, in the background:

```bash
${CLAUDE_PLUGIN_ROOT}/skills/design/design.sh codex <dir> last-verdict
```

## 7. Record

```bash
${CLAUDE_PLUGIN_ROOT}/skills/design/design.sh record <dir>
```

Then:

```bash
${CLAUDE_PLUGIN_ROOT}/skills/design/design.sh post <dir>
```

`record` computes the outcome of each choice and writes the whole record, `<dir>/record.md`. `post`
posts it on the issue given with the brief, as two comments: the record, then its details (rejected
options, evidence, assumptions, what would reopen it). It prints it when there is no issue. Show the record in the conversation, then
say:

- each `signed` choice, with its checks (`V1`, `V2` ...);
- each `maintainer` choice: its question, for the maintainer to answer. Never answer it, nor guess. Its
  checks, numbered like the others, hold once the maintainer has answered;
- each `open` choice: that nobody signed it, with the safest option or both positions as the record
  gives them. Never present it as settled;
- where the record belongs: the plan of the issue, when the choices only serve that issue; a contract,
  when they fix what others rely on; a decision record, when they will bind later work. Do not write it
  there yourself;
- for the issues that will implement checks, the line that hands them to `fix-issue`, exactly in the
  form its step 2 gives: `Implements design: <comment URL>, checks V1, V2`, with the URL of the first comment.

An outcome is what the script computed. An open choice is a result: never start again, reword a brief
or an output, or ask a designer once more to obtain a signature.

## On hold

A call to Codex that ended in `6` without any answer is not counted, and the design waits: the script
printed `ON HOLD, not ended`. Never make the call again yourself, never run `resume` yourself, and wait
for nothing. Show the maintainer, word for word, what the script printed from that line on: what Codex reported, with the
time of the reset when it gives one, the calls done, and the line to type. Then end.

On the last verdict, the script gives a second way, `record` on the first version. The maintainer
chooses: run it only when they ask for it, then go on with section 7. A design that is recorded is not taken up.

## Take up a design

Only when the maintainer typed this skill's command with the directory, which is `<dir>`:

```bash
${CLAUDE_PLUGIN_ROOT}/skills/design/design.sh resume <dir>
```

- Exit `0`: its last line, `design: next, ...`, names the one step that is next, and its section above. Go on from
  that step, in order, to the end. Make no other call, and write no file that `<dir>` already holds: what was accepted
  is kept. Read the brief, and the facts when the step needs them, in `<dir>`.
- Exit `4`: the work tree is not the one the design rests on. When it is on another commit, show the lines the script
  printed, which the maintainer types: run none of them yourself. Then end.
- `11`, `12` or `2`: say why, as the script does, and end. Never repair the directory.

## Exit codes

- `5`, an output is refused: the script says why. Make the same call once more, with a new subagent for
  Claude: the script gives the designer the reason, and the repeat is outside the limit of calls. A
  second refusal ends that call. Never correct an output yourself.
- `12`: the call is not allowed now, by the order, the limit of calls or a second refusal; from `post`,
  the record is already posted. After a verdict, run
  `record`; without one, report the state and end: nothing is signed.
- `3` or `9`, in the brief or the facts: take the secret or the machine's path out of that file, and run
  the command again. Never edit an input to get past the scan.
- `13`: a part of the record is too long for a comment, and nothing was posted. Say which and its size,
  and give the path of `record.md`. Never shorten it yourself.
- `14`: the record is posted, its details are not. Look at the issue; if they are not there, run `post`
  once more: it posts them alone.
- `15`, from `post`: the record holds a weakness that is withheld, and nothing was posted. The section "What is never published" of
  `${CLAUDE_PLUGIN_ROOT}/skills/fix-issue/SKILL.md` applies to every text of this skill. Never edit the record: give it to the maintainer
  in the conversation.
- `6`, Codex is unavailable: [on hold](#on-hold) when the script says so. Otherwise Codex answered before its
  error, the call failed and it is not made again: stop and say so.
- `4` (the work tree changed), `7` (the validator could not run), `8` (the call
  exceeded its minutes), `11` (the brief, the facts or an accepted output changed: the signature is void), `2`: stop and say so.
  After `6` or `8` on the last verdict, `record` still works, on the first version. Never retry with
  another tool or model.
