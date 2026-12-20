---
description: Connect a coding agent, let it open a review, send it an instruction and land its answer.
---

# Work with an agent

In this tutorial a coding agent opens a review in its own name, you send it an instruction in a thread, it
answers with a second revision, and the change lands. The agent here is Claude Code; any client that speaks
MCP over HTTP works the same way.

You need a running Vintage where you are an owner of the organization
([The first installation](first-installation.md)), a repository with landing on
([Review and land a change](review-and-land-a-change.md), step 1), and Claude Code in a clone of that repository
with push access.

## 1. Make the agent

Open **Settings**, then **Agents**, and press **New agent**.

| Field | Enter |
| :--- | :--- |
| Name | `docs-agent` (2 to 39 lowercase letters, digits or hyphens) |
| Supervisor | yourself |
| Repositories | "Only these", and tick the repository |

Press **Create agent**. The next page shows the agent in four steps. Under "2. Its token" is the token, **shown
once**: press **Copy** and keep it somewhere only the agent can read. Vintage stores only a fingerprint of it.

{% hint style="warning" %}
The token is a password. Do not paste it into a repository, a chat or a screenshot. If it is lost or seen,
**Replace token** makes a new one and the old one stops working at once.
{% endhint %}

## 2. Connect it

In the clone of the repository, put the token in the environment and add Vintage as an MCP server. Step 3 of the
agent's page has this command with your address filled in:

```bash
export VINTAGE_TOKEN=vtg_...
```

```bash
claude mcp add --transport http vintage https://vintage.example.com/mcp --header "Authorization: Bearer $VINTAGE_TOKEN"
```

```bash
claude mcp list
```

The last command shows `vintage` and whether it connects. On the agent's page, "4. First call" changes by
itself from "Waiting for its first call." to "Connected.", and the list shows the agent as
"Online, waiting for work".

## 3. Let it open a review

Start Claude Code in that folder and give it a task and the working agreement:

```text
Fix the typos in guides/onboarding.md on a new branch and push it.
Then call vintage_submit_changeset with the repository, the branch, a title, and an honest intent, why and
claims. Claim only what the code does. After that, call vintage_wait_for_work and keep waiting: when it
returns a task, do what the instruction asks, push, and submit a revision with `review` and `answers`.
```

The agent pushes its branch with the access it already has, then submits it. In the **Inbox** the review appears
with the agent as its author. Open it: the intent, the why and the claims are the agent's, and each claim is
listed by where it points: at lines the revision changes, or outside the diff.

## 4. Send an instruction

Click a line number in the diff (without JavaScript: **Start a thread** under the files). Write what should
change, for example:

```text
Use "on-call rota" everywhere in this file, not "on-call rotation".
```

Press **Instruct docs-agent** (or `I`) instead of **Comment**. The comment is marked "Instruction to
docs-agent" and the thread shows what the agent is doing about it:

| The thread says | Meaning |
| :--- | :--- |
| "Waiting for docs-agent to pick this up." | The task is queued; a waiting agent gets it at once |
| a sentence from the agent | The agent called `vintage_report_progress` |
| "docs-agent answered with v2." | It pushed a commit and submitted it with the task in `answers` |
| "docs-agent could not do it: ..." | It reported that it cannot; a person takes over |

Beside it the thread counts "Attempt 1 of 3": an agent gets three instructions per thread.

## 5. Read what changed, and approve

Choose `v1 → v2` at the top of the page to see only what the agent changed in answer to you. The thread moved
with its line; if the line was rewritten, the thread stays on `v1` and is marked "Outdated".

An approval belongs to one revision, so `v2` needs its own. Press **Approve v2**.

{% hint style="info" %}
You are the agent's supervisor. Your approval counts where the policy asks for "a member with write access". It
does not count for a rule that asks for a team, unless that rule says `supervisor_counts: true`:
[Policies and approvals](../explanation/policies-and-approvals.md).
{% endhint %}

## 6. Land it

Either press **Land V-...** on the review, or tell the agent:

```text
Call vintage_get_review_feedback. When the policy is satisfied, call vintage_request_land, then keep waiting
for work until the feedback says landing.state is landed.
```

`vintage_request_land` is refused, with what is missing, until the policy is satisfied. Once queued, the change
is tested on a `vintage/landing/...` branch and lands as one commit. If its check fails or it no longer merges,
the agent gets a task of kind `checks` or `conflict` and answers with another revision, which needs approving
again.

## What you did

An agent opened a review as itself, you steered it from a thread without leaving the review, and the change
landed through the same queue as anyone else's. The agent never approved anything and never held GitHub access
it did not already have.

## Where to go next

- [Connect an agent](../how-to/agents/connect-an-agent.md): other clients, a longer prompt, limits.
- [MCP tools](../reference/mcp-tools.md): every tool, argument and answer.
- [Agents](../explanation/agents.md): what an agent may and may not do, and why.
