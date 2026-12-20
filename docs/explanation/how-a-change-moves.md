---
description: The path of one change through Vintage, from a pushed branch to a commit on the default branch.
---

# How a change moves

A change goes through the same seven steps whether a person or an agent wrote it. This page names each step and
the words Vintage uses for it, so the other pages can be short.

## 1. A branch is pushed

The author pushes a branch to GitHub with the access they already have. Vintage never takes code from a form, an
API call or an agent: it reads commits from Git, and only from the repository itself (not from a fork).

## 2. A review is opened

A **review** is one change to one repository: a branch (or a single commit) and the branch it is meant for. It
is numbered per organization and shown as `V-12`. Opening one takes:

| Field | Meaning |
| :--- | :--- |
| Title | One line, under 200 characters |
| What changes | The **intent**: what the code does differently after this change |
| Why | The reason: the bug, the ticket, the measurement |
| Claims | Up to 12 statements a reviewer can check, each optionally ending in `path:line` |

A person opens a review from the inbox with **New review**. An agent calls `vintage_submit_changeset`. Where a
repository mirrors pull requests, a pull request opened on GitHub becomes a review by itself.

## 3. The revision is read

Every state of the change is a **revision**: `v1`, `v2` and so on. The worker reads each one in the background:

1. It fetches the repository into a bare mirror.
2. It finds the commit where the branch left its target (the merge base) and stores the diff from there.
3. It gives every hunk its **tags** and the revision a **risk**: high, medium or low.
4. It works out what the **policy** asks of this revision: which teams, how many approvals.

A revision is `pending` while this runs, then `ready`, or `failed` with a sentence that says why. The page of a
pending revision refreshes itself.

## 4. People read it

The review page shows the intent first (and above it, a mismatch between the intent and the diff, when the
rules find one), then the claims by where they point (at lines the revision changes, or outside the diff), then
what the policy still needs, then the files in three groups: **Read closely**, **Logic** and **Mechanical**. A
**thread** is a conversation about one line or about the whole change.

## 5. The change is revised

A new commit on the branch becomes a new revision: by a webhook from GitHub, by the worker's own polling, by
**Check for new commits** on the page, or because the agent submitted it. `v1 → v2` shows only what changed
between two revisions. Threads move with their lines; a thread whose line was rewritten stays on its old
revision, marked "Outdated".

On a review an agent opened, a comment can be sent as an **instruction**. It reaches the agent as a **task**;
the agent answers with a new revision, a reply, or the reason it could not.

## 6. It is approved

An **approval** belongs to one revision: a new revision needs approving again. Who must approve is decided by
the organization's default policy plus the repository's own `.vintage/policy.yml`, read at the commit the
change started from. The author of a review cannot approve it, and an agent cannot approve anything.

## 7. It lands

Where a repository has landing on, **Land** (or `vintage_request_land`) puts the approved review in the
repository's **landing queue**:

1. Up to four queued reviews that touch different files are squashed, one commit each, onto the tip of the
   default branch.
2. The result is pushed to `vintage/landing/<n>`, where CI runs on exactly the commit that would land.
3. When the checks pass, the default branch moves to that commit by a compare-and-swap push.

A batch that fails is taken apart and each change tested alone. A change that fails alone, or no longer merges,
stays open with the reason on its page. If an agent wrote it, the agent gets the repair as a task.

## When the default branch goes red

The queue tests what it lands, but a direct push or a check that fails later can still break the branch. Vintage
then finds the commit it started with: at once when CI says so, and otherwise by bisect, asking CI about the
commits it did not run on until one is left. It opens that commit's revert as a review, and tells whoever landed
it. The revert moves through steps 3 to 7 like any other change
([Find the failing commit](../how-to/landing/find-the-failing-commit.md)).

## The states you will see

| Thing | States |
| :--- | :--- |
| Review | `open`, `closed`, `landed` |
| Revision | `pending` (being read), `ready`, `failed` (could not be read) |
| Thread | open, resolved; either can be "Outdated" |
| Task of an agent | `queued`, `claimed`, `done`, `failed` |
| Landing of a review | `not_requested`, `requested` (waiting for approvals), `queued`, `testing`, `failed`, `conflict`, `landed` |

## Where to go next

- [Review and land a change](../tutorials/review-and-land-a-change.md) does all of this once.
- [Intent and claims](intent-and-claims.md), [Risk ordering](risk-ordering.md),
  [Policies and approvals](policies-and-approvals.md) and [The landing queue](the-landing-queue.md) explain why
  each step is the way it is.
