---
description: What Vintage tells you, where you see it, and how to send every event to a Slack channel.
---

# Get notified

Vintage tells you when something needs you or when something of yours happened. You see it under **For you**
in the header; an organization can also send every event to one Slack channel.

## What you are told

| Event | Who is told |
| :--- | :--- |
| A revision waits for approval from a team | The members of that team, not its author. A requirement any member with write access can meet names nobody: it goes to the Slack channel only |
| A comment or a new thread on a review | The person the review belongs to (its author, or the supervisor of the agent that opened it), and whoever started the thread |
| The last approval the policy asked for was given | The person the review belongs to |
| A review landed | The person it belongs to, and whoever asked to land it |
| A review did not land (its checks failed, or it conflicts) | The same, with the reason |
| A revision no longer merges into its target branch: told once per revision, however often the branch moves | The person the review belongs to, with the files |
| An agent gave up on a task, or went quiet on one twice (it held it for `AGENT_TASK_QUIET_MINUTES`, 30 by default, without a word: the first time the task goes back in its queue) | The agent's supervisor |
| A revision's proof failed ([Prove a change](../agents/prove-a-change.md)) | The person the review belongs to, with the reason |
| An agent lost the trust it had earned ([Earned autonomy](../../explanation/earned-autonomy.md)): one of its landed changes was reverted, the default branch went red on a change it landed alone, or someone withdrew it | The agent's supervisor |
| The default branch turned red | Whoever asked for the landing that put the failing commit there |
| The commit it started failing with was found, and its revert opened ([Find the failing commit](../landing/find-the-failing-commit.md)) | Whoever asked for the landing of that commit, and the supervisor of the agent that wrote it |
| A reviewer agent gave its verdict on a review ([Ask an agent to review](ask-an-agent-to-review.md)) | The person the review belongs to, and whoever asked for the review |

Nobody is told about what they did themselves, and nobody about a repository they cannot read on GitHub. An
event is told once, however many times Vintage notices it. You are told by GitHub account, so sign in with
GitHub to be told.

## Read them

- **For you** (`G` then `F`) lists the newest 100, unread ones marked with a dot. The number in the header is
  how many are unread; it updates without reloading.
- Opening a review marks what was said about it as read. **Mark all as read** does the rest.
- Notifications are kept for 90 days.

## Send them to Slack

Owners of the organization on GitHub do this; members see only whether a channel is set.

1. In Slack, add an **Incoming Webhook** for the channel you want (Apps, Incoming Webhooks) and copy its
   address. It starts with `https://hooks.slack.com/services/`.
2. In Vintage, open **Settings**, **Notifications**, paste the address and press **Save**.
3. Press **Send a test message** and look for it in the channel.

Every event is posted once, with a link to its review. The address is kept sealed in the database and never
shown again: to change it, paste a new one; **Remove** stops the posts.

When a post does not go through, the card says why ("Slack answered 404. The address may have been removed in
Slack.") until the next one does. A failed post never holds up the review, approval or landing that caused it.

## See also

- [Approve a change](approve-a-change.md)
- [When a landing fails](../landing/when-a-landing-fails.md)
- [Limits](../../reference/limits.md)
