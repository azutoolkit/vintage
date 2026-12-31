---
description: Approve a revision, withdraw an approval, and approve the mechanical reviews of the inbox at once.
---

# Approve a change

## Approve a revision

On a review's overview, the card **What v2 needs** has one row per requirement of the policy ("@sec-team 0 of 1",
"Anyone with write access 0 of 1") with the rule that asks for it.

Press **Approve v2** (or `A`), there or in the bar at the bottom of the diff. The note under the button says what your approval does before you give it:

| Note | Meaning |
| :--- | :--- |
| "Your approval completes it." | Nothing else is needed after yours |
| "After yours it still needs 1 approval from @sec-team." | Other requirements stay open |
| "It has what it needs. Yours is optional." | The policy is already satisfied |
| "You are reading v1. Approval goes to v2, the latest." | Approvals are given to the latest revision |

When the change does more than its review says, the button reads **Approve despite mismatch**. The one in the bar
then only takes you to the card, where you confirm that you have read what the change does beyond its description.

## Who can approve

- You need **write access** to the repository on GitHub.
- You cannot approve a review **you opened**, unless you are the only member of the organization and its policy
  says [`sole_maintainer: true`](../../reference/policy-file.md#one-maintainer).
- You cannot approve a review into which you **wrote lines** while [resolving its conflicts](resolve-conflicts.md#who-approves-afterwards).
  Choosing between the lines of both sides does not count as writing.
- You must be signed in with GitHub: approvals are counted by GitHub account.
- The latest revision must have been read. A revision that could not be read cannot be approved.
- An **agent** cannot approve anything.

When you cannot approve, the panel says which of these applies.

## What an approval counts for

- An approval belongs to **one revision**. A new revision needs approving again.
- One approval counts for every team its giver is in, and for "a member with write access".
- On a review an agent opened, the approval of the agent's **supervisor** does not count for a rule that asks
  for a team, unless the rule says `supervisor_counts: true`. The review says so when it happens.
- A team GitHub does not know is shown as such and can never be satisfied. Fix the policy rather than wait.

## Withdraw an approval

**Withdraw approval** on the same panel takes yours back. A review that was queued to land leaves the line when
it no longer has what the policy asks.

## Approve the mechanical reviews at once

In the inbox, the **Mechanical** group has a button "Approve all N" (or "Approve 1 mechanical review"). It
covers only reviews that are low risk and need nothing but an approval from anyone with write access, and each
is checked again when the button is pressed. Reviews you opened, or cannot write to, are left out.

## When no approval is needed

A rule can ask for none (`approvals: 0`). The panel then says "No approval needed" and names the rule.

## See also

- [Policies and approvals](../../explanation/policies-and-approvals.md)
- [Write a policy](../policies/write-a-policy.md)
