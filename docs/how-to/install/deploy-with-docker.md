---
description: Run Vintage on one machine with Docker Compose, behind a TLS proxy, with its own PostgreSQL and Redis.
---

# Deploy with Docker

The bundle in `deploy/` runs everything on one machine with Docker Compose: the web process, the worker,
PostgreSQL 16, Redis 7 and a volume for the Git mirrors. To try it on your own computer first, follow
[The first installation](../../tutorials/first-installation.md).

## Before you start

- A machine with Docker and Compose, and `openssl`.
- A public https address for it, for example `https://vintage.example.com`.
- A TLS-terminating proxy you can put in front of `127.0.0.1:4000`.

## Write the settings

```bash
deploy/init-env.sh https://vintage.example.com
```

This writes `deploy/.env` (git-ignored, readable by you only) with fresh random secrets and prints the setup
code, which `/setup` asks for once. It never overwrites an existing file. Keep a copy of `deploy/.env`
somewhere safe: without `VINTAGE_SECRETS_KEY` the GitHub App's stored key cannot be read, and without
`POSTGRES_PASSWORD` neither can the database.

## Build and start

```bash
docker compose -f deploy/compose.yml up -d --build
```

This builds the image, applies the database migrations and starts the rest. On a network that re-signs HTTPS
the build stops at "certificate signer not trusted":
[Trust your network's certificates](trust-network-certificates.md) first.

Check that it is up:

```bash
docker compose -f deploy/compose.yml ps
```

`web` and `worker` are running and `migrate` exited with 0. `GET /health` answers 200 when the web process is
up; the image's health check calls it.

## Put a proxy in front

Point your address at a TLS-terminating proxy in front of `127.0.0.1:4000`.

- Sessions use `Secure` cookies, so sign-in needs https.
- The proxy must pass `GET` requests that stay open (server-sent events) without buffering them: the review
  page, the inbox and the landing pages update through them.
- Vintage adds the `Strict-Transport-Security` header only when it terminates TLS itself; behind a proxy, the
  proxy adds it.

`VINTAGE_BIND` and `VINTAGE_PORT` in `deploy/.env` say where the web container listens on the machine
(`127.0.0.1`, `4000`). Keep it on loopback behind the proxy.

## Create the GitHub App

1. Open `<APP_URL>/setup`, enter the setup code and create the app:
   [Create the GitHub App](create-the-github-app.md).
2. Clear `VINTAGE_SETUP_CODE` in `deploy/.env` and run the `up` command again. Setup stays closed while the
   code is unset.

## What runs

| Service | Does | Keeps |
| :--- | :--- | :--- |
| `web` | pages, the MCP server and API for agents, webhooks from GitHub | nothing |
| `worker` | every Git and GitHub operation, reading revisions, the landing queues | nothing |
| `migrate` | applies pending migrations and exits; `web` and `worker` wait for it | nothing |
| `postgres` | the data | volume `database` |
| `redis` | job queues, live updates, rate limits | volume `queue` |
| (shared by `web` and `worker`) | Git mirrors under `/data/mirrors` | volume `mirrors` |

All three Vintage services are one image and one server binary: `vintage-server web`, `vintage-server worker`, `vintage-server migrate`
([Commands](../../reference/commands.md)). Without the worker nothing syncs, no revision is read and nothing
lands.

## Use your own PostgreSQL or Redis

Set `DATABASE_URL` and `REDIS_URL` on the three Vintage services in `deploy/compose.yml` and remove the two
bundled ones. The web process and the worker must be given the same `APP_URL`, the same secrets and the same
mirror volume.

## Day to day

```bash
docker compose -f deploy/compose.yml logs -f web worker
```

- [Back up and restore](../operate/back-up-and-restore.md)
- [Upgrade](../operate/upgrade.md)
- [Run on several machines](../operate/run-on-several-machines.md)
- [Webhooks or polling](../operate/webhooks-or-polling.md)

## See also

- [Deploy on Render](deploy-on-render.md): the same image on a hosting platform.
- [Configuration](../../reference/configuration.md): every variable the bundle and the application read.
- [Troubleshooting](../../troubleshooting.md)
