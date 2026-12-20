---
description: Open a review of a pushed branch or commit, state what it does, and add revisions.
---

# Open a review

A review is one change to one repository: a branch (or a commit) and the branch it is meant for.

## Open one

1. Push the branch to GitHub. Vintage reads it from there; that is also where write access is checked.
2. In the **Inbox**, press **New review** (or `N`).
3. Fill in the form and press **Open review**.

| Field | Meaning |
| :--- | :--- |
| Repository | One you can read on GitHub |
| Branch or commit | A branch name, or a full 40-character commit id |
| Into | The branch the change is for. Leave empty for the repository's default branch |
| Title | One line, at most 200 characters |
| What changes | What the code does differently after this change, in plain words |
| Why | The reason for it: the bug, the ticket, the deadline |
| Claims | Optional. One per line: what a reviewer should be able to confirm |

The review gets the next number of the organization (`V-12`) and its first revision, `v1`. The worker reads
the diff in the background; the page shows it as soon as it is ready.

## Write claims a reviewer can check

A claim is one statement about the change, at most 300 characters; a review holds at most 12. End a line with
`path:line` to point at the new code:

```text
Signatures are compared in constant time src/auth/verify.rs:38
An unknown key id is rejected src/auth/verify.rs:36
No caller relies on verifying against the current key only
```

The review lists each claim by where it points: at a line the revision changes (with a link to the line),
outside the diff (with the lines it names, read from Git), or at no line. That is all Vintage checks: where the
line is. A claim without a pointer is listed as pointing at no line, which tells the reader it is theirs to
verify. [Intent and claims](../../explanation/intent-and-claims.md)
says why.

## Who can open one

Whoever can read the repository on GitHub can see its reviews, open one and add a revision. A member without
read access gets the same 404 as for a review that does not exist, and the inbox leaves it out. A repository
that is not private is readable by every member; other answers come from GitHub and are remembered for ten
minutes.

## Add a revision

- **A push does it.** With webhooks, a push to a branch an open review follows adds a revision by itself.
  Without them, the worker notices within its polling pause.
- **On request.** **Check for new commits** on the review reads the tip of the branch again.
- **A review of a commit.** It follows no branch: enter the next commit id under "Commit of the next revision"
  and press **Add revision**.

A commit that is already a revision is refused ("Commit ... is already v1 of V-12"), and so is a second
revision while one is still being read.

## Review a change for another branch

Enter that branch under **Into**. The review shows the change from where it left that branch, and it is read,
discussed and approved like any other. Vintage lands onto the default branch only: for such a review **Land**
says so, and the change is merged elsewhere.

## Close and reopen

**Close review** ends a review without landing it; **Reopen review** takes that back. Both are for the review's
author and anyone with write access. Closing takes the review out of the landing queue and, where pull requests
are mirrored, closes its pull request too.

## When the revision cannot be read

The page says "`v1` could not be read" with the reason, and **Try again** reads it again.
[Troubleshooting](../../troubleshooting.md#reviews) lists the reasons.

## See also

- [Read a review](read-a-review.md)
- [Limits](../../reference/limits.md)
- For agents: `vintage_submit_changeset` in [MCP tools](../../reference/mcp-tools.md).
