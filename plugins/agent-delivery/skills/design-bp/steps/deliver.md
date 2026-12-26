Read at steps 5 and 6 of the skill `design-bp`: the documents are written and reviewed, or the mode is `revise`. In the commands, put the issue's number for `<issue>`,
and for `${CLAUDE_PLUGIN_ROOT}` the plugin's full path, as SKILL.md shows it: a command holds no variable.

## 5. The pull request

Commit the documents, as the product's `CLAUDE.md` says. Then:

```bash
${CLAUDE_PLUGIN_ROOT}/skills/design-bp/bp.sh push <issue> <dir> [--unfinished]
```

It refuses a path that the maintainer has not approved, and documents that `check.sh` has not accepted. Never push another way. Post the trace on the issue:

```bash
${CLAUDE_PLUGIN_ROOT}/skills/design-bp/bp.sh post <issue> <dir> trace
```

Open one pull request from the product's template, with `gh pr create --body-file`. A draft, listing the open findings, when the decision was `draft`. Its body:

1. First line: the one that `push` printed, naming the protected paths and the approval.
2. The short view, which the maintainer can read in two minutes: what a person can do; what nobody can do; the states;
   what happens offline, when it applies; what is left out; each answer they gave and where it went; every proposed choice, P1, P2 ..., as `push` listed them,
   which their merge validates.
3. "Merging validates both documents: their headers already read validated, by you, today."
4. The template's sections, with the output of `check.sh`, the decision of each review cycle, and the calls (`bp.sh calls`,
   as above). `Refs` the issue; close it only if the issue asks for nothing more.

Show the short view in the conversation too, in the language the maintainer writes in, with the pull request's URL. Never merge.

## 6. Revise

Take only the requests that `mode` lists: comments of the maintainer's login on the pull request.

1. A request that contradicts one of their answers is shown to them first: reply with both, side by side, and ask which holds.
   Do not change the document on that point.
2. On the pull request's branch, up to date with origin, change what the others ask, and the trace. Run `check.sh` as in step 4.
3. One review cycle, on what changed: `bp.sh review`, cycle 1, as in step 4. After it, `revise` has no second cycle: correct
   nothing more, and list the findings left open in the reply.
4. One commit, then `bp.sh push` and the trace, as in step 5. Update the short view in the pull request's body.
5. Reply on the pull request: what changed for each request, what waits for their word, and the findings left open. This also
   marks the requests as taken, so that the next run does not take them again:

   ```bash
   ${CLAUDE_PLUGIN_ROOT}/skills/design-bp/bp.sh revised <issue> <dir> <reply.md>
   ```

When nothing is to be changed, only 1 and 5 run.
