---
description: How continuous integration does, how long changes take from opened to landed, why landings stop, and which teams are waited on.
---

# Read insights

**Insights** (`G` then `N`) shows, for the repositories you can read, how CI did and how changes moved over the last 30 days.
Switch to 7 or 90 days at the top. Click a repository's name to see only that repository; **All repositories**
goes back. The page only reads: it changes nothing, and it shows only rows Vintage already keeps.

## Continuous integration

Four figures, each compared with as many days before when CI ran then:

| Figure | What it measures | What to do when it gets worse |
| :--- | :--- | :--- |
| Pass rate | Pushes whose checks all passed the first time they ran | Catch more before pushing: the same checks locally, or in the agent's instructions |
| Time to a result | From the first check starting to the last one finishing: the median, and what 90% stayed within | Split or cache the slowest check |
| Time to recover | How long a default branch failed, from the check that broke it until it passed again. A branch that fails now is named | Revert first, then fix; see [Find the commit that broke the default branch](../landing/find-the-failing-commit.md) |
| Flaky commits | Pushes where a check failed and then passed on the same commit | Repair or remove the check: nobody can trust its answer |

**Results** counts the pushes that passed and failed, and **Time to a result** draws the median and the 90th percentile:
a column or point per day, or per week for 90 days. A day without CI is a gap. Point at a day to read its numbers, or open
**Show as a table**. Below, the five checks that failed most, with how often they failed, on how many commits they were
flaky, and how long they take.

How it counts:

- A push is a commit on a branch. The same commit tested before it lands and again on the default branch counts twice.
- Only the checks a push started count. What runs on its commit later, by a schedule or by hand (a nightly run, a backup),
  is left out: it says nothing about the push.
- Only the first answer of a check counts for passing. Running it again changes only **Flaky commits**.
- Pushes CI did not finish (cancelled, mostly by a newer push) and checks that were skipped count neither way.
- The commits Vintage pushes only to ask CI a question, for [proofs](../../explanation/proofs.md) and bisects, are left out.
- Where the repository names the checks that must pass to land, only those count.
- Only GitHub check runs count: GitHub Actions and apps. Commit statuses do not say when they started.
- Where GitHub cannot reach Vintage, it knows only the commits it asks about: those under test for landing, and the latest one that landed.

## Flow

One row per repository, for the reviews opened in the period:

| Column | What it measures |
| :--- | :--- |
| Opened, Landed | How many reviews were opened, and how many of them landed |
| Opened to approved | From the review being opened to the approval that met its policy. A revision the policy asked nothing of counts as approved when it arrived |
| Approved to asked | From that approval to someone asking Vintage to land it |
| Asked to landed | From the landing being queued to the default branch moving |

Each shows the median, with the 90th percentile under it when it differs. A dash means there was nothing to
measure. The revision measured is the one that landed, or the latest one when none did. An approval from the
supervisor of the agent that wrote the change does not count for a team, as on the review itself.

## Landings

How many landings finished in the period: landed, did not land (with the share of those that finished), and taken
out of the queue. Below, why the others stopped, the most frequent first, with the latest review each happened to:

| Reason | What happened |
| :--- | :--- |
| Conflict with the default branch | The change no longer merged |
| Checks failed | A check failed on the tested commit |
| No check reported | CI did not run on the `vintage/landing/*` branch |
| Checks did not finish in time | The checks were still running when the time ran out |
| The default branch could not be moved | GitHub refused the push; see [When a landing fails](../landing/when-a-landing-fails.md) |
| The commit to test was refused | GitHub did not take the `vintage/landing/*` branch; see [When a landing fails](../landing/when-a-landing-fails.md) |
| Something else | Any other reason |

A batch that failed together and was tested again one by one is counted by what happened to each change alone.

## Waiting on

One row per team a policy asked an approval from, and one for **Anyone with write access**:

- **Median wait**: from a revision arriving to the approval that met that team's requirement, for revisions that
  arrived in the period. The bar compares the teams with each other.
- **Reviews**: how many reviews waited on the team.
- **Waiting now**: open reviews whose latest revision still waits on the team, with the longest wait.

The row with the longest wait, finished or still going on, comes first: that is where changes queue up. A
requirement on a revision that was replaced before it was met is not counted. Insights is about teams, never
about one person.

## See also

- [Limits](../../reference/limits.md#insights)
- [Approve a change](approve-a-change.md)
