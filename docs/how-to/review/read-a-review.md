---
description: Read a change in the order Vintage suggests, compare revisions and discuss lines in threads.
---

# Read a review

## Start from the inbox

The **Inbox** lists the open reviews of the repositories you can read, riskiest first:

![The inbox: open reviews grouped by risk, with what each still needs](../../assets/inbox.webp)

| Group | Holds |
| :--- | :--- |
| Security and high-risk logic | High risk: security-sensitive code, a contract or the public API changed, or tests were weakened |
| Quick intent check | Medium risk: logic changed |
| Mechanical | Low risk: tests, moved code, generated files, formatting, comments and docs |
| Not read yet | The revision is still being read from Git |
| Approved | Reviews that have what their policy asks |

Each row carries one label, the first of these that applies:

| Label | Means |
| :--- | :--- |
| Already on main, Did not land, Conflict, Proof failed | Something stopped it. Point at the label for the reason |
| Landing | It is in line to land, or under test |
| Agent working, Waiting for agent | Its agent has an instruction it has not answered yet |
| Needs your approval | You can approve it now |
| Ready to land, Approved | It has what its policy asks. "Ready to land" where Vintage lands it |
| Needs @sec-team, Needs 1 approval | It waits for someone else |

The views above the list count and filter by them: **Needs my review**, **Ready to land**, **Agent working**,
**Blocked**, **Mine** and **All**. The repository filter narrows the list. `J` and `K` move between rows, `Enter` opens one.

## Where the change stands

The line under a review's title says how far the change is: "Described", "Proved" when it declares a
[proof](../../explanation/proofs.md), "Needs 2 approvals (@sec-team)", then its landing. Each word links to the place that says more. The button at its
end is the one thing you can do next, for example **Review 5 risky hunks**.

Below it the review has three parts. An address with `?tab=diff` or `?tab=activity` opens one of them.

| Part | Holds | Keys |
| :--- | :--- | :--- |
| Overview | What the change is for, its claims, what it needs, its revisions | `G` `O` |
| Diff | The changed files | `G` `D` |
| Activity | Threads and everything that happened, oldest first | `G` `A` |

## Read in this order

1. **Intent mismatch**, when there is one: it is first on the overview and says what the revision does beyond what
   the review says, file by file. On an agent's review its button hands the agent the instruction to fix the
   description or the diff.
2. **What changes** and **Why**: what the author says the change is for. A review without them says so:
   read the diff with that in mind.
3. **Claims**, each with where it points: **In diff** (a line this revision changes, linked), **Outside diff** (a
   line the revision does not change; the link opens those lines, read from Git) or **Unanchored** (no line).
   Vintage never marks a claim as true.
4. **What the revision needs**, at the right: one line per requirement, with the rule that asks for it and, for a
   repository rule, the file it came from. The approval and the landing are on the same card.
5. **Before you approve**, when there is a mismatch or a claim outside the diff: what to check, each with a link
   to the place. The ticks are yours, kept in your browser; they are a reading aid.
6. **What was checked and is fine**, folded to one line ("Matches its description · Proved · Merges cleanly"). It names
   only checks that ran. A check that found something is not folded.
7. **The diff**, its files grouped by risk. A file the mismatch is about, or one with lines the author points at
   outside the diff, says so under its name:

| Group | Risk | Tags |
| :--- | :--- | :--- |
| Read closely | High | Security sensitive, Public API change |
| Logic | Medium | Logic |
| Mechanical | Low | Tests only, Moved, Generated, Formatting only, Comments and docs only |

Mechanical files are folded. A line above the diff counts the risky hunks ("5 risky hunks to read closely");
**Go to the first** jumps there, and `]` / `[` step through them. [Risk and tags](../../reference/risk-and-tags.md)
says how each tag is decided. [Read a diff](read-a-diff.md) covers the rest of the diff.

## Approve a change that does more than it says

When the intent check found something, the approval button reads **Approve despite mismatch** and asks you to
tick "I have read what v1 does beyond its description" first. Vintage refuses the approval without it, and
leaves such a review out of **Approve all** in the inbox. Until the revision has its approvals, **Land when
approved** is held: asking ahead is for changes that are what they say. The better way out is usually the
banner's: have the description say what the change does, or have the change do only what it says.

## Compare revisions

The switch at the top right chooses what you read: `v1`, `v2`, or `v1 → v2`, which shows only what changed between
two revisions. If the target branch moved in between, the page says that a file may also show changes that came
from it.

A new revision never replaces the diff you are reading: a notice offers it ("You are reading v1. v2 is the
latest revision.").

## Come back to a review

When the latest revision is one you have not looked at, the page says so and offers the difference: "refactor-agent answered
3 instructions in v2", or "This changed after you last reviewed it, at v1". You have looked at a revision once you
approve it or comment while it is the latest. The offer goes away then.

## Large changes

A binary file and a file with more than 3,000 changed lines are listed without lines. A revision keeps its
first 3,000 files and says so when there were more. A page draws about 4,000 lines; the files after that open
one at a time with "Show this file".

## Discuss in threads

A thread is a conversation about one line of the change, or about the change as a whole.

- **Start one on a line:** click its line number in the diff (`C` starts one too). Without JavaScript, use
  **Start a thread** on Activity and give the file and the line.
- **About the whole change:** **Start a thread** with "The whole change".
- **Reply:** anyone who can read the review can comment and reply. Comments are plain text, at most 10,000
  characters.
- **Send it now or with others:** **Add to batch** keeps the comment to yourself until you send them all together
  ([Send several comments together](instruct-an-agent.md#send-several-comments-together)). **Send now**, or **Note for
  people** on an agent's review, posts it at once. `Ctrl Enter` adds it to the batch.
- **Resolve or reopen:** whoever started the thread, the review's author and anyone with write access.

A thread is drawn under its line on Diff and in the order of events on Activity, between the revisions, approvals and
landings. There **Open**, **Instructions** and **Resolved** narrow the list, each with its count.

A new revision moves threads with their lines. Vintage follows each line through the difference between the
two revisions, renames included. When the line was rewritten or removed, the thread stays on the revision it
was written on and is marked "Outdated", with the line it was about.

On a review an agent opened, a comment can be sent as an instruction:
[Instruct an agent](instruct-an-agent.md).

## Descriptions and comments are Markdown

What a change says it does, why, and every comment are drawn as GitHub draws Markdown: headings, bold and
italic, lists and task lists, links, inline code and code blocks, quotes, tables and strikethrough. A line
break you type is a line break on the page.

Three things differ from GitHub, on purpose:

- An image is shown as a link with its description. Opening a review loads nothing from another site.
- HTML written into the text is shown as text, never run.
- A link goes only to a web address or a mail address; anything else is plain text.

Claims, what the intent check found and the model check's summary stay plain sentences.

## The page updates itself

A new comment, an approval, a resolved thread or a revision that has been read appears without a reload. A part
of the page you are typing in is left alone until you are done.

## See also

- [Read a diff](read-a-diff.md): one column or two, and blame
- [Approve a change](approve-a-change.md)
- [Keyboard shortcuts](../../reference/keyboard-shortcuts.md)
- [Risk ordering](../../explanation/risk-ordering.md)
