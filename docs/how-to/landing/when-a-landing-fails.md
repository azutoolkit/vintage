---
description: What the landing queue does with a failed check, a conflict or a timeout, and what you do next.
---

# When a landing fails

A review that does not land stays open. Its **Landing** panel says "Did not land" or "Conflict" with the
reason, and the repository's landing page lists it under **Did not land** with the reason, whether an agent was asked to
repair it, and **Open to retry**. The default branch is never moved
to a commit that failed.

## Find out why

| The review says | What happened |
| :--- | :--- |
| "The check `<name>` failed on `<commit>`." (with the check's summary) | CI failed on the commit that would have landed |
| "It no longer merges into main: `<paths>` conflict." | The change conflicts with what landed meanwhile |
| "No check reported on `<commit>` within 60 minutes. CI has to run on branches named vintage/landing/*." | CI does not run on the landing branches |
| "The checks on `<commit>` did not finish within 60 minutes." | CI is slow, or a named check never reports |
| "main could not be moved: the Git host refused the push (...). ..." | A branch protection rule or ruleset blocks the app |
| "The Git host refused the commit to test: ..." | GitHub did not take the `vintage/landing/<n>` branch: the app lacks the Workflows permission, or a rule forbids what is in the commit |

The landing page's **Activity** has every step in order.

## The branch already has the change

"Nothing is left to land: main already has this change." is not a failure: the same change reached the branch another
way. The landing page lists it apart, under **Already there**, and the inbox says "Already on main". Close the review.

## A batch of several

Up to four reviews that touch different files are tested together. When such a batch fails, the activity says
"V-12 and V-14 failed together. ... Each is now tested alone." Nothing is blamed yet: each change goes back in
line and is tested by itself. Only a change that fails alone is stopped.

## A failed check

Fix the change on its branch and push. The push is a new revision, which needs its approvals again; once it
has them it joins the line by itself, because the request to land is kept.

To test the same revision again without changing it (a flaky check), press **Try landing again**.

## A conflict

You do not have to wait for a landing to find out. Vintage merges every open review with its target branch when a
revision is read and whenever that branch moves. A review that no longer merges has a **Conflicts** panel naming
the files, says "Conflicts with main" in the inbox, and its author is told once per revision.
[Resolve conflicts](../review/resolve-conflicts.md) shows both sides of each one and commits what you choose.

Resolve them there, or bring the branch up to date with the default branch on your machine and push. The new
revision needs its approvals again.

## When an agent wrote the change

The agent gets the repair as a task of kind `checks` or `conflict`, with the reason as its instruction, and the
review says "`<agent>` was asked to repair it." Its answer is a new revision. An agent gets three repairs per
review; after that a person takes it. No task is handed out while one is open, or when the agent's token is
revoked.

## A timeout

- **CI never started:** add `"vintage/landing/**"` to the workflow's push branches
  ([Turn on landing](turn-on-landing.md)).
- **A named check never reports:** correct "Checks that must pass" under Settings, Repositories.
- **CI is slower than an hour:** raise `LANDING_CHECK_TIMEOUT_MINUTES`.

Then **Try landing again**.

## The default branch moved

If someone pushed to the default branch while a batch was under test, the activity says the batch "is tested
again: main moved". Nothing failed: the batch is rebuilt on the new tip.

## A refused push

**The commit to test was refused.** The reason says what GitHub objected to. When the change edits a workflow file,
give the app the Workflows permission ([New permissions](../operate/upgrade.md#new-permissions)). Otherwise change
what the rule forbids, or let the app bypass it for `vintage/landing/*`. Then **Try landing again**. Only the
refused change leaves the queue. A push that failed for another reason (the network, GitHub in trouble) stops
nothing: the changes keep their places, the worker tries again, and its log has Git's own words.

**The default branch could not be moved.** GitHub's reason is in the sentence, and all it said is in the worker's log.
Add the Vintage app to those who may bypass the branch protection rule and every ruleset that covers the branch (GitHub
applies both), then **Try landing again**.

No agent is asked to repair either: what is missing is a permission or a rule.

## See also

- [Revert a change](revert-a-change.md): when the default branch itself is failing.
- [The landing queue](../../explanation/the-landing-queue.md)
