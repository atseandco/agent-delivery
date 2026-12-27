# GitHub Issues Convention

Scope: the `atseandco/agent-delivery` repository. Defines how work items are titled, typed, prioritized,
and considered ready and done. The tooling reads this file through `.claude/agent-profile.json`.

GitHub Issues is the tracker of living work: what is done, in progress or next is never written in a
file of the repository.

## 1. Title

Plain imperative, no prefix, no trailing period, one goal. The type and the Priority carry the
classification.

## 2. Type

The organization's native types:

| Type | Meaning |
|------|---------|
| Feature | Something that the tooling could not do |
| Task | Internal work with no new capability: tests, CI, documentation, a refactor, an investigation |
| Bug | A defect against what is written or expected |

## 3. Priority

The organization's Priority field, one value: Urgent (runs are stopped, or a security path), High (next),
Medium (planned), Low (deferrable).

## 4. Labels

One only, `by-hand`: no agent takes the issue; it waits for a person's gesture, a measure or an
observation. No other label is used.

## 5. Project

Every issue enters the organization project "ATSE & Co" by the project's own workflow.

## 6. Body

Six headings: Goal, Context, Scope, Out of scope, Done when, Proof.

- Context says what is true today, and what was read to know it.
- Scope names, from the root and in backticks, every protected path that the work changes (section 8).
- Done when states outcomes that can be verified, never steps; Proof, how they will be shown.
- An issue of a product is cited in full, `owner/repository#number`.
- This repository is public: no weakness that can be exploited, no internal address, no value of a secret.

## 7. Hierarchy and dependencies

A parent holds a goal, its sub-issues the work. A dependency is GitHub's native blocked-by link: one
issue must be closed before the other starts.

What changes in a product alone, its pin, its profile, is an issue of that product. A friction seen in a
product is a comment on #69.

## 8. Definition of Ready

1. Goal, Context, Scope, "Done when" and "Proof" are written, and "Done when" can be verified.
2. Its type and its Priority are set.
3. What blocks it is linked.
4. The protected paths that it changes (`.claude/agent-profile.json`) are opened by the maintainer:
   named in the Scope of an issue of his, or in a comment of his that begins with "Approved"
   (ADR-ORG-009 section 4).
5. A choice that shapes a decision record, or that several issues reuse, was designed by both models
   (ADR-ORG-017).
6. It fits one pull request.

## 9. Definition of Done

1. Merged into `main` by a squash-merged pull request, one closing keyword per issue. An issue without a
   change is closed by a comment that gives its proof.
2. Every outcome of "Done when" is shown by the method of "Proof".
3. A change of behaviour has its test, seen failing before the change; every suite of `CLAUDE.md` passes.
4. The plugin's version is raised when the plugin changes, and `README.md` says what a product has to do.
5. A decision that will bind later work is recorded and indexed in `docs/decisions/`.
6. No file out of scope was changed.

An issue is done at its merge. What a product receives comes with its next pin.
