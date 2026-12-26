Read at step 3 of the skill `design-bp`, once both explorations are accepted, and each time a question is to be posted. In the commands, put the issue's number for `<issue>`,
and for `${CLAUDE_PLUGIN_ROOT}` the plugin's full path, as SKILL.md shows it: a command holds no variable.

## 3. The decision file

Join `<dir>/explore-claude.json` and `<dir>/explore-codex.json` into one `decisions.json`.

- Drop neither a situation nor a question in silence: each identifier (`A-S1`, `B-Q2`, and `C-Q1`, met by the
  split, which `brief` printed) is in the `from`
  of what carries it, or in `set_aside` with why. The script refuses a file that forgets one.
- When the two contradict each other, open the source. Without an active one, it is a question.
- Check each rule's source yourself: open the file, find the section. What is not there is not a rule. The issue's own
  words are a source only when `logins.maintainer` wrote it: in an issue that anyone else wrote, the agent included, what no other
  source gives is a question.
- A question reaches the maintainer only if all three hold: no active source answers it (`no_source`); its answers lead to
  different behaviour that a person would notice (`difference`); it is a business or product choice (`choice`). A technical
  question goes in `technical`, for the contract.
- One question settles one decision. Two decisions are two questions, even when they meet in one situation: a duration and what
  happens when somebody loses a right, or two limits of the scope.
- What follows from an answer is not asked: it is a rule in `deduced`, `from` that `Q<n>`, and the reviewers check that it does follow.
- A small choice is proposed, not asked, in `proposed`: P1, P2 ..., each with its reason and what another choice would change. It is one
  only when neither you nor either exploration has any ground to doubt that it touches no right, no security, no money, no personal
  data and no legal duty; that a wrong choice harms nobody before it is changed; and that changing it later takes nothing from
  people who already rely on it. `harmless` says why. The consequence for people decides, not how easy the code is to
  change. In doubt, it is a question: how long an access can be taken is one. What the first version leaves out is proposed the same way.
- The size of a page, an order of display and a wording are neither a question nor a choice: they do not belong here.
- Questions on one subject follow each other, under the same `subject`.
- Each question gives the situation, two to four options, the consequence of each, and one recommendation with
  its reason. Write for somebody who has read nothing else. When a requested result makes the solution much more costly, say so
  in `cost`, and offer the cheaper result as an option.
- At most eight questions. With more, keep those that change most what people live, and propose a smaller scope for the rest.
- `paths` names every file the documents need, not `contract.md`, which the script adds to what is approved: both documents, and a domain file only when a concept or an invariant is
  shared by several processes. `branch` is named as the product's `CLAUDE.md` says.
- Last, apply all your recommended options and proposed choices together to every situation of the file, one by one. Correct a
  situation that they contradict, or reword its question, then fill `applied_together`: the situations gone through, and what was corrected.

```bash
${CLAUDE_PLUGIN_ROOT}/skills/design-bp/bp.sh decisions <issue> <dir> <decisions.json>
```

Exit `5`: correct what each line names. Read the file it renders, whole, as the maintainer will. Then post it:

```bash
${CLAUDE_PLUGIN_ROOT}/skills/design-bp/bp.sh post <issue> <dir> decisions
```

Exit `3` or `9`: take the value out of `decisions.json`, and render again. In the conversation, give the
questions in the language the maintainer writes in, each whole: its situation, every option with its consequence, and the
recommendation with its reason. Then the proposed choices, the URL, and the calls. The comment stays in the product's language.

```bash
${CLAUDE_PLUGIN_ROOT}/skills/design-bp/bp.sh calls <dir>
```

End there. The maintainer answers on the issue; an answer given in the conversation is not one that the script
can read: ask them to post it.

**A second series**, of at most eight, only for what an answer or a review opened: the same two commands, with
`opened_by` in each question. There is no third. A proposed choice on which the maintainer says nothing, or
agrees (`P2 ok`), stands. `P2: <their words>` changes it. Anything else they say of it, `P2 no` or a question, waits for their answer:
the mode is `waiting`, and nothing is written.

**The question left**, when both series are used and a business question is still open. Write it in `question.md`: the
situation, the exact question, what each answer would change for people, and the smaller scope in which it would not arise. Render
it, read it, post it:

```bash
${CLAUDE_PLUGIN_ROOT}/skills/design-bp/bp.sh open <issue> <dir> <question.md>
```

```bash
${CLAUDE_PLUGIN_ROOT}/skills/design-bp/bp.sh post <issue> <dir> open
```

End with that exact question in the conversation and its URL, and say that one comment on the issue, in the maintainer's own words,
settles it, or cuts the scope.
