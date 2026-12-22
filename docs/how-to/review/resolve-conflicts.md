---
description: See both sides of each conflict, who changed the target branch's side and why, and resolve it.
---

# Resolve conflicts

A review conflicts when it and its target branch changed the same lines. Vintage finds that out as soon as either
side moves and shows a **Conflicts** panel on the review. It cannot land until the conflicts are resolved.

## See what conflicts

Select **See both sides** in the panel. Git merges everything it can; the page shows only what is left, one
conflict at a time:

| Part | What it shows |
| :--- | :--- |
| Before | The lines both sides started from |
| On main now | The lines on the target branch, with the ones it added or changed marked |
| This change | The lines of the review, marked the same way |

Under the target branch's side is where it came from: the review that landed it, with its author and what it was
for, or the commit when it did not land through Vintage. When the target branch removed the lines, nobody can be
named for them, so the page lists the commits that changed the file since your change started.

Read both reasons before you choose. Two changes to the same line often both have to survive.

## Resolve them

The page ends with the Git commands for your clone. Merge the target branch, resolve the files, commit and push.
The push becomes a new revision, which needs its approvals again. If someone had asked to land the review, it
joins the queue once it is approved.

## Files the page does not show as lines

Some files are only named, with the reason:

- one side deleted, renamed or replaced the file and the other changed it;
- it is not UTF-8 text, or it is a link or a submodule;
- it is larger than 1 MB, or the page already shows 100 conflicts.

A file your organization's [policy](../../reference/policy-file.md) hides from you is counted, not named. Someone
who can see it has to resolve it.
