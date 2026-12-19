---
description: Show every review as a GitHub pull request with a status, and turn pull requests opened on GitHub into reviews.
---

# Mirror reviews as pull requests

With mirroring on, a review and a pull request are two views of one change. It is off by default, per
repository, and only owners can change it, since it writes to GitHub.

## Turn it on

**Settings**, **Repositories**, **Change** beside the repository, tick "Mirror reviews as pull requests on
GitHub", **Save**. The row then says "Mirrored as pull requests".

The app needs the **Pull requests: read and write** permission and the **Pull request** event. An app created
by `/setup` before mirroring existed asks its owner to accept them once:
[Create the GitHub App](../install/create-the-github-app.md#an-app-made-before-pull-requests-were-mirrored).

## What a review gets on GitHub

- **A pull request.** Its title is the review's; its body is the intent, the why and the claims, followed by a
  block Vintage keeps current: a link to the review, the revision, the risk, what is still needed. Only that
  block, between `<!-- vintage:start -->` and `<!-- vintage:end -->`, is ever replaced. What the author writes
  around it on GitHub is left alone.
- **A commit status `vintage/review`** on the head commit: pending with what the policy still needs, success
  once approved. A branch protection rule can require it.
- **A branch, for a review of a bare commit:** `vintage/review/<number>`, removed when the review ends.

The review's header links to the pull request ("PR #12").

## What a pull request becomes in Vintage

A pull request opened on GitHub becomes a review, with its author (matched by GitHub login) and its description
as the intent.

| On GitHub | In Vintage |
| :--- | :--- |
| New commits | A new revision |
| A new title | Taken over |
| Closed | The review closes |
| Reopened | The review opens again |
| Merged | The review is marked landed outside Vintage and leaves the queue |
| A draft | Waits until it is marked ready |
| From a fork | Not adopted: Vintage reads code from the repository itself |

## Landing and closing

Landing closes the pull request with a comment naming the landed commit. Vintage lands a change as one new
commit, so GitHub shows "closed", not "merged". When a landing was tried and stopped, the pull request says so
and why.

**Close review** in Vintage closes the pull request too; reopening opens it again.

## What stays in Vintage

Threads, approvals and instructions to agents are not copied to GitHub, and comments made on GitHub are not
read. An agent keeps working through its tools, not through the pull request: the feedback it reads carries
`pull_request_url` only to link to.

## When GitHub refuses

Vintage calls GitHub only when what the pull request should say has changed. When GitHub refuses, the review
says so in one line ("The pull request on GitHub is out of date: ...") and the worker tries again.

## Without webhooks

Pull requests opened, pushed to or closed on GitHub are picked up by the worker's polling, within its pause:
[Webhooks or polling](../operate/webhooks-or-polling.md).

## See also

- [Git and GitHub](../../explanation/git-and-github.md): two views of one change.
- [The GitHub App](../../reference/github-app.md)
