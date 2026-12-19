---
description: Take a commit back out of a failing default branch with a revert that is reviewed and landed like any change.
---

# Revert a change

The landing page of a repository shows what CI said about the newest commits of its default branch. When the
newest one fails, the top bar marks **Landing** with a red dot and the page says "`main` is failing".

## Find the commit

The page names where it started:

| The page says | Meaning |
| :--- | :--- |
| "It started failing with `<commit>`." | One suspect: the first failing commit after the last one that passed |
| "It started failing somewhere in these N commits. CI did not run on each of them." | CI skipped commits (a direct push of several). You pick |
| "No commit among the newest ones passed, so where it started is further back." | Look in the repository's history |

## Open the revert

Press **Revert** beside the commit. It needs write access to the repository.

Vintage builds the revert in its mirror, pushes it to `vintage/revert/<commit>` and opens a review:

- Title: `Revert "<the commit's subject>"`, with you as the author.
- It is asked to land as soon as it has its approvals.

A revert is approved, tested and landed like any other change, so someone else approves it.

## When Vintage cannot build it

| Message | Do |
| :--- | :--- |
| "Reverting `<commit>` conflicts with later changes in ..." | Revert it by hand on a branch and open a review |
| "`<commit>` is not among the newest 30 commits of main." | The same: revert by hand |
| "Nothing of `<commit>` is left on main to revert." | A later commit already undid it |

## Bring the change back

The reverted change can come back as a new review once it is fixed.

## See also

- [When a landing fails](when-a-landing-fails.md)
- [The landing queue](../../explanation/the-landing-queue.md)
