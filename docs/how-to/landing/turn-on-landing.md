---
description: Let Vintage test and land approved reviews for a repository, and prepare GitHub and CI for it.
---

# Turn on landing

Where a repository has landing on, an approved review reaches the default branch through Vintage instead of a
merge button. It is off by default, per repository, and only owners of the organization can change it.

## Prepare GitHub

1. **Run CI on the landing branches.** Vintage pushes the commit that would land to `vintage/landing/<n>` and
   waits for its checks. In GitHub Actions:

   ```yaml
   on:
     push:
       branches: [main, "vintage/landing/**"]
   ```

2. **Let the app push to the default branch.** Where a branch protection rule or a ruleset applies, add the
   Vintage app to those who may bypass it.
3. **Let the app write workflow files.** Landing a change to `.github/workflows` needs its Workflows permission. An
   app created before Vintage asked for it gets it by hand: [New permissions](../operate/upgrade.md#new-permissions).

## Turn it on

Open **Settings**, **Repositories**, and turn on **Land** in the repository's row. That is all a repository
with CI needs: Vintage waits for the checks GitHub requires on its default branch. The row also has switches for
pull requests, the automatic revert and the model check. Press **Change** to say more.

![The landing settings of one repository](../../assets/repository-landing.webp)

| Setting | Meaning |
| :--- | :--- |
| Land approved reviews onto `main` through Vintage | The switch |
| Wait for CI on the commit it would become | The default. A batch lands when its checks pass |
| Do not wait: this repository has no CI | A change lands at once, untested |
| Checks that must pass | One name per line, as GitHub shows them (for example `unit`), at most 20. Empty: wait for the checks GitHub requires, or for every check that reports when it requires none |
| When `main` starts failing, find the commit and open its revert | On by default. See [Find the failing commit](find-the-failing-commit.md) |

Each setting is saved as you change it (without JavaScript, press **Save**). The row shows "Lands through Vintage" and what it waits for.

## Which checks count

- **Named checks:** all of them must pass; a named check that has not reported keeps the batch waiting. Other
  checks are ignored.
- **No names, and GitHub requires checks:** the ones it requires on the default branch, by branch protection or a
  ruleset. Vintage copies them at each sync (**Sync now** after you change them on GitHub), and the row says "as on
  GitHub". They have to run on `vintage/landing/*` too. Vintage's own `vintage/review` status is left out.
- **No names, and GitHub requires none:** every check that reported on the commit must pass, and at least one must report.
- A check run that GitHub reports as successful, neutral or skipped has passed; any other conclusion has
  failed.

A batch that hears nothing for `LANDING_CHECK_TIMEOUT_MINUTES` (default 60, 1 to 1440) is stopped with "No
check reported on ... CI has to run on branches named vintage/landing/*."

## Land a review

On the review, **Land V-12** needs write access to the repository. Asked before the approvals are in (the
button then reads **Land when approved**), the review lands the moment it has them. The agent that wrote a
review asks with `vintage_request_land`.

**Take out of the queue** takes the request back. A change already under test leaves its batch, which is
tested again without it.

## Watch the queue

**Landing** in the top bar (`G` then `L`) lists every repository with its default branch's health and its
queue. A repository's page shows what is in line, what is under test with its checks, what did not land and
why, and the activity.

![The landing page of a repository](../../assets/landing.webp)

## Turn it off

Untick the switch and **Save**. Reviews are then read and approved in Vintage and merged elsewhere. An archived
repository cannot land anything.

## See also

- [When a landing fails](when-a-landing-fails.md)
- [The landing queue](../../explanation/the-landing-queue.md): why it works this way.
- [The GitHub App](../../reference/github-app.md): the branches Vintage writes.
