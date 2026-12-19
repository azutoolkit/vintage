---
description: What to back up, how to dump and restore the database of the Docker bundle, and what needs no backup.
---

# Back up and restore

## What to back up

| Keep | Why |
| :--- | :--- |
| The database | Reviews, revisions, threads, approvals, policies, agents, the sealed GitHub App key |
| `deploy/.env` | `VINTAGE_SECRETS_KEY` opens the sealed key; `POSTGRES_PASSWORD` opens the database |

Keep the two apart from each other: the dump holds the sealed secrets, the file holds the key that opens them.

The Git mirrors need no backup: a lost mirror is fetched again from GitHub. Only a revision whose branch was
deleted there cannot be read again. Redis needs none either: it holds queued jobs, live-update messages and
rate-limit counters.

## Back up the database

```bash
docker compose -f deploy/compose.yml exec -T postgres pg_dump -U vintage -Fc vintage > vintage.dump
```

## Restore

Restore into an empty database, then start the bundle:

```bash
docker compose -f deploy/compose.yml exec -T postgres pg_restore -U vintage -d vintage --clean --if-exists < vintage.dump
```

```bash
docker compose -f deploy/compose.yml up -d
```

Put the `deploy/.env` that belongs to the dump in place first. With another `VINTAGE_SECRETS_KEY` the stored
GitHub App key cannot be opened, and the app has to be
[replaced](../install/create-the-github-app.md#replace-the-app).

## If Redis is lost

Queued jobs are lost with it. Open reviews stay, and these start the work again:

- **Sync now** under Settings, Repositories;
- **Check for new commits** on a review;
- **Try again** on a revision that could not be read.

The worker looks at every landing queue every 20 seconds, so a queue does not stand still.

## See also

- [Upgrade](upgrade.md): back up before one.
- [Security](../../explanation/security.md): how secrets are stored.
