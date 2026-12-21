---
description: How Vintage decides who has to approve a change, and why an approval belongs to one revision.
---

# Policies and approvals

A policy answers one question for every revision: who has to approve this before it may land?

## What a revision needs

When a revision is read, Vintage evaluates the organization's policy and the repository's own rules against the
files of the change, with their tags. The answer is a short list of requirements, stored on the revision:

- "1 approval from @sec-team", because a rule matched, with the file that made it match
- "1 approval from anyone with write access", from a rule without a team or from `default`
- or nothing at all, when a rule says a change like this needs none

The review page shows the list with a headline: "Waiting for approval", "Approved" or "No approval needed".
Every requirement says which rule asks for it and why.

## Why an approval belongs to one revision

An approval says "I read this and it may land". A new revision is different code, so the approval does not
carry over: the new revision needs approving again.

This is strict, and it is what makes the landing queue safe to trust. What lands is exactly a revision that
has its approvals. A new revision, or a withdrawn approval, takes the review out of the queue.

`v1 → v2` shows only what changed between two revisions, so approving again costs a reviewer the difference,
not the whole diff.

## Who can approve

- Approving needs write access to the repository on GitHub.
- The author of a review cannot approve it. The one exception is an organization with a single member whose
  policy says [`sole_maintainer: true`](../reference/policy-file.md#one-maintainer): nobody else exists to approve.
- An agent cannot approve anything.
- One approval counts for every team its giver is in.

## An agent's supervisor

An agent has a supervisor: the member who answers for it. For a rule that asks for a team, the approval of the
supervisor of the agent that wrote the change does not count, unless the rule says `supervisor_counts: true`.
The review says so when it happens.

The reason is the same as for "the author cannot approve": the person who set the agent to work is the closest
thing the change has to an author among the people. The supervisor can still approve; it is only that a team's
requirement needs somebody else from the team.

## Why a repository's rules are read at the base commit

A repository can add rules in `.vintage/policy.yml`. If that file were read from the change under review, a
change could delete the rule that judges it.

So the file is read at the commit the change started from. A change that edits the policy is judged by the
policy as it was, and the edit applies to what comes after. The file's path is also tagged security sensitive,
so the edit itself is read closely.

For the same reason a repository's rules can only tighten: add a team, raise a count. Loosening is the
organization's decision, made by an owner under Settings.

## Strict by design

A policy is read strictly. An unknown key or tag is an error, not something to skip, because a typo that
quietly drops a rule is worse than a policy that refuses to save.

A team that GitHub does not know is shown as such and can never be satisfied. Vintage does not guess; fix the
policy.

## Batch approval

From the inbox, "Approve all" covers only low-risk reviews that need nothing but an approval from anyone, and
each is checked again when the button is pressed. Anything that needs a team, or that is not mechanical, is
approved on its own page.

## See also

- [Write a policy](../how-to/policies/write-a-policy.md)
- [Policy file](../reference/policy-file.md)
- [Approve a change](../how-to/review/approve-a-change.md)
