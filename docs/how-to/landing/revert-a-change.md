---
description: Take a landed change back out of the default branch, failing or not, with a revert that is reviewed and landed like any change.
---

# Revert a change

There are two ways in:

- **The change landed through Vintage and turned out wrong,** whether or not CI noticed: press **Revert** in
  the Landing panel of its review. Go to [Open the revert](#open-the-revert).
- **The default branch is failing:** Vintage looks for the commit and opens its revert by itself
  ([Find the failing commit](find-the-failing-commit.md)). Where that is turned off, or it could not tell, the
  landing page helps you find the commit, as below.

## When the default branch is failing

The landing page of a repository shows what CI said about the newest commits of its default branch. When the
newest one fails, the top bar marks **Landing** with a red dot and the page says "`main` is failing".

### Find the commit

The page names where it started:

| The page says | Meaning |
| :--- | :--- |
| "It started failing with `<commit>`." | One suspect: the first failing commit after the last one that passed |
| "It started failing somewhere in these N commits. CI did not run on each of them." | CI skipped commits (a direct push of several). Bisect asks CI about them; you pick when it is off or gave up |
| "No commit among the newest ones passed, so where it started is further back." | Look in the repository's history |

## Open the revert

Press **Revert** beside the commit on the landing page, or in the Landing panel of the review that landed it.
It needs write access to the repository.

Vintage builds the revert in its mirror, pushes it to `vintage/revert/<commit>` and opens a review:

- Title: `Revert "<the commit's subject>"`, with you as the author.
- It is asked to land as soon as it has its approvals.

A revert is approved, tested and landed like any other change, so someone else approves it, unless the policy
says otherwise (below). When the reverted change was an agent's, the agent loses the trust it had earned once the
revert lands ([Earned autonomy](../../explanation/earned-autonomy.md)).

## Land reverts without an approval

An owner can let a revert Vintage built land on its checks alone. This is what a one-person organization needs:
nobody approves a review they opened. In **Settings → Policy**, add at the top level:

```yaml
reverts:
  approvals: 0
```

The review then says "Vintage built this revert" and lands as soon as CI passes. Teams still apply, so a revert
that touches files a team rule covers still waits for that team. Once anyone pushes to the revert's branch, it
is judged like any other change. See [Policy file](../../reference/policy-file.md).

## When Vintage cannot build it

| Message | Do |
| :--- | :--- |
| "Reverting `<commit>` conflicts with later changes in ..." | Revert it by hand on a branch and open a review |
| "`<commit>` is not among the newest 30 commits of main." | The same: revert by hand |
| "Nothing of `<commit>` is left on main to revert." | A later commit already undid it |

## Bring the change back

The reverted change can come back as a new review once it is fixed.

## See also

- [Find the failing commit](find-the-failing-commit.md)
- [When a landing fails](when-a-landing-fails.md)
- [The landing queue](../../explanation/the-landing-queue.md)
