Read as soon as a point is to be withheld, and before the first public text of a run. In the commands, put the issue's number for `<issue>`,
and for `${CLAUDE_PLUGIN_ROOT}` the plugin's full path, as SKILL.md shows it: a command holds no variable.

## What is never published

A weakness that `main` holds already, or that the change leaves open, appears in no issue, pull request, commit, branch name, `Run
plan:` comment, declared stop, or test output that the CI prints. This holds for every finding of steps 2 and 7, whoever made it:
the `reviewer` subagent, Codex, `/code-review`, the security pass, or you. One that the change introduced and that you fixed before
any push may be named. You classify each finding; in doubt, withhold it.

1. Withhold it as soon as the output that holds it is taken in, before anything else is posted. `<list>` is the list of the output (`blocking_findings`,
   `verification_obligations`, `non_blocking_findings`, `findings`), `<n>` the finding's place in it, from 1. The security pass's own script
   does this for what `main` holds already. When two reviewers found the same point, withhold both findings, since their words differ.

   ```bash
   ${CLAUDE_PLUGIN_ROOT}/skills/fix-issue/withheld.sh add <output.json> <list> <n>
   ```

   A finding that is in no such output, or that has neither place nor quote there, is first written to a file of the scratch directory,
   as `{"titles": ["..."], "places": ["<path>:<line>"], "quotes": ["..."], "detail": "...", "from": "..."}`, and the same command takes that
   file alone, without `<list>` nor `<n>`. The points are kept outside git, for the later runs too. Never change or delete one: that is the maintainer's.
2. Before the run ends, however it ends, give the maintainer each point whole in the conversation, with the way to report it that the product's
   `SECURITY.md` gives. This prints both:

   ```bash
   ${CLAUDE_PLUGIN_ROOT}/skills/fix-issue/withheld.sh list
   ```

3. In public, in place of every line about a withheld point (finding, obligation, ledger entry, draft finding, disagreement, held
   question), write this sentence once, whatever their number: "A point of this run waits for the maintainer." Say
   neither its area nor its nature, nor which review found it, nor its priority. The next attempt does not find it in the
   `Run plan:` comment: say so in the conversation.
4. The plugin's scripts check each text that they post, and the run guards check `git commit`, `git push` and each `gh` command that
   writes. They look for the titles, the quotes, the sentences and the places. Exit `15`, or a refusal that begins "Run guard: withheld": take the
   point out, and never reword it to get past the check, which does not recognise other words for the same thing. A check that says it is
   out of time refuses too: make a text shorter; for a push, stop and tell the maintainer. Read each text again yourself for that reason.
5. All of this protects a public repository. GitHub says which one is, and a visibility that cannot be read means public. When this prints
   `private`, the public texts name every finding as the steps say:

   ```bash
   ${CLAUDE_PLUGIN_ROOT}/skills/fix-issue/withheld.sh visibility
   ```

`withheld.test.sh` tests the script and the guard.
