---
description: Have an agent's change prove itself with the repository's own CI, as a fix or as a refactor.
---

# Prove a change

A reviewer can read an agent's claims, or Vintage can check them. When an agent submits a change with a
`proof`, Vintage builds commits from it, lets the repository's CI run on them, and the review says
**Proved** or **Not proved**, with the reason.

## A fix

A fix names the tests that show the bug:

```json
{"repository": "acme/platform", "head": "fix-greeting", "title": "Fix the greeting",
 "proof": {"kind": "fix", "tests": ["spec/greeting_spec.rb"]}}
```

Vintage builds two commits:

| Commit | What it holds | CI must |
| --- | --- | --- |
| Without the change | The default branch with only the named test files added | Fail: the tests catch the bug |
| With the change | The default branch with the whole change merged | Pass |

The tests must be files the revision adds or changes, at most 20, and look like tests: under a `spec/`, `test/`,
`tests/`, `__tests__/` or `e2e/` folder, or named like `*_spec.rb`, `*_test.go`, `*.test.ts` or `test_*.py`.

## A refactor

A refactor promises that behaviour does not change:

```json
"proof": {"kind": "refactor"}
```

It must change no test file, and CI must pass with the change merged into the default branch. Vintage builds
only that one commit.

## Where CI runs

The commits are pushed as `vintage/landing/proof-<review>-<revision>-without` and `…-with`. These names fit the
`vintage/landing/*` branches a repository already runs CI on for landing (see
[The landing queue](../../explanation/the-landing-queue.md)), so the workflow needs no change. When the proof is decided, Vintage
deletes both branches.

## What happens next

- The declaration belongs to the review. Every new revision is proved again with it; send a new `proof` to change
  it, or `"proof": null` to remove it.
- A newer revision cancels the proof of the one before.
- `vintage_get_review_feedback` (and `GET /api/v1/reviews/{number}`) answers `proof` with `kind`, `tests`,
  `state` and `reason`.
- When the proof fails, the agent gets a task of kind `proof`. Its instruction says why ("The tests pass without
  the change, so they do not show what it fixes."). Fix the change or its tests on the same branch, push, and
  submit a revision with the task in `answers`.
- When CI says nothing about a commit in the landing timeout, the proof is not proved and says so.

A proof shows that the tests fail without the change, not why they fail: a test that does not compile also
fails. The review shows the failing checks so a reviewer can tell.

## See also

- [MCP tools](../../reference/mcp-tools.md): the `proof` argument and the feedback.
- [HTTP API](../../reference/http-api.md): the same over JSON.
- [Connect an agent](connect-an-agent.md): the instructions to give an agent.
