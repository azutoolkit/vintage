---
description: What Vintage reads from Git, what it asks GitHub, what it writes there, and how a review and a pull request are two views of one change.
---

# Git and GitHub

Vintage sits over Git and GitHub; it replaces neither. Code lives in your repositories on GitHub. People and
agents push there with the access they already have. Vintage reads what was pushed, and writes back only the
default branch, a few branches of its own and, where you ask for it, pull requests.

## Code comes from Git

Code is read from Git, never through the GitHub API and never from a form or an agent's call.

Each repository has one bare **mirror**, a copy Vintage keeps on its own disk. To read a revision the worker
fetches the repository into the mirror, finds where the branch left its target, and stores the diff from there.

- Every branch is fetched but `gh-pages`, where a published site keeps all its builds: that one only while it is the
  repository's default branch, or an open review starts from it or goes into it.
- The mirror is fetched with a short-lived installation token that is passed to Git in its environment, never
  in a URL or an argument.
- Every revision is pinned under `refs/vintage/`, so its commits stay readable after the branch is deleted on
  GitHub.
- Git runs with a clean environment, a timeout and a cap on its output, and reads no personal configuration.
- Git's use of memory is bounded, whatever the size of the repository, and it never repacks a mirror by itself. The
  worker does: once an hour it looks at every mirror and repacks, one at a time, those that have collected more
  than 20 packs or 5,000 loose objects. Reviews are read and fetched meanwhile.

**The web process and the worker must see the same mirror directory**: one volume when they run in different
containers, a shared filesystem on different machines. A lost mirror is fetched again; only a revision whose
branch is gone on GitHub cannot be read again.

## People, teams and access come from GitHub

An organization, its repositories, members and teams are what the last sync read from GitHub. Vintage has no
member list of its own.

- A person sees the organizations whose member list holds their GitHub account.
- Whoever can read a repository on GitHub can see its reviews, open one and add a revision.
- Approving, instructing an agent and asking to land need write access to the repository on GitHub.
- Owners of the GitHub organization are its admins in Vintage.

A repository that is not private is readable by every member. Other answers come from GitHub and are remembered
for ten minutes.

## How Vintage hears about changes

By webhook, where GitHub can reach it, and by asking, where it cannot. The worker's round fetches the
repositories that have an open review or a change in the landing queue, gives a review a revision when its
branch moved, reads what CI says about the commits under test, and adopts pull requests where a repository
mirrors them. With webhooks on, the same round runs every 10 minutes and catches a missed delivery.

Everything the round does is safe to repeat, which is why it can run in both cases.
[Webhooks or polling](../how-to/operate/webhooks-or-polling.md) has the details.

## A review and a pull request: two views of one change

Mirroring is off by default, per repository. With it on:

- **A review gets a pull request.** Its title is the review's; its body is the intent, the why and the claims,
  followed by a block Vintage keeps current: a link to the review, the revision, the risk, what is still needed.
- **A commit status `vintage/review`** on the head commit: pending with what the policy still needs, success
  once approved. A branch protection rule can require it.
- **A pull request opened on GitHub becomes a review**, with its author and its description as the intent. New
  commits add revisions, closing it closes the review, and merging it on GitHub marks the review as landed
  outside Vintage.
- **Landing closes the pull request** with a comment naming the landed commit.

Comments stay in Vintage. Threads, approvals and instructions to agents are not copied to GitHub, and comments
made on GitHub are not read. The pull request is there so that people and tools that look at GitHub see the
change and where it stands; the conversation has one home.

Pull requests from forks are not adopted: Vintage reads code from the repository itself.

## What Vintage writes

| On GitHub | When |
| --- | --- |
| The default branch | A tested batch lands |
| `vintage/landing/...` branches | A batch is under test |
| `vintage/revert/...` and `vintage/review/...` branches | A revert, or a mirrored review of a bare commit |
| A pull request, its body and the `vintage/review` status | Only where the repository mirrors reviews |

Nothing else. [The GitHub App](../reference/github-app.md) lists the permissions this takes.

## Without GitHub

For development, the specs and the demo seed, repositories can be bare Git repositories in a local directory,
and every member may write. Production and staging ignore that setting.

## See also

- [The GitHub App](../reference/github-app.md)
- [Mirror reviews as pull requests](../how-to/pull-requests/mirror-reviews-as-pull-requests.md)
- [Architecture](architecture.md)
