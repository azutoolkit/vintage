---
description: Move a running Vintage to a newer version with the Docker bundle.
---

# Upgrade

## Before

[Back up](back-up-and-restore.md) the database. Migrations are reversible, but a downgrade is not automatic.

## Upgrade

Pull the new source, then build and start again:

```bash
git pull
```

```bash
docker compose -f deploy/compose.yml up -d --build
```

`migrate` runs first and applies the pending migrations; `web` and `worker` wait for it and restart on the new
image.

## Check

```bash
docker compose -f deploy/compose.yml ps
```

`migrate` exited with 0, `web` and `worker` are running. `GET /health` answers 200.

```bash
docker compose -f deploy/compose.yml exec web ./vintage-server version
```

## What an upgrade does to work in flight

- A review page that was open keeps working: its forms are accepted after the restart.
- The worker finishes the jobs it holds before it stops; a job that fails is tried again by the queue.
- A batch under test stays under test; the worker looks at every landing queue every 20 seconds.
- An agent waiting for work calls again when its wait ends.

## New permissions

When a version needs a permission the GitHub App does not have, GitHub asks the app's owner to accept it once:
the organization's settings, GitHub Apps, **Review request**. Until then the worker logs "Resource not
accessible by integration" for what needs it.

## See also

- [Commands](../../reference/commands.md)
- [Troubleshooting](../../troubleshooting.md)
