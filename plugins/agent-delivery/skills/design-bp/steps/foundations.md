Read at step 2 of the skill `design-bp`, after the triage, and by any later step that finds a foundation missing. In the commands, put the issue's
number for `<issue>`, and for `${CLAUDE_PLUGIN_ROOT}` the plugin's full path, as SKILL.md shows it: a command holds no variable.

## Foundations

Say whether what the product has is enough to carry this feature. You answer it yourself, from the triage and what `main` holds: start no
subagent, call no model, ask the maintainer nothing.

Go through the six kinds, written so: `provider`, `storage`, `security`, `cost`, `quota`, `shared component`. For each one that the feature needs, one line or several:

- **Reuse first.** An active decision or the code on `main` gives it: `stands_on`, `reuse`, with the paths that you opened.
- **Extend** only when reuse does not do, and `why` says so.
- **Missing** when the feature, once people really use it, needs something that nobody has decided, and that is not its own to decide: a provider or where it
  runs, a first spending, a choice that another issue holds open, a component that has to exist first. The test is whether it is decided, not whether the design
  could be written meanwhile: a point that is open only for production is missing too, and the maintainer may say to go on without it (`Foundations:` and their own words, on the issue). One gap is one line.

A draft or a superseded decision gives nothing. A path is one that you opened, never one that you suppose. What the feature does not need goes in `not_needed`, never a point that is open.

These are not missing:

- What an active decision settles and nobody has built yet: its path is that decision, and `need` names the open issue that builds it, if there is one,
  and any reserve that the decision states.
- Another Business Process that this one comes after: the split and its dependencies say it.
- A choice of technique that this feature's own contract can make, even if others reuse it: the contract has its step for it.
- More of a spending or of a quota already approved, or a new use of a provider already chosen: `extend`. How much is a question for the maintainer, asked later.

- An absent business rule, who may do what, for how long, in which case, is no foundation: leave it out here. It is a question of the decision file.
- Never design what is missing: no solution, no option, no preference, no name of a product to choose. Say what is missing, and why what comes nearest does not do.
- Each missing line needs one thing: an issue or a decision. Look for an open issue first, as for the processes of a split
  (`gh issue list --state open --limit 1000 --json number,title`), and read the one that could carry it, its comments too. None: what is to be decided or, when
  no decision is left and something has to be obtained or measured first, the title of the issue to open. Open no issue.

Write `foundations.json`, whose form the header of `${CLAUDE_PLUGIN_ROOT}/skills/design-bp/foundations.sh` gives, then:

```bash
${CLAUDE_PLUGIN_ROOT}/skills/design-bp/bp.sh foundations <issue> <dir> <foundations.json>
```

Exit `5`: correct what each line names, at its source.

- `foundations: enough`: say it in one line and go on, with the step that you came from. The decision file will show the paths.
- `foundations: missing`: read the record that it renders, post it, name each line with its URL, and end. Nothing is designed meanwhile.

  ```bash
  ${CLAUDE_PLUGIN_ROOT}/skills/design-bp/bp.sh post <issue> <dir> foundations
  ```

  Run again, it posts nothing twice, and sets a link that a stopped run left out. A `refused:` line is a link that GitHub did not take: say it. The record holds without it.

**Found missing later**, in an exploration, a document, a review or the contract: come back here, with the missing line and what is known already. Once a
document is begun, first leave the work on GitHub, as the end of `steps/write.md` says. Then post, and end: the next run takes up the same mode.
