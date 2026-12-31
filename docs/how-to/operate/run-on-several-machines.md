---
description: Run more than one web process and worker against the same database, Redis and mirror directory.
---

# Run on several machines

Any number of `web` and `worker` containers may run against the same PostgreSQL and Redis. Three things must
be shared.

## Share the mirror directory

Code is read from Git mirrors under `VINTAGE_MIRRORS` (`/data/mirrors` in the image). **Every web process and
every worker must see the same directory**: one volume when they run in different containers on one machine, a
shared filesystem when they run on different machines. Put `/data` on it.

A fetch into a mirror runs one at a time across processes on the volume, and so does the repacking of one.

## Give every process the same settings

The same `APP_URL`, the same secrets (`CSRF_SECRET`, `SESSION_SECRET`, `SPARK_SECRET`, `SOCIAL_AUTH_SECRET`,
`VINTAGE_SECRETS_KEY`), the same `DATABASE_URL` and `REDIS_URL`.

## Count limits in Redis

The limits on agents' calls and on wrong tokens are counted per web process unless `THROTTLE_STORE=redis`
(`THROTTLE_REDIS_URL`, else `REDIS_URL`). The Compose bundle sets it.

## What is safe to run twice

| Work | How it stays single |
| :--- | :--- |
| A repository's landing queue | Stepped by one process at a time (a PostgreSQL advisory lock), whichever worker gets there |
| A polling round | One worker at a time, by an advisory lock |
| A review's pull request | Written by one process at a time |
| A webhook delivery | Stored once by its delivery id, handled once |
| Handing a task to an agent | Two calls never get the same task |
| Watching a task an agent holds, building a proof | A run on azu/runs (`agent-task-<task>-<n>`, `proof-<proof>`), kept in Redis: started once by its id, picked up by any worker, and carried on by another when one stops. `azu runs:list` lists them |

## Live updates

Web processes and the worker pass "something changed" messages through Redis (`PUBSUB_REDIS_URL`, else
`REDIS_URL`, else Redis on localhost), so a page open on one web process hears about a change made through
another. An agent's wait for work is woken the same way, and any web process can answer any agent call: the
MCP endpoint keeps no session.

## The load balancer

It must pass `GET` requests that stay open (server-sent events) without buffering, and let an agent's call to
`/mcp` or `/api/v1/work` stay open for up to 50 seconds.

## The database pool

`DATABASE_POOL_SIZE` sets the connections each process keeps (10 by default). Size PostgreSQL's
`max_connections` for the sum.

A landing step, the writing of a pull request and a polling round each hold one connection for their lock and use others
beside it. At most half of a process's pool is held that way; the next ones wait for their turn. If you give the
`landing` or `pulls` queue more workers, raise the pool with them: with 10 connections, 5 of these run at once.

## See also

- [Architecture](../../explanation/architecture.md)
- [Configuration](../../reference/configuration.md)
