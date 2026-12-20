---
description: What Vintage does by itself when a default branch starts failing — it finds the commit by bisect and opens its revert — and how to turn that off.
---

# Find the failing commit

When the newest commit of a default branch fails a check, somebody has to work out which commit it started
with. Vintage does that by itself, and opens the revert of the commit it finds.

It needs a repository that lands through Vintage and waits for CI, and a CI workflow that runs on
`vintage/landing/**` ([Turn on landing](turn-on-landing.md)).

## What Vintage does

1. It takes the commits since the last one that passed. These are the suspects.
2. **One suspect:** CI already said which commit it was. Vintage opens its revert at once.
3. **Several suspects:** CI did not run on each of them (a direct push of several commits, or a batch that
   landed more than one change). Vintage pushes the middle commit, unchanged, to
   `vintage/landing/bisect-<n>-<commit>`, and your CI runs on it.
4. When CI answers, Vintage keeps the half the failure is in and asks about the middle of that. Seven suspects
   take at most three questions.
5. One commit is left. Vintage opens its revert as a review and removes the branches it pushed.

The landing page of the repository shows each step under "`main` is failing", and the feed keeps the lines.

| The page says | Meaning |
| :--- | :--- |
| "Bisect is asking CI about `<commit>`, commit 2 of this search. 3 of 7 commits can still be the one." | CI is running on that commit |
| "Bisect found it: `main` started failing with `<commit>`. V-12 takes it back out." | The revert is open: follow the link |
| "Bisect found it: … Its revert was not opened: …" | Vintage could not build the revert, for example because later commits changed the same lines. Revert by hand |
| "Bisect could not tell which commit it was. … Pick the commit to revert below." | CI did not answer in time. The **Revert** buttons are still there |
| "Bisect stopped: `main` passes again." | A newer commit fixed it |

## The revert it opens

The review is titled `Revert "<the commit's subject>"`, its author is `vintage`, and it says that nobody asked for
it. It is a review like any other: it needs its approvals and its checks, and it lands as soon as it has them.

- Anyone with write access can approve it, since no person wrote it.
- With `reverts: {approvals: 0}` in the organization's policy it lands on its checks alone
  ([Revert a change](revert-a-change.md#land-reverts-without-an-approval)). The branch then heals without anyone
  doing anything.
- If you do not want the revert, close the review. The commit stays, and Vintage does not open it again.

## Who is told

Whoever asked for the landing that put the commit on the branch, and, when an agent wrote the change, the person
who answers for that agent. The message links to the revert. An agent whose change is found this way loses the
trust it had earned ([Earned autonomy](../../explanation/earned-autonomy.md)).

A commit that was pushed straight to the branch has nobody to tell: the landing page and the feed say it.

## When it stops by itself

| It stops when | Then |
| :--- | :--- |
| The newest commit of the branch passes | Nothing is left to find |
| CI does not report on a commit within `LANDING_CHECK_TIMEOUT_MINUTES` (60 by default) | Pick the commit on the landing page |
| The failing commit is no longer among the newest 30 of the branch | Look in the repository's history |

One search runs per repository at a time, and one per failing commit: a failure it gave up on is not searched
again.

## What it costs

Each question is one run of your CI on one commit. A search over N suspects asks at most ⌈log₂ N⌉ times, one
commit at a time, so 30 suspects are five runs.

## Turn it off

In **Settings → Repositories**, press **Change** on the repository's row and untick "When `main` starts failing,
find the commit and open its revert". The landing page then names the suspects, and a person presses **Revert**.
A search that is running stops.

## See also

- [Revert a change](revert-a-change.md)
- [The landing queue](../../explanation/the-landing-queue.md#a-failing-default-branch)
