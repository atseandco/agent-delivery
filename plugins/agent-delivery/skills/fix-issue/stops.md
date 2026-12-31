Read before a stop is declared. In the commands, put the issue's number for `<issue>`,
and for `${CLAUDE_PLUGIN_ROOT}` the plugin's full path, as SKILL.md shows it: a command holds no variable.

## Bounds of a run

A run is bounded by attempts per issue, by its duration and by the time of each call to
the second reviewer. The values are `run_bounds` in the repository profile
(`.claude/agent-profile.json`), a protected path (ADR-ORG-009): never change it, nor any
hook, to get past a bound. Nothing here reads the status line.

- Attempts: step 1 counts, with `attempts.sh`, the pull requests closed without merge
  that close this issue and the stops declared on it. The maintainer can grant an issue
  more attempts with a comment of his own whose first line is `Run attempts granted: <n>`;
  `attempts.sh` adds it to the limit only when the maintainer's login (`logins.maintainer`
  in the repository profile) wrote it. Never post such a comment, nor ask another session
  to.
- Duration: the plugin's hooks (`${CLAUDE_PLUGIN_ROOT}/hooks/hooks.json`) note when the run started and, once it
  has lasted its minutes, refuse every tool call with a reason that begins "Run bound
  reached: duration". Run only the command that reason gives, which declares the stop,
  then report the same in the conversation and stop. Never look for another way to run a
  refused command.
- Second reviewer: `review.sh codex` stops a call that exceeds its minutes and exits `8`
  (The exit codes of a review).

Every stop before the pull request is opened, whatever its cause, is declared on the
issue, so that it counts as an attempt, unless its reason is `setup` or `reviewer-unavailable`,
or `main-moved` within its own bound:

```bash
${CLAUDE_PLUGIN_ROOT}/skills/fix-issue/declare-stop.sh <issue> <reason> <value> <limit> "<what was done>"
```

`<reason>` is `attempts`, `duration` or `codex-review` for a bound; `setup` for a profile or a
required file that step 1 found missing or invalid; `reviewer-unavailable` for `review.sh`
exit `6` or `7` (The exit codes of a review, which says how the same session then goes on); these two and `attempts` itself are never counted as an
attempt; `main-moved` for the rebase of step 9 stopped on a
conflict, or bringing into the change a technology that the run was not given (step 9), which counts as an attempt only beyond `main_moved_free_stops_per_issue` in
the repository profile (issue #465); `review` for the review cap, a disagreement or a
reviewer that did not come back; `decision` for an open decision, a question only the
maintainer or the client can answer, or a protected path that is not approved; `failure` for anything else. `<value>` and `<limit>`
are the bound's, or `-` when no bound is involved. `<what was done>` names the branch, the
commits, the pull request if any, the last step reached, and the `Run plan:` comment step 2
posted, if any. Exit `3` (a secret-shaped value), `9` (a path of the repository) or `15` (a withheld point, What is never published)
posts nothing: declare the same stop again without the value, with the repository root replaced by `.`, or without the point. The format of the comment is
fixed in `declare-stop.sh`.
`${CLAUDE_PLUGIN_ROOT}/hooks/run-bounds.test.sh` tests the hook, the count and the stop's arguments.
