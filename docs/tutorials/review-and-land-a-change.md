---
description: Open a review, read it in the order Vintage suggests, approve it and land it, one screen at a time.
---

# Review and land a change

In this tutorial you take one small change from a pushed branch to a commit on `main`. You will open a review,
read it, approve it as a second person and land it through the queue.

It continues from [The first installation](first-installation.md): you need a running Vintage, a repository
the GitHub App can see with a CI workflow that runs on `vintage/landing/**`, and two members with write access
(the person who opens a review cannot approve it).

{% hint style="info" %}
Working on Vintage itself? The demo seed has open reviews in every state and needs no GitHub:
[Development setup](../contributing/setup.md). There, sign in as `dev@vintage.test`, turn on landing for a
repository and land a review that is already approved. The screens are the same.
{% endhint %}

## 1. Turn on landing for the repository

Open **Settings**, then **Repositories**, and press **Change** beside the repository.

![The landing settings of one repository](../assets/repository-landing.webp)

1. Tick "Land approved reviews onto `main` through Vintage".
2. Keep "Wait for CI on the commit it would become".
3. Leave "Checks that must pass" empty to wait for the checks GitHub requires (every check that reports, when it
   requires none), or name yours, one per line.

Each setting is saved as you change it.

The page says "`<owner>/<name>` lands through Vintage." and the row shows "Lands through Vintage".

## 2. Push a branch and open the review

Make a small change on a branch and push it:

```bash
git switch -c fix-onboarding-typos
```

```bash
git commit -am "Fix typos in the onboarding guide"
```

```bash
git push -u origin fix-onboarding-typos
```

In the **Inbox**, press **New review** (or `N`). Choose the repository, enter the branch under "Branch or
commit" and leave "Into" empty for the default branch. Then say what the change is for:

| Field | Write |
| :--- | :--- |
| Title | `Fix typos and a dead link in the onboarding guide` |
| What changes | `Two typos and the link to the on-call runbook are fixed in the onboarding guide.` |
| Why | `New joiners reported the dead link.` |
| Claims | `The runbook link points at the page that exists guides/onboarding.md:5` |

Press **Open review**. The page says "Reading v1 from Git" for a moment, then shows the review.

## 3. Read it

The line under the title says where the change stands ("Described", "Needs 1 approval") and its button leads to what to
read first. The **Overview** puts things in the order worth reading:

1. **What changes** and **Why**, as the author wrote them.
2. **Claims**, each marked with where it points: **In diff** (with a link to the line), **Outside diff** or
   **Unanchored**. Vintage checks only where the line is; whether the claim is true is yours to judge.
3. **What v1 needs**, at the right: one line per requirement of the policy, with the rule that asks for it.
4. On **Diff**, the files, grouped as **Read closely**, **Logic** and **Mechanical**. This change touches only a Markdown
   file, so it is "Low risk" and tagged "Comments and docs only".

Press `]` to jump to the next hunk that needs a close read, and `J` / `K` to move between files. `V` marks a file as viewed. Click a line
number to start a thread on that line.

## 4. Approve it

The author cannot approve their own review, so sign in as the second member (a private window does). In the
inbox the review sits under **Mechanical** with "Needs your approval".

Open it. The card **What v1 needs** says "Waiting for approval" and, under the button, "Your approval completes it."
Press **Approve v1** (or `A`).

The card now says "Approved" with your name, and **Landing**, below it, offers **Land V-...**.

## 5. Land it

Press **Land V-...**. The page says the review "is next to land", and the Landing panel moves through:

| Panel says | Meaning |
| :--- | :--- |
| Queued: "Next to land on main." | It waits for the worker to build the batch |
| Testing: "Being tested on top of main as `<commit>`. It lands when its checks pass." | The commit that would land is on `vintage/landing/<n>` and CI is running on it |
| Landed: "Landed on main as `<commit>`." | `main` moved to exactly the tested commit |

Open **Landing** in the top bar and choose the repository to watch it from the queue's side:

![The landing page of a repository: in line, under test, the default branch's health, activity](../assets/landing.webp)

On GitHub, the branch `vintage/landing/<n>` appears while the checks run and is removed afterwards, and `main`
has one new commit: its author is the review's author, its committer is Vintage, and its message carries the
title, the intent, a link to the review and who approved.

## What you did

You opened a review with its intent, read it by risk, approved one revision and landed it as one tested commit.

## Where to go next

- [Work with an agent](work-with-an-agent.md): the same loop with an agent as the author.
- [When a landing fails](../how-to/landing/when-a-landing-fails.md): what the queue does with a red check or a
  conflict.
- [Write a policy](../how-to/policies/write-a-policy.md): ask for a team's approval where it matters.
