---
description: Every size, count and time limit in Vintage, in one place.
---

# Limits

## A review

| What | Limit |
| --- | --- |
| Title | 200 characters, one line |
| Intent, why | 8,000 characters each; longer text is cut |
| Claims | 12, each 300 characters |
| Intent findings | 50 per revision; past that, the first 50 files that go beyond what the review says |
| Comment or reply | 10,000 characters, plain text |
| The line quoted with a thread | 400 characters |
| A reviewer agent's verdict summary | 2,000 characters |
| Agent reviews a policy rule asks for | 3 per review; after that a person asks |

## A revision

| What | Limit |
| --- | --- |
| Files | The first 3,000 are kept; the revision says so when there were more |
| Changed lines in one file | 3,000; beyond that the file is listed without lines, as a binary file is |
| One line | 2,000 bytes are kept |
| The diff as Git gives it | 24 MB |
| Lines drawn on one page | About 4,000; the files after that open one at a time |
| Hunks searched for moved blocks | 400 |
| Repacking a mirror | Past 20 packs or 5,000 loose objects, looked at once an hour; 30 minutes for one mirror. What no branch and no revision reaches is kept two weeks |
| Code search | A query of 2 to 200 characters; 20 repositories a search; 200 matching lines a repository and 50 a file; a line is cut at 400 characters; 5 seconds and 1 MB a repository; 30 searches a minute for one person or agent (`SEARCH_RATE_LIMIT`) |
| Model check | `INVARIANTS.md` up to 64 KB and a diff up to 400 KB, else nothing is sent; at most 20 findings a revision; a summary of 1,500 characters and a finding of 500; one check a revision; a busy provider is asked 3 times; an answer is waited for 5 minutes |
| Model suggestion for conflicts | 200,000 characters of conflicts, else nothing is sent; 50,000 characters of lines a conflict; asked once for the same two commits |
| Conflicts on one page | 100; a file past that is only named |
| Blame | One file at a time, for at most 2,000 earlier lines; past that the page says so |
| Lines in one answer of `vintage_get_review_diff` | About 4,000; the files after that are named in `left_out`. The same for `vintage_get_conflicts` |

## Lists

| What | Limit |
| --- | --- |
| Reviews listed in the inbox | 300 |
| Reviews approved by "Approve all" at once | 100 |
| Commits on a landing page that can be reverted | The newest 30 |

## Notifications

| What | Limit |
| --- | --- |
| Shown under For you | The newest 100 |
| Kept | 90 days; the worker removes older ones once a day |
| Slack channels per organization | 1 |
| Slack address | 500 characters, `https://hooks.slack.com/services/...` only |
| Waiting for Slack to answer | 10 seconds; a post is tried 3 more times |

## Insights

| What | Limit |
| --- | --- |
| Periods | The last 7, 30 or 90 days |
| Reviews counted per repository | The latest 2,000 opened in the period; the page says when there were more |
| Check runs counted | The latest 100,000 of the period and the one before it; the page says when there were more |
| Checks listed under Continuous integration | The 5 that failed most |
| Default branch counted as failing | Until the check passes; 7 days when it never reports again |

## Policy

| What | Limit |
| --- | --- |
| Document | 32 KB |
| Rules | 50 |
| Path patterns per rule | 20, each 200 characters |
| Approvals a rule may ask for | 10 |
| A draft with errors is kept | 30 minutes |

## Agents

| What | Limit |
| --- | --- |
| Agents per organization | 100 |
| Agent name | 2 to 39 lower-case letters, digits or hyphens. `vintage`, `admin`, `system` and `github` are taken |
| Repositories one agent may list | 500 |
| Calls per agent per minute | 300 (`AGENT_RATE_LIMIT`); then a 30-second wait |
| Wrong tokens per address per minute | 20 |
| One wait for work | 50 seconds |
| Instructions per thread | 3; then a person takes it |
| Pending comments per person per review | 50 |
| Text drawn as Markdown | 60,000 characters; longer text is drawn plain |
| Diff lines of context with a batch comment | 3 either side |
| Repairs per review after a failed landing | 3 |
| Repairs per review after a failed proof | 3, counted apart from landing's |
| Proved landings a policy may ask an agent to earn trust with (`trust.after`) | 1 to 100 |
| Approvals a revert Vintage built may need (`reverts.approvals`) | 0 to 10 |
| Strikes shown on an agent's page | The 5 newest |
| Progress line | 300 characters |
| Request body | 1 MB |
| "Online" after the last call | 2 minutes |

## Background jobs

How many of each the worker runs at once. The others wait in their queue.

| Job | At once |
| --- | --- |
| Reading revisions | 4 |
| Stepping landing queues, writing pull requests, taking in webhooks, syncing installations | 2 each |
| Asking a model: checks, and proposals for conflicts | 2 each |
| Looking for conflicts, reading pull requests, posting to Slack | 1 each |

## Landing

| What | Limit |
| --- | --- |
| Reviews tested in one batch | 4, touching different files |
| Wait for checks | 60 minutes (`LANDING_CHECK_TIMEOUT_MINUTES`, 1 to 1440) |
| Named checks per repository | 20 |
| The worker looks at every queue | Every 20 seconds |

## Proofs

| What | Limit |
| --- | --- |
| Test files named by a fix | 1 to 20 |
| Proofs per revision | 1; a newer revision stops the proof of the one before |
| Wait for checks on the proof's commits | The landing's wait above |
| Proofs built at once | 2 (the `proof` queue) |

## GitHub

| What | Limit |
| --- | --- |
| A webhook delivery | 5 MB |
| What GitHub said about a person's access is remembered | 10 minutes |
| Polling | Every 30 seconds without a webhook, every 10 minutes with one (`GITHUB_POLL_SECONDS`, at least 10) |
| The setup page waits for GitHub | 1 hour |

## Sign-in

| What | Limit |
| --- | --- |
| A session | 8 hours |
| Sign-in attempts (local accounts) | 5 per minute for one address and email, 20 per minute for one address |

## See also

- [Configuration](configuration.md): the limits a variable changes.
- [MCP tools](mcp-tools.md), [HTTP API](http-api.md)
