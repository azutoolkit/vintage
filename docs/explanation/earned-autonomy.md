---
description: Why an agent can earn the right to land some changes with fewer approvals, how it earns that trust, and how it loses it.
---

# Earned autonomy

A [proof](proofs.md) shows what a change does, using the repository's own CI. A person still has to approve it.
When agents write most of the changes, that approval becomes the queue everything waits in, even for small,
proved changes from an agent that has never broken anything.

Earned autonomy lets an organization say: **a proved change from an agent that has earned trust needs fewer
approvals, or none.** The agent earns that trust by landing proved changes that stay landed, and loses it the
moment one does not.

## Earning trust

An organization rule offers trust next to what it requires:

```yaml
rules:
  - name: trusted-agents
    when:
      only_tags: [internal_logic, test_only]
    require:
      approvals: 1
    trust:
      approvals: 0
      after: 5
```

An agent's record is the number of proved changes it has landed since it last lost trust. Once that reaches
`after`, its proved changes that this rule matches need `trust.approvals` approvals from the rule instead of
`require.approvals`. With `0`, the agent's own request to land (`vintage_request_land`) is enough: the change is
tested in the landing queue like any other and lands when its checks pass.

Only proved landings count. A change that landed without a proof says nothing about whether the agent's proofs
can be believed.

## Losing it

Each of these is a **strike**. A strike sets the agent's record back to zero and tells its supervisor:

| Strike | When |
| --- | --- |
| Reverted | A review that reverts one of the agent's landed changes lands (**Revert** on the landed review, or on the landing page) |
| Red | The default branch fails a check on a commit the agent landed **alone**. In a batch the cause is not certain, so nobody is struck |
| Withdrawn | An owner or the agent's supervisor presses **Withdraw trust** on the agent's settings page |

There is no appeal and no decay: the agent earns trust again the same way it did the first time.

## What trust never does

- **Relax a team.** A team's approvals mean that a particular group must look, so they are always needed.
- **Relax a change of high risk.** A security-sensitive or public API change needs its usual approvals, whatever
  the policy says.
- **Relax a person's change.** Trust belongs to an agent's record.
- **Come from a repository.** `.vintage/policy.yml` is written by the people, and agents, who change the
  repository. A repository file that says `trust` is refused. When a repository rule raises the count, the
  organization's trust no longer applies.
- **Let an agent approve.** Trust lowers how many approvals a change needs; it never makes an agent's verdict one.
  That is the organization's separate choice, `agent_review`, with its own limits: see
  [Agent review](agent-review.md).
- **Relax a change that does more than it says.** A revision the intent check finds goes beyond its review's
  words gets its usual approvals: see [Intent and claims](intent-and-claims.md#what-goes-beyond-what-a-review-says).
- **Skip the queue.** A trusted change is still tested on top of the default branch and lands only on green.

## Where to see it

The agent's settings page shows its record, its newest strikes and the Withdraw button. A trusted change's review
page says "No approval needed: the change is proved and its agent has earned trust under rule …". The agent reads
`trust` in its feedback. Insights counts the changes that landed on trust.

See the [policy file reference](../reference/policy-file.md) for the keys.
