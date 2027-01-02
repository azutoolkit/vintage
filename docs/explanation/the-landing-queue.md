---
description: Why approved work lands through a queue, what is tested, and how the default branch stays on tested commits.
---

# The landing queue

A merge button merges a branch that was tested against the default branch as it was when CI last ran. Two
changes that each pass alone can break together, and the more changes a team (or its agents) produces, the more
often that happens. Somebody then finds a red default branch and has to work out which change did it.

The landing queue removes the gap: what is tested is exactly what lands.

## One commit per review

Vintage squashes a review onto the tip of the default branch as one new commit. The author is the review's
author, the committer is Vintage, and the message carries the title, the intent, a link to the review and who
approved. History stays linear, and every commit on the default branch leads back to the review that explains
it.

## Tested as it will land

1. Vintage takes up to four queued reviews that touch different files and stacks their commits on the tip.
2. It pushes the result to a branch named `vintage/landing/<number>`. CI runs there, on exactly the commit that
   would become the tip.
3. When the checks pass, the default branch moves to that commit.

The move is a compare-and-swap: the push names the commit it expects to replace. If someone pushed to the
default branch meanwhile, the push is refused, and the batch is built and tested again on the new tip. The
default branch never moves to a commit that was not tested.

```mermaid
flowchart TD
  queue[Queued reviews] --> batch["Batch: up to four, different files"]
  batch --> branch["vintage/landing/n"]
  branch --> ci{Checks}
  ci -- pass --> swap[Default branch moves to the tested commit]
  ci -- "fail, several in the batch" --> split[Each change tested alone]
  ci -- "fail, alone" --> stays[Review stays open, with the reason]
  split --> branch
```

## Why batches

Testing one change at a time is correct and slow: with a twenty-minute CI, three changes an hour land. Testing
several together lands them in one CI run. Reviews in a batch touch different files, so they are unlikely to
depend on each other, and a batch that fails is taken apart and each change tested alone, which finds the one
that fails.

## What "the checks pass" means

A repository chooses, under Settings, Repositories:

| Setting | A batch lands when |
| --- | --- |
| "Wait for CI on the commit it would become", no checks named | Every check that reported on the commit passed |
| The same, and GitHub requires checks on the default branch | The checks it requires passed, whatever else ran |
| The same, with "Checks that must pass" filled in | The checks you named passed, whatever else ran |
| "Do not wait: this repository has no CI" | At once, untested |

A batch that hears nothing for `LANDING_CHECK_TIMEOUT_MINUTES` (60 by default) is stopped, with a message that
says CI has to run on branches named `vintage/landing/*`. This is the most common first-day problem: the
workflow does not run on those branches yet.

## When a change does not land

A change that fails alone, or no longer merges, stays open with the reason on its page and on the landing page.
It is out of the queue; nothing else waits for it.

A conflict is usually known before that: an open review is merged with its target branch, in memory, each time
either of them moves, and its page and the inbox say when it no longer merges.

If an agent wrote it, the agent gets the repair as a task: `conflict` (merge or rebase onto the default branch)
or `checks` (fix what CI found). Its answer is a new revision, which needs its approvals again. An agent gets
three repairs per review.

## Asked early

"Land" can be pressed before a review is approved. It then lands the moment it has its approvals. A new
revision or a withdrawn approval takes it out of the line.

## One process at a time

The worker runs the queue. Each repository's queue is stepped under a PostgreSQL advisory lock, so any number of
workers may run and only one moves a given repository at a time. The worker also looks at every queue every 20
seconds, so a missed event delays a landing but does not lose it.

## A failing default branch

The queue keeps what it lands green. It cannot stop a direct push, or a check that only fails later. So the
landing page of a repository shows what CI said about the newest commits. When the newest one fails it names
the commit the failure started with, and "Revert" opens a review that takes that commit back out. A revert is
approved, tested and landed like any other change.

When CI did not run on every commit since the last one that passed, Vintage finds the commit by bisect: it
pushes the middle one to a `vintage/landing/bisect-...` branch, lets CI run on it, and halves the range until one
commit is left. It then opens that commit's revert itself. Nothing is taken out of the branch without a review:
the revert waits for its approvals and its checks like any change, unless the organization's policy lets reverts
land on their checks alone ([Find the failing commit](../how-to/landing/find-the-failing-commit.md)).

## On GitHub

The Vintage app must be allowed to push to the default branch. Where a branch protection rule or a ruleset
applies, add the app to those who may bypass it.

Landing closes a mirrored pull request with a comment naming the landed commit. Because the change lands as a
new commit, GitHub shows "closed", not "merged".

## What has and has not been exercised

Landing through a tested branch ran against the real GitHub on 2026-12-19, including a landing that failed its
check and left the default branch alone. Two reviews in one batch, a conflict with the default branch, and
branch protection on the default branch were not reached by that run
([The first installation](../tutorials/first-installation.md#what-the-first-run-showed)). They are covered by
the specs against local repositories.

## See also

- [Turn on landing](../how-to/landing/turn-on-landing.md)
- [When a landing fails](../how-to/landing/when-a-landing-fails.md)
- [Revert a change](../how-to/landing/revert-a-change.md)
