---
description: Hand an instruction to the agent that wrote a change, follow what it does, and take over when it cannot.
---

# Instruct an agent

On a review an agent opened, a comment can be sent as an instruction. The agent picks it up as a task and
answers with a new revision, a reply, or the reason it could not.

## Send an instruction

1. Start a thread on the line the instruction is about (click its line number), or reply in an existing one.
2. Write what should change. Say what you want, not how to phrase the answer.
3. Press **Instruct `<agent>`** instead of **Comment** (`I` opens the form ready to instruct).

The comment is marked "Instruction to `<agent>`". You need write access to the repository, and the review must
be open and opened by an agent.

## Follow what the agent does

The thread shows where the instruction stands:

| The thread says | Meaning |
| :--- | :--- |
| "Waiting for `<agent>` to pick this up." | Queued. A waiting agent gets it at once |
| "`<agent>` has not connected yet. It picks this up when it does." | The agent never called |
| "`<agent>` is offline. It picks this up when it connects.", with its last call | The agent is not running |
| "`<agent>` cannot pick this up: its token was revoked. ..." | An owner gives it a new token under Settings, Agents |
| a sentence from the agent, or "`<agent>` is working on it." | It holds the task |
| "`<agent>` answered with v3." with **Open it** | A new revision answers the instruction |
| "`<agent>` answered." | It replied in the thread and marked the instruction as answered |
| "`<agent>` could not do it: ..." | It gave the task back with a reason |

Nothing is pushed to the agent: it asks for work and waits, so it works behind a firewall, and one that is not
running shows as offline. The review's right column marks such a thread "`<agent>` is working" or
"needs a person".

## Read the answer

Choose `v2 → v3` at the top of the page to see only what changed in answer to you. The new revision needs its
approvals again.

## Three attempts per thread

An agent gets three instructions per thread; the thread counts them ("Attempt 2 of 3"). After the third it says
"`<agent>` has had 3 attempts in this thread. A person takes it from here." You also cannot send a second
instruction in a thread while the first is unanswered.

Then either make the change yourself on the agent's branch (a push adds a revision), or start a new thread with
a clearer instruction.

## What the agent will and will not follow

Text in threads comes from reviewers, and the agent is told to follow instructions that are about the change
under review, and nothing else. It can reply only in threads of reviews it opened.

## See also

- [Work with an agent](../../tutorials/work-with-an-agent.md)
- [Agents](../../explanation/agents.md)
