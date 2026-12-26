Read at an exit code other than `0` of a command of the agreement review. "Item" is one of its section "One cycle". In the commands, put the issue's number for `<issue>`,
and for `${CLAUDE_PLUGIN_ROOT}` the plugin's full path, as SKILL.md shows it: a command holds no variable.

### The exit codes of a review

- `3` (a secret-shaped value in the input; it was not sent), `4` (the working tree
  changed during a review), `6` (the second reviewer is unavailable: non-zero exit
  or no output, an exhausted usage limit or a model the account refuses
  included), `7` (the validator itself could not run: `pnpm` or `ajv-cli` failed,
  which is not the reviewer's output), `8` (the call exceeded its minutes): stop for
  the maintainer. Declare a stop on `6` or `7` with reason `reviewer-unavailable`,
  which is not counted as an attempt (issue #445), and a stop on `8` with reason
  `codex-review`. Never retry with another tool or model, never pass `-m`, nor
  a level, a model or an effort in any other form, and never edit the input to get past the secret scan.
  On `6`, `7` or `8`, `<what was done>` also says what the maintainer has to repair, as the output names it, with
  a folder of the work tree by its relative path. Leave the change uncommitted in the work tree. When the
  maintainer says in this same session that it is repaired, or to make the call again, or when the dispatcher takes this same session up again
  because the second reviewer's quota is back, go on from the refused
  call, in the same cycle, and make no other: after `6` or `8`, the same command with the same files; after
  `7`, the `check` of the output that is there.
- `9` (the input holds a path of the repository, at the lines `review.sh` names; it
  was not sent): not a stop. Rebuild that input with the repository root replaced by
  `.` (item 1), then run the call again; the cycle is the same cycle. A rebuilt input
  refused with `9` again: stop for the maintainer.
- `5` from `check` (the output is not JSON, fails the schema, has a verdict that
  disagrees with its blocking findings and resolutions, gives a P0 as an obligation, or
  does not answer exactly the identifiers listed or its read markers): the same call is made once
  more, in the same cycle, whichever the reviewer (ADR-ORG-017 section 5). A script builds its input, never you:

  ```bash
  ${CLAUDE_PLUGIN_ROOT}/skills/fix-issue/review.sh repeat <dir>/<step>-c<n>-<reviewer>
  ```

  `<reviewer>` is `claude` or `codex`. It writes `<dir>/<step>-c<n>-<reviewer>.in` anew, the same input with the
  check's error and new read markers, and keeps the refused output and the call's files as
  `<step>-c<n>-<reviewer>.refused.*`. Then make the call again, as in item 2 with a new subagent, or as in item 3: the
  same commands and file names. The accepted output has the usual name, where the rest of the review reads it.
  Refused again, it is one blocking finding of that reviewer in that cycle. The cycle goes on: give that
  output to `decide` as `invalid` (Deciding). There is no third call: `repeat` and `codex` refuse it (`12`).
  `9` from `repeat`: the repeat cannot be sent, and the output is `invalid`. Read its other exit codes in this
  list. No other exit code leads to a repeat.
- Any other exit code, `2` included (a path inside the repository, a usage error, a
  failing command): the review did not run; stop for the maintainer.
- The subagent returns nothing: the review did not come back; stop and say so, once Codex has ended and its
  output is taken in.
