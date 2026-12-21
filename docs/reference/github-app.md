---
description: What the Vintage GitHub App may do, which events it hears, and every branch, ref, status and comment Vintage writes on GitHub.
---

# The GitHub App

Vintage works through one GitHub App that you own. `/setup` creates it from a manifest;
[Create the GitHub App](../how-to/install/create-the-github-app.md) is the guide. This page lists what the app
is and what Vintage does with it.

## Permissions

| Permission | Level | For |
| --- | --- | --- |
| Contents | read and write | Fetch code into the mirror, push landing and review branches, move the default branch |
| Metadata | read | List the installation's repositories |
| Checks | read | Read what CI says about a commit under test |
| Commit statuses | read and write | Read CI statuses, and report the `vintage/review` status |
| Workflows | read and write | Push a landing commit that changes a file in `.github/workflows`. GitHub refuses it from an app without this |
| Pull requests | read and write | Mirror a review as a pull request, and read the ones opened on GitHub |
| Members (organization) | read | Members and teams, who decide what a person may review and approve |

## Events

Subscribed only where the app has a webhook:

| Event | Vintage then |
| --- | --- |
| Push | Adds a revision to an open review that follows the branch; notices a push to the default branch |
| Check run, Status | Reads what CI says about a commit under test for landing |
| Check suite | Is recorded; nothing more is done with it |
| Pull request | Adopts, updates, closes or marks as merged the review of a pull request, where the repository mirrors them |
| Repository, Membership, Organization, Team | Syncs the organization: repositories, members and teams |

GitHub also sends `installation` and `installation_repositories` to every app: an installation that is removed
or suspended stops, and anything else syncs the organization.

Each delivery is checked against the webhook secret (`X-Hub-Signature-256`), stored, and handled once by the
worker. A delivery larger than 5 MB is refused.

## Addresses

| Field on GitHub | Address |
| --- | --- |
| Homepage URL | `<APP_URL>` |
| Callback URL | `<APP_URL>/auth/github/callback` |
| Setup URL | `<APP_URL>/setup/installed`, with "Redirect on update" |
| Webhook URL | `<APP_URL>/webhooks/github` |
| Manifest redirect | `<APP_URL>/setup/github/callback` |

The app is created private: only the account that owns it can install it.

## Without a webhook

GitHub refuses an app whose webhook address it cannot reach. Where `APP_URL` is one of these, the app is created
without a webhook and without events, and the worker asks GitHub instead:

- `localhost`, or a name ending in `.localhost`, `.local`, `.internal` or `.test`
- a name without a dot
- a private or link-local network address (`10.x`, `172.16` to `172.31`, `192.168.x`, `127.x`, `169.254.x`, and
  their IPv6 counterparts)

[Webhooks or polling](../how-to/operate/webhooks-or-polling.md) says what the worker asks and how often.

## What Vintage writes on GitHub

| What | Name | When |
| --- | --- | --- |
| A branch under test | `vintage/landing/<number>` | A batch of the landing queue. CI has to run on these branches |
| The default branch | | Moved to the tested commit, by a push that names the commit it expects to replace |
| A revert branch | `vintage/revert/<first 12 characters of the commit>` | "Revert" on a landing page or a landed review |
| A branch for a review of a bare commit | `vintage/review/<review number>` | Where the repository mirrors reviews as pull requests. Removed when the review ends |
| A commit status | `vintage/review` | Where the repository mirrors reviews: pending with what the policy still needs, success with "Approved in Vintage" |
| A pull request | | Where the repository mirrors reviews: title, body, and a comment when it lands |

Inside a pull request's body Vintage replaces only the block between `<!-- vintage:start -->` and
`<!-- vintage:end -->`.

In its own mirror, never on GitHub, every revision is pinned under `refs/vintage/` so its commits stay readable
after the branch is deleted.

### The landed commit

One commit per review, squashed onto the tip of the default branch.

| Part | Value |
| --- | --- |
| Author | The review's author: `<login>@users.noreply.github.com` for a person, `<name>@agents.vintage.invalid` for an agent |
| Committer | Vintage |
| Message | The title with the review's number, the intent, a `Review:` link and an `Approved-by:` line per approver |

## What the app must be allowed to do

Where a branch protection rule or a ruleset applies to the default branch, add the app to those who may bypass
it: Vintage pushes the tested commit directly.

## Stored credentials

`/setup` stores the app's id, slug, client id, client secret, webhook secret and private key in the `settings`
table, the secrets sealed with `VINTAGE_SECRETS_KEY`. The `GITHUB_*` variables win over them when they name the
whole app ([Configuration](configuration.md)). Another process learns of a finished setup within 30 seconds.

## See also

- [Git and GitHub](../explanation/git-and-github.md)
- [Mirror reviews as pull requests](../how-to/pull-requests/mirror-reviews-as-pull-requests.md)
- [Turn on landing](../how-to/landing/turn-on-landing.md)
