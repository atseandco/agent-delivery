Read when `decide` says `settle`, or prints `open:` points. In the commands, put the issue's number for `<issue>`,
and for `${CLAUDE_PLUGIN_ROOT}` the plugin's full path, as SKILL.md shows it: a command holds no variable.

### An earlier P1 left open at the plan review

Step 2 of this skill only (ADR-ORG-017 section 4). The diff review, the issue breakdown review and the review of business
documents keep their rules (ADR-ORG-010, ADR-ORG-011): `decide` never answers `settle` there, there is no targeted check,
and what stops there still stops. It is no third cycle, and no model arbitrates: never ask a reviewer whether a
choice is local or reversible.

1. For each `open:` point, choose one of two:
   - `revise` the plan to the finding's own criterion. If that criterion breaks an active decision, do not: stop with
     reason `decision`, naming both the criterion and the decision;
   - `dispute` it, with evidence that the reviewer can check. It gets no targeted check.

   Revise the plan for the `carried:` points too. Then write `<dir>/plan-points.json`, an array with one object per open point:

   ```json
   {"id": "X1", "choice": "revise", "change": "what the plan now says, and where",
    "reviewer_says": "their position, in one sentence.", "author_says": "yours, in one sentence.",
    "files": ["path/from/the/root.ext"],
    "revert_is_enough": true, "revert_because": "why nothing is left behind",
    "reused_elsewhere": false, "reuse_because": "where you looked"}
   ```

   A disputed point has `"choice": "dispute"` and `evidence` in place of `change`. `files` names every file the choice touches,
   whichever position prevails. `revert_is_enough` is true when reverting the commit undoes the choice, with no data,
   published version or external setting left behind. `reused_elsewhere` is false when no other issue, contract or decision
   record will reuse it. These answers are yours, and serve only if the point ends as a disagreement: when in doubt, write the
   answer that holds it.
2. For each reviewer with a revised point, build the input of its one targeted check, with the issue as the cycles gave it (the
   maintainer's direction included) and the revised plan, each in a file:

   ```bash
   ${CLAUDE_PLUGIN_ROOT}/skills/fix-issue/review.sh targeted <dir> <claude|codex> <issue file> <plan file> <dir>/plan-points.json
   ```

   It writes `<dir>/plan-targeted-<reviewer>.in`, scanned and marked, and its `.ids`: the points of that reviewer revised for, no other. `10`
   names a finding identifier to take out of the plan or of `change`; `12`: that reviewer had its check, and there is no second one. Then
   make the call as in One cycle, items 2 to 4, with `plan-targeted` in place of `<step>-c<n>` in every file name: the two start
   together when both reviewers have one, and a refused output is asked for once more. A reviewer without a revised point is not called.
3. Once each call has ended, or at once when every point is disputed:

   ```bash
   ${CLAUDE_PLUGIN_ROOT}/skills/fix-issue/review.sh settle <dir> <dir>/plan-points.json
   ```

   It reads the outputs and your answers, and refuses as neither local nor reversible a point with an answer missing, or with a protected path. `5`: a
   refused output has not been asked for once more. Write an answer that was forgotten and run it again; never change one to get past it.
   - `settle: continue`: the step goes on. What is left is in `<dir>/plan-settled.json`: each disagreement, with the reviewer's own criterion,
     and what a targeted check raised. Revise the plan for its `carried:` lines, which no one reviews again. Write the obligations with
     the outputs of both cycles that passed `check`, never a targeted one, and `--design` as above:

     ```bash
     ${CLAUDE_PLUGIN_ROOT}/skills/fix-issue/review.sh obligations <outputs...> --carry <dir>/plan-c2-claude.json <dir>/plan-c2-codex.json --settled <dir>/plan-settled.json --out <dir>/obligations.json
     ```

     Step 7 verifies them like the others, and your change meets the criterion of a disagreement whatever your position was.
   - `settle: stop`: stop for the maintainer with reason `review`. When a point is `held:`, the file of the `Run plan:`
     comment has the section `## Question`: for each held point, both positions and why it is held; then one question to
     the maintainer, its options, the consequences of each, and your recommendation.
