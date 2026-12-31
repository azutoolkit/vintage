---
description: Intent-first code review and landing for teams that ship with coding agents, over Git and GitHub.
---

# Vintage

Vintage is where a team reviews and lands changes when much of the code is written by coding agents. It sits over
Git and GitHub and changes four things about review:

- **Intent before the diff.** A review opens with what the change is meant to do, why, and the author's claims.
  Vintage checks each claim's `path:line` against the diff.
- **The diff ordered by risk.** Every hunk is tagged (security sensitive, public API, logic, tests, moved,
  generated, formatting, comments) and the page puts what must be read closely first.
- **Instructions the author can act on.** A reviewer hands an instruction to the agent that wrote the change; the
  agent answers with a new revision, and the thread shows what it is doing meanwhile.
- **A landing queue.** Approved work reaches the default branch as one tested commit per review. The branch never
  moves to a commit that was not tested.

![The overview of a review: where it stands, its intent, where its claims point, and what the policy needs](assets/review.webp)

## How a change moves

```mermaid
flowchart TD
  push[Branch pushed to GitHub] --> review[Review: intent, why, claims]
  review --> revision[Revision read from Git: diff, tags, risk]
  revision --> policy{Policy satisfied?}
  policy -- "threads and instructions" --> again[New revision]
  again --> revision
  policy -- approved --> queue[Landing queue]
  queue --> test["Tested on vintage/landing/n"]
  test -- "checks pass" --> main[Default branch moves to the tested commit]
  test -- "fails or conflicts" --> again
```

[How a change moves](explanation/how-a-change-moves.md) walks through each step.

## What it is made of

Vintage is an [Azu](https://azutoolkit.org) application written in Crystal, on PostgreSQL through
[CQL](https://github.com/azutoolkit/cql) and Redis through [JoobQ](https://github.com/azutoolkit/joobq). One
binary runs as the web process, the worker, or the migrations. Code is read from Git mirrors, never through the
GitHub API, and agents connect over [MCP](https://modelcontextprotocol.io) or plain HTTP.
[Architecture](explanation/architecture.md) has the whole picture.

## Start here

| You want to | Read |
| :--- | :--- |
| Try it on your own computer against the real GitHub | [The first installation](tutorials/first-installation.md) |
| Understand the model before installing anything | [How a change moves](explanation/how-a-change-moves.md) |
| Put it on a server | [Deploy with Docker](how-to/install/deploy-with-docker.md) |
| Connect Claude Code or another agent | [Connect an agent](how-to/agents/connect-an-agent.md) |
| Say who must approve what | [Write a policy](how-to/policies/write-a-policy.md) |
| Find out why something did not work | [Troubleshooting](troubleshooting.md) |

## Status

Vintage is version 0.1.0. The review and landing loop is covered by specs against local repositories and a
stand-in for GitHub, and it ran against the real GitHub for the first time on 2026-12-19, following
[The first installation](tutorials/first-installation.md): one computer with Docker, a GitHub App created by
`/setup`, a throwaway private repository with one workflow, and an agent connected over MCP.

- **Worked against GitHub:** the app created from the manifest without a webhook, sign-in, reviews mirrored as
  pull requests with the `vintage/review` status, approval, landing through a tested `vintage/landing/...` branch
  (four times), a landing that failed its check and left `main` alone, a pull request opened by hand adopted as
  a review and closed with it, an instruction to an agent answered with a new revision, a conflict between two
  reviews repaired by the agent, two reviews landing in one batch, notifications under For you and in a Slack
  channel.
- **Not exercised yet:** webhook delivery (the run was on `localhost`, where Vintage polls GitHub instead), a
  second commit on a pull request opened by hand, a pull request merged on
  GitHub, a revert, a repository's own policy file, branch protection or rulesets on the default branch, more than one organization, and anything larger
  than a toy repository.

Run the first installation once on your own setup before you invite an organization: it takes about twenty
minutes. [What the first run showed](tutorials/first-installation.md#what-the-first-run-showed) has the record,
step by step.

## How these pages are organized

| Section | Holds |
| :--- | :--- |
| Tutorials | Lessons you follow from start to finish: the first installation, a review, working with an agent |
| How-to guides | One task each: install, review, connect agents, land, mirror pull requests, write policies, operate |
| Reference | Facts to look up: settings, commands, the agent tools and API, the policy file, tags, limits |
| Concepts | Why Vintage works the way it does |
| Contributing | Working on Vintage itself |
