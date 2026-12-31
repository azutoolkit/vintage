---
description: The processes, stores and libraries Vintage is made of, and how a request, a job and a live update travel between them.
---

# Architecture

Vintage is one binary that runs as two long-lived processes, with PostgreSQL, Redis and a directory of Git
mirrors behind them.

```mermaid
flowchart TD
  browser[Browser] --> web
  agent[Coding agent] -- "MCP, HTTP" --> web
  github[GitHub] -- webhooks --> web
  web[web process] --> pg[(PostgreSQL)]
  web -- jobs --> redis[(Redis)]
  redis -- jobs --> worker[worker process]
  worker --> pg
  worker --> mirrors[(Git mirrors)]
  web --> mirrors
  worker -- "Git, API" --> github
  worker -- "something changed" --> redis
  redis -- "something changed" --> web
```

## The processes

| Process | Does | Keeps state |
| --- | --- | --- |
| `vintage-server web` | Pages, the MCP server and the JSON API for agents, the webhook address | No |
| `vintage-server worker` | Every Git and GitHub operation: syncing, reading revisions, the landing queues, mirroring pull requests, polling, repacking the mirrors; posting to Slack and removing old notifications | No |
| `vintage-server migrate` | Applies pending database migrations and exits | No |

Neither long-lived process keeps state of its own, so any number of each may run.

The web process answers quickly and hands slow work to the worker. Opening a review stores it and queues a job;
the page shows the revision as being read and updates itself when the worker is done.

## The stores

| Store | Holds | If it is lost |
| --- | --- | --- |
| PostgreSQL | Everything that matters: organizations, reviews, revisions and their diffs, threads, approvals, agents, landing queues, the sealed GitHub App credentials | Restore from a backup |
| Redis | Queued jobs, "something changed" messages, rate-limit counters | Queued jobs are lost; reviews stay, and the buttons that start work start it again |
| Git mirrors | A bare copy of each repository | Fetched again from GitHub |

## The jobs

| Job | Does |
| --- | --- |
| Sync an installation | Reads the organization's repositories, members and teams from GitHub |
| Process a webhook | Handles one stored delivery, once |
| Derive a revision | Fetches the mirror, stores the diff, tags it, works out what the policy needs |
| Land a repository | Steps one repository's landing queue |
| Check invariants | Where an owner switched it on: has the organization's model read a revision against `INVARIANTS.md`. The only job that calls a model provider |
| Mirror a pull request | Brings a review's pull request and status up to date |

A job that fails is tried again by the queue. Beside the jobs, the worker looks at every landing queue every 20
seconds and asks GitHub for news on a timer.

## Live updates

An open review page, the inbox, the landing pages and the agents page update themselves. The server sends "something changed"
over server-sent events (`/:org/reviews/:number/events`, `/:org/inbox/events`), never the content; the page then asks for itself again, so access is checked as for
any request.

- A new revision never replaces the diff someone is reading: a notice offers it.
- A part of the page someone is typing in is left alone until they are done.
- An announcement that cannot be sent is logged and never fails the request that made the change.

Web processes and the worker pass these messages through Redis. The same channel wakes an agent that is waiting
for work.

A proxy in front of Vintage must pass `GET` requests that stay open without buffering them.

## A request's path

Every request passes the same handlers, in this order:

1. The agent gate: a call to `/mcp` or `/api/v1` is settled by its token before anything reads a cookie or a
   body.
2. The form-token check (CSRF) for everything else that writes.
3. The session, from an encrypted cookie.
4. Logging and error pages.
5. Security headers.
6. The sign-in gate: a signed-out visitor is sent to `/login`.
7. Static files, then the router.

## The interface

The interface is hand-written: one stylesheet of design tokens (light and dark) and one script that adds the
theme switch, the command palette and keyboard shortcuts. There is no Node build step and no CSS framework.
Every page renders completely without JavaScript; the script only adds conveniences.

## What each library does

| Library | Role in Vintage |
| --- | --- |
| [Azu](https://azutoolkit.org) | The web framework: endpoints with typed requests and responses, Jinja templates, handlers, the OpenAPI document of the agent API, pub/sub for live updates |
| [CQL](https://github.com/azutoolkit/cql) | Models, queries and migrations on PostgreSQL |
| [JoobQ](https://github.com/azutoolkit/joobq) | Background jobs on Redis |
| [Session](https://github.com/azutoolkit/session) | The signed-in session, kept in an encrypted cookie |
| [Authly](https://github.com/azutoolkit/authly) | Sign-in with GitHub |

## See also

- [Commands](../reference/commands.md)
- [Run on several machines](../how-to/operate/run-on-several-machines.md)
- [Security](security.md)
