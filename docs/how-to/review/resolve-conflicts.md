---
description: See both sides of each conflict, who changed the target branch's side and why, and resolve it.
---

# Resolve conflicts

A review conflicts when it and its target branch changed the same lines. Vintage finds that out as soon as either
side moves and shows a **Conflicts** panel on the review. It cannot land until the conflicts are resolved.

## See what conflicts

Select **Resolve conflicts** in the panel. Git merges everything it can; the page shows only what is left, one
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

You need write access to the repository, as for a push.

1. Under each conflict, choose what should stand there: one side's lines, both (in either order), or **Edit the
   lines**. The editor starts with both sides' lines.
2. Press **Preview**. Vintage keeps your answers and shows how each file will differ from the target branch. Nobody
   else sees them until you commit.
3. Press **Commit the resolution**. It appears once every conflict is decided.

Vintage merges the target branch into the review's own branch with your answers and pushes that commit. It never
force pushes. The commit becomes a new revision, which needs its approvals again. If someone had asked to land the
review, it joins the queue once it is approved. The revision says who resolved it and how, such as "Conflicts
resolved by ana: 2 from main, 1 edited".

If either branch moves while you decide, nothing is committed. Your answers stay where the lines are still the same.

### When an answer is filled in

Vintage fills in an answer, with its reason, when the lines alone suggest one:

- both sides differ only in whitespace, or one side changed nothing but whitespace. This is off for files where
  indentation has a meaning, such as Python, YAML and Makefiles;
- one side already has all the lines the other added, and more.

It still counts as undecided until you press **Preview**.

### Ask a model

Where an owner switched the [model check](check-against-invariants.md) on for the repository, the page has a button
**Suggest a resolution**. Vintage first keeps the choices you made, then asks your organization's model. Its lines appear
above the choices of each conflict, with one sentence saying why. Choose **Use the model's lines** to take them; the
preview then puts them in the editor, where you can change them.

- Nothing is chosen for you, and a conflict the model cannot settle gets no proposal. Check the lines as you would a
  colleague's: a model can be wrong, and the code it reads can try to mislead it.
- Lines from a model count as lines you wrote, unless they are what one side has, or both.
- The question is asked once for the same two commits, and again on request when it failed.
- What is sent: the conflicting lines of both sides, up to 8 lines around each, and what this review and those behind the
  other side say. A file hidden from anyone is never sent.

### Who approves afterwards

If you only chose between existing lines, you may still approve the review. If you wrote lines yourself, someone else
has to approve it, in this and every later revision, unless you are the only member and the policy says
[`sole_maintainer: true`](../../reference/policy-file.md#one-maintainer). Lines a person wrote into an agent's review
also end the lower approval count that [trust](../../explanation/earned-autonomy.md) gives it.

### In an agent's review

You can resolve these too. The agent's task to do the same is withdrawn. The agent has to pull the branch before it
pushes again.

## Resolve them on your machine

The page ends with the Git commands for your clone. Merge the target branch, resolve the files, commit and push.
This is the only way when:

- one of the files that conflict cannot be shown as lines, or is hidden from you;
- the review follows a commit and not a branch, or a branch Vintage made (`vintage/...`);
- GitHub refuses Vintage's commit, for example because the branch is protected. The page then says why.

## Files the page does not show as lines

Some files are only named, with the reason:

- one side deleted, renamed or replaced the file and the other changed it;
- it is not UTF-8 text, or it is a link or a submodule;
- it is larger than 1 MB, or the page already shows 100 conflicts.

A file your organization's [policy](../../reference/policy-file.md) hides from you is counted, not named. Someone
who can see it has to resolve it.
