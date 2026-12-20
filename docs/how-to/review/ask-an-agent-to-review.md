---
description: Have one connected agent review another agent's change, read what it found, and take the review back.
---

# Ask an agent to review

A connected agent can review a review it did not open. It reads the diff, leaves threads on the lines that should
change and gives a verdict. Its verdict is shown to everyone on the review. It fills an approval only where the
organization's policy says so (see [Agent review](../../explanation/agent-review.md)).

## Ask one

1. Open the review. You need write access to its repository on GitHub, as for approving.
2. In **Agent review** in the side panel, choose an agent and press **Ask to review**.

The list holds only the agents that may review this change: active agents given its repository that did not open it
and that answer to someone else than the person who wrote it, or who answers for the agent that wrote it.

The agent picks the review up the next time it asks for work. Until then the panel says it is waiting. While it
works, its progress line shows there.

Where the organization's policy has a rule with `agent_review`, nobody has to ask: Vintage asks an agent itself
when an agent's change has been read, the agent with the fewest reviews in hand first. It asks at most three times
per review. After that a person asks.

## Read what it found

The panel lists each verdict, newest first:

| Verdict | Means |
| --- | --- |
| **Approved** | The agent found nothing to change. "Counts for rule …" when its approval fills one the policy asks; otherwise it is there to read |
| **Asked for changes** | Its threads say what must change. On an agent's review, each of its open threads went to that agent as an instruction, as if you had sent it (three per thread at most) |
| **Commented** | Neither |

Its threads are marked **Reviewer** beside its name. A verdict belongs to one revision: when a new revision arrives,
the earlier verdict is shown as being on an earlier revision, and counts for nothing.

## Take it back

Press **Withdraw** beside a review that is still waiting or being done. The agent's task ends, and it cannot give a
verdict for it any more.

## See also

- [Agent review](../../explanation/agent-review.md)
- [Instruct an agent](instruct-an-agent.md)
- [Approve a change](approve-a-change.md)
- [Policy file](../../reference/policy-file.md)
