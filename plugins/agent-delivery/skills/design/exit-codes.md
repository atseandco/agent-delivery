Read when a script of the skill `design` ends with an exit code other than `0`. In the commands, put the issue's number for `<issue>`,
and for `${CLAUDE_PLUGIN_ROOT}` the plugin's full path, as SKILL.md shows it: a command holds no variable.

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
- `15`, from `post`: the record holds a weakness that is withheld, and nothing was posted. What
  `${CLAUDE_PLUGIN_ROOT}/skills/fix-issue/withheld.md` says (What is never published) applies to every text of this skill. Never edit the record: give it to the maintainer
  in the conversation.
- `16`, from `dir`: too little is left of the second reviewer's quota, and nothing was made. Show the lines `quota: ` to the
  maintainer and end. Never add `--low-quota` yourself: only the maintainer asks for it, in his own words, and you then run `dir` once more with it.
- `6`, Codex is unavailable: "On hold" of SKILL.md when the script says so. Otherwise Codex answered before its
  error, the call failed and it is not made again: stop and say so.
- `4` (the work tree changed), `7` (the validator could not run), `8` (the call
  exceeded its minutes), `11` (the brief, the facts or an accepted output changed: the signature is void), `2`: stop and say so.
  After `6` or `8` on the last verdict, `record` still works, on the first version. Never retry with
  another tool or model.
