Read at step 3, and serves steps 3 to 6, of the skill `fix-issue`. In the commands, put the issue's number for `<issue>`,
and for `${CLAUDE_PLUGIN_ROOT}` the plugin's full path, as SKILL.md shows it: a command holds no variable.

## 3. Create the branch

Start from an up-to-date `main` with a clean working tree. Create the branch before
changing any file, named as the root `CLAUDE.md` prescribes.

Then, when the product declares technologies, and before any change, measure what the pages of the plan weigh now:

```bash
${CLAUDE_PLUGIN_ROOT}/skills/fix-issue/technology.sh measure before <dir>
```

It runs the product's own command on the files of `<dir>/plan-files.txt`, a production build: give the call the time of one. A measure that is not made is said as
such, stops nothing, and is never made afterwards. If the command left a change in the work tree, take that change out. Exit `2`: follow what it prints.

## 4. Change only what the issue lists

Check the decisions index (`${CLAUDE_PLUGIN_ROOT}/skills/fix-issue/profile.sh get decisions_index`)
for decisions that bear on the change. Never settle an open decision as a side effect: if the change appears to
require one, stop and say so.

The lines `- Code areas (forecast): ...` and `- Shared resources (forecast): ...` of an issue's Scope say where its work was expected, so that
issues that run side by side can be told apart. This forecast is neither a permission nor a limit: it opens no protected path, which still
needs the maintainer's approval, and a run that needs a file outside it goes on, as the rest of the Scope allows, and names it in the
pull request. An issue without them is worked on as before.

Before you edit, create, rename or delete a file outside the plan, when the product declares technologies, compare it, then add it to `<dir>/plan-files.txt`:

```bash
${CLAUDE_PLUGIN_ROOT}/skills/fix-issue/technology.sh select <dir> edit <path>
```

Exit `4`: a technology is found late. Run `${CLAUDE_PLUGIN_ROOT}/skills/fix-issue/technology.sh give <dir>`, write or revise the part `Technology` of
the plan from what it gives, and rework the code already written against it, before you go on. The other exit codes are those of step 2.

## 5. Cover the change with tests

For a change in behaviour, write the test first and show it failing against the
current code; a test that passes before the change tests something else. For a change
with no behaviour to test (documentation, configuration), name the check that stands
in for a test.

While writing the tests and the change, run only the test projects they touch, when the
application's `CLAUDE.md` gives a command for one project: such a run passes the full
suites waiting for the machine's Docker lock. Step 6 runs the full commands.

A container the run starts by itself mounts only a directory of its scratch directory (SKILL.md), never one
that a test or a build command deletes: the mount outlives the deleted folder, and the second reviewer's sandbox
cannot start over it.

## 6. Verify, and show the output

First of all, when the product declares technologies, compare what the work tree changes with what was given. Fetch `main` (`git fetch origin main`), then:

```bash
${CLAUDE_PLUGIN_ROOT}/skills/fix-issue/technology.sh select <dir> work-tree
```

Exit `4`: a technology is late. Do what step 4 says, then begin step 6 again. After the rebase of step 9, `rebased` takes the place of `work-tree`, as that step says.

Find the verification rules the change triggers, from the paths it changes:

```bash
${CLAUDE_PLUGIN_ROOT}/skills/fix-issue/profile.sh verify main
```

Each line is one rule that the paths of `git diff --name-only main` trigger. A rule with `instructions` names a file: read it and run the build
and test commands it gives; if the file does not exist, stop and say so. A rule with
`commands` lists the commands to run, in order, from the repository root. A path that no
rule covers is verified by the checks named in the issue's Proof.

Send the whole output of each command to a file of the scratch directory, and show its exit code, its counts and each failure
(SKILL.md, What enters the conversation); do not assert that it passed. If anything fails, fix it and run
again before going further.

Then, when the product declares technologies and has a development server, open the pages that the change touches there, read its errors, and correct those that the change brings: a correction begins
step 6 again. Stop the server, and take out what it wrote in the work tree.

Then, when the product declares technologies, at every step 6, one that follows a review or a rebase included, measure what the change weighs:

```bash
${CLAUDE_PLUGIN_ROOT}/skills/fix-issue/technology.sh measure after <dir>
```

Exit `0`: it wrote the table, `<dir>/measure.md`. Exit `10`: step 6 fails, because a ceiling is passed, because the command's answer is not a measure, or because the work tree changed meanwhile; it says which, and where
to read what the command printed. Make the change lighter and begin step 6 again. Never raise a ceiling, nor change the measuring command, to get past it. When the change
cannot hold a ceiling, or the command itself is broken, declare the stop with reason `failure`. Exit `2`: follow what it prints.
Change nothing after this measure: it is that of this very work tree, and whatever changes begins step 6 again.

Join these files into one: step 7 sends all of it to the reviewers. When a technology was late,
put the revised part `Technology` at the head of that file. When one was given, the file also holds `<dir>/measure.md`, whole and once, and one line of this form, alone on its line, true of this
step 6 and without a path of this computer:
`Development server: errors read, <what was seen>.` or `Development server: errors not read, <why>.`

Once it passes, record what it verified:
`bash ${CLAUDE_PLUGIN_ROOT}/skills/fix-issue/verified-diff.sh record <output>` (it marks every new,
non-ignored file intent-to-add, as step 7 does). It records nothing, exit `2`, when the table or that line is missing, or is not that of this step 6.
