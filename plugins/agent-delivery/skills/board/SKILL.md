---
name: board
description: Say where work stands and which command comes next - the board of this repository, one issue or pull request, or an idea given in plain words. Reads only - starts, posts and changes nothing.
argument-hint: "[<number> | <an idea or a request, in plain words>]"
disable-model-invocation: true
---

# The production board

Asked for: $ARGUMENTS

Read, then answer. Start no other skill, launch no run, write no file, post nothing on GitHub. Answer in the person's language.

- Nothing asked: run the first command, and give its output as it is.
- A number: run the second, and give its output as it is.

```bash
${CLAUDE_PLUGIN_ROOT}/skills/board/board.sh
```

```bash
${CLAUDE_PLUGIN_ROOT}/skills/board/board.sh item <n>
```

A script computes the board: never move an item, never drop one. Exit `3`: name what the profile lacks. Exit `4`: the number is not an
open item: say so, with the pull request that it names, if any. Any other failure: say what it printed.

## A request in plain words

1. Look for an open issue that carries it already: an issue that asks for the same outcome. In doubt, name it as a question. If there is
   one, run the second command on it and stop there.
2. Read the documents of the product that say its vision, its scope and its decisions, starting from its `CLAUDE.md`.
3. Place the request, on the first line that fits:

| What the documents show | Station | What comes next |
| --- | --- | --- |
| It is not about this product | 01 Discovery | a study of its own, outside this repository |
| A decision or the scope leaves it out, or puts it off to a condition | 02 Product | nothing until that condition holds: quote it |
| Neither a decision nor the scope speaks of it | 01 Discovery | a study: the problem, who has it, the evidence |
| It is in the scope, and changes a rule, a state or a right | 04 Design | an issue, then `/agent-delivery:design-bp <n>` |
| It is in the scope, and a validated document says it all | 05 Planning | an issue that quotes that document |
| Something that works no longer does | 06 Engineering | an issue that says how to see it, then `/agent-delivery:fix-issue <n>` |

4. Answer in at most ten lines: the station, the sentence that decided it with its path, what comes next, and what is missing to go
   further. Say that stations 01 to 03 are worked by hand: no command serves them yet. Give no cost, no date and no design.
