---
description: Hand an instruction to the agent that wrote a change, follow what it does, and take over when it cannot.
---

# Instruct an agent

On a review an agent opened, a comment can be sent as an instruction. The agent picks it up as a task and
answers with a new revision, a reply, or the reason it could not.

## Send an instruction

1. Start a thread on the line the instruction is about (click its line number), or reply in an existing one.
2. Write what should change. Say what you want, not how to phrase the answer.
3. Press **Instruct `<agent>`** (`I` opens the form ready to instruct, and `Ctrl Enter` then sends it). **Note for
   people** posts the comment without asking the agent for anything.

The comment is marked "Instruction to `<agent>`", and the page confirms it: "Sent to `<agent>`." followed by
where the agent stands. You need write access to the repository, and the review must be open and opened by an
agent. An instruction with the same words as one the agent has not answered yet is refused.

## Send several comments together

When you have more than one thing to say, collect the comments and send them in one go. The agent then gets
them as one piece of work and answers with one revision, not one per comment.

1. Write a comment as usual and press **Add to batch** (`Ctrl Enter`). It is kept as a pending comment at its line, marked
   "Pending". Only you see it. **Edit** and **Discard** are on each one.
2. Press **Send `N` comments** under the title or in the bar at the bottom. It opens them on Activity.
3. Optionally write a **Summary**: what you think of the change as a whole. It is posted as the first thread.
4. Press **Send to `<agent>`**, or **Post comments** to post them without instructing anyone. **Discard all**
   throws the pending comments away.

Each pending comment becomes a thread; the threads are grouped under "Review by `<you>`". People are told once
("`<you>` left 4 comments on V-14"), not once per comment. A batch holds at most 50 comments. A pending comment
written on an earlier revision is posted on that revision.

On a person's review there is no agent to send to; **Post comments** works the same.

## Follow what the agent does

While the agent has something to answer, a line under the title says so on every part of the page: that its
instructions are waiting, or that it is working, with its own last words. **Take it back** (**Take them back**)
withdraws every instruction it has not answered yet. It needs write access.

The thread shows where the instruction stands:

| The thread says | Meaning |
| :--- | :--- |
| "Waiting for `<agent>` to pick this up." | Queued. A waiting agent gets it at once |
| "`<agent>` has not connected yet. It picks this up when it connects: an agent gets its work when it calls vintage_wait_for_work." | The agent never called |
| "`<agent>` is offline. It picks this up when it connects: ...", with its last call | The agent is not running, or is not asking for work |
| "`<agent>` cannot pick this up: its token was revoked. ..." | An owner gives it a new token under Settings, Agents |
| a sentence from the agent, or "`<agent>` is working on it." | It holds the task |
| "`<agent>` answered with v3." with **Open it** | A new revision answers the instruction |
| "`<agent>` answered." | It replied in the thread and marked the instruction as answered |
| "`<agent>` could not do it: ..." | It gave the task back with a reason |
| "Withdrawn by @`<you>`." | The instruction's comment was deleted, or the review was closed or landed, before the agent answered |

Nothing is pushed to the agent: it asks for work and waits, so it works behind a firewall, and one that is not
running shows as offline. A folded thread says the same in its row: "`<agent>` is working", "waiting for
`<agent>`", "answered" or "needs a person".

### Nothing happens after I send

Sending worked if the page said "Sent to `<agent>`." and the thread shows the instruction. If the thread then
says the agent is offline, the agent is not asking for work: start it, or have it call `vintage_wait_for_work`
again. The instruction waits; do not send it a second time.

## Fold threads

Every thread folds to one row: where it points, who started it, its first line, the number of replies and how
it stands. Open threads start open; resolved and outdated ones start folded. **Collapse all** and
**Expand all** are at the top of Activity and in the command palette. A link to a thread opens it.
What you folded is remembered for the review while the browser tab is open.

## Delete a comment

**Delete** under a comment you wrote asks once, then erases it. An owner of the organization can delete anyone's
comment. Alone in its thread, the thread goes with it. With replies after it, the thread keeps the line
"Deleted by `<you>`"; the text itself is gone. Deleting an instruction the agent has not answered withdraws it;
one already answered can be deleted, and the revision it produced stays.

## Read the answer

When the agent answered, the review says "`<agent>` answered 3 instructions in v3." and offers what changed since the
revision you read. You can also choose `v2 → v3` at the top of the page. The new revision needs its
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
