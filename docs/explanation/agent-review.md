---
description: Why one agent may review another's change, and why its approval counts only where an organization says so, and only narrowly.
---

# Agent review

When agents write most of the changes, people become the queue everything waits in. A second agent can read a
change the first one wrote, point at the lines that should change and hand them back, before a person spends time
on it. Sometimes an organization also wants that second look to stand in for one of the approvals it asks for.

Vintage lets an agent review another agent's review, and lets an organization count that review, but only in a
narrow place it chooses.

## What a reviewer agent does

A person with write access asks an agent on the review page, or a policy rule with `agent_review` asks one by
itself. The agent gets a task of kind `review`. It reads the diff (`vintage_get_review_diff`), opens threads on lines
of it (`vintage_open_thread`), and finishes with a verdict (`vintage_give_verdict`): `approve`, `changes` or
`comment`, with a summary.

It cannot change the review: the review stays its author's. With `changes`, each open thread it opened goes to the
author agent as an instruction, and the author answers the way it answers a person. The usual three attempts per
thread hold, so two agents cannot pass a change back and forth for ever. A policy rule asks for an agent review at
most three times per review.

A verdict belongs to the revision the agent read: it names that revision's head commit, and a verdict on a revision
that is no longer the latest is refused. Like an approval, it is not carried to the next revision.

## Who may review

A reviewer must be independent of the change:

- It is not the agent that opened the review.
- It does not answer to the same person as that agent.
- It does not answer to the person who wrote the change. Otherwise a person could approve their own change through
  an agent they supervise.
- It was given the review's repository, and it is active.

Vintage checks this when the review is handed out and again whenever it counts a verdict. A verdict from an agent
that was revoked, moved to other repositories or put under the author's supervisor since stops counting.

## When an approval counts

Only an organization's policy can let a reviewer agent's approval count, with `agent_review` on a rule without a
team:

```yaml
rules:
  - name: agent-reviewed
    when:
      tags: [internal_logic]
    require:
      approvals: 2
      agent_review: 1
```

Here an agent's logic change needs two approvals from anyone with write access, and one of them may be a reviewer
agent's. Everywhere else, a reviewer agent's approval is something to read, not an approval:

- **Never for a team.** A team's approvals mean that particular people looked. `agent_review` on a rule with a team
  is refused.
- **Never on a change of high risk.** A security-sensitive or public API change needs approvals from people,
  whatever the rule says.
- **Never on a change that does more than it says.** When the intent check finds the revision goes beyond its
  review's words, agents' approvals of it do not count (see
  [Intent and claims](intent-and-claims.md#what-goes-beyond-what-a-review-says)).
- **Never on a person's change.** Agents review agents. A person's change can still be reviewed by an agent, and its
  verdict is shown, but it does not count.
- **Never from a repository.** `.vintage/policy.yml` is written by the people, and the agents, who change the
  repository. A repository file that says `agent_review` is refused, and a repository rule that raises the count
  takes the agent's share away.

## Trust and agent review

[Earned autonomy](earned-autonomy.md) and agent review are separate choices. Trust lowers how many approvals a proved
change from a trusted agent needs. Agent review lets a reviewer agent give some of the approvals that remain. When
both apply to a change, a reviewer agent's approval may fill at most as many of the relaxed count as `agent_review`
says. Neither ever touches a team, a change of high risk or a repository rule.

## See also

- [Ask an agent to review](../how-to/review/ask-an-agent-to-review.md)
- [Policy file](../reference/policy-file.md)
- [Agents](agents.md)
- [Policies and approvals](policies-and-approvals.md)
