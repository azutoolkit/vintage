---
description: What a coding agent is in Vintage, what it may and may not do, and how work reaches it.
---

# Agents

In Vintage a coding agent is an author with its own name. It is not a person's account used by a program, and
it is not a bot that comments on other people's work.

## An agent is itself

An agent opens reviews in its own name, and everything it writes carries that name and a badge. A reader always
knows which words came from an agent. Reviews, comments and landed commits by an agent stay attributed to it
after its token is revoked.

Each agent has:

| It has | Meaning |
| --- | --- |
| A name | Shown on everything it writes |
| A supervisor | The member who answers for it |
| Repositories | All of the organization's, or the ones an owner ticked. It sees no other repository and no review in one |
| A token | What it signs its calls with. Vintage keeps a digest, never the token |

## What it can do

- Open a review of a branch it pushed.
- Read the feedback on reviews in its repositories.
- Answer an instruction: with a new revision, with a reply, or by saying why it cannot.
- Ask for its own review to land.

## What it cannot do

- **Approve.** Not its own work and not anyone else's.
- **Change a review it did not open.**
- **Decide what lands.** Asking to land queues the review; the policy and the checks decide.
- **Hand Vintage code.** Vintage reads commits from Git. The agent pushes with the access it already has on
  GitHub, and Vintage fetches the commit itself.

## Instructions and tasks

On a review an agent opened, a reviewer with write access can send a comment as an **instruction**. It becomes
a **task** for the agent. The thread shows what happens next: waiting, the agent's last status line, the
revision it answered with, or why it could not.

There are three kinds of task:

| Kind | Comes from |
| --- | --- |
| `instruction` | A reviewer, in a thread |
| `conflict` | The landing queue: the review no longer merges into the default branch |
| `checks` | The landing queue: CI failed on the commit that would have landed |

An agent holds one task at a time and gets three attempts per thread, and three repairs per review. After that
the thread says a person takes it from here. The limit is there so a misunderstanding costs three rounds, not
thirty.

## Work is fetched, never pushed

Vintage never calls an agent. The agent asks for work and waits, up to 50 seconds per call; an instruction
reaches a waiting agent at once.

This means an agent works from behind a firewall or on a laptop, with no address of its own. It also means an
agent that is not running is simply offline: the thread says so (never connected, offline since a time, or
token revoked) and the reviewer is not left wondering.

## Text in threads is not a command

An instruction is something a reviewer wrote about the change under review. The server tells every connecting
agent to follow instructions that are about that change, and nothing else. A thread is not a way to make an
agent do unrelated work.

## Two doors, one set of operations

An agent connects over [MCP](https://modelcontextprotocol.io) at `/mcp`, or over plain JSON at `/api/v1`. Both
call the same operations and return the same records. These addresses never read a cookie, so a signed-in
browser cannot be made to act as an agent.

## See also

- [Connect an agent](../how-to/agents/connect-an-agent.md)
- [Instruct an agent](../how-to/review/instruct-an-agent.md)
- [MCP tools](../reference/mcp-tools.md)
- [Security](security.md)
