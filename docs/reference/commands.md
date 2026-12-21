---
description: The vintage-server binary's commands, the two scripts in deploy/, the Compose services and the addresses an operator uses.
---

# Commands

## `vintage-server`

One binary runs every part of a deployed Vintage. (`vintage` without the suffix is the
[command-line client](cli.md). The server binary was called `vintage` before the client existed.) The image's entry point is `./vintage-server`.

```text
Usage: vintage-server [command]

  web      serve HTTP (the default)
  worker   run the background jobs and the landing queues
  migrate  apply the pending database migrations, then exit
  all      migrate, then run web and worker together (one container)
  version  print the version
```

| Command | Does |
| --- | --- |
| `vintage-server web` | Serves the pages, the MCP server, the API for agents and the webhook address. The default when no command is given |
| `vintage-server worker` | Runs the background jobs (every Git and GitHub operation), looks at every landing queue every 20 seconds, and asks GitHub for news ([Webhooks or polling](../how-to/operate/webhooks-or-polling.md)). Without it nothing syncs, is read or lands |
| `vintage-server migrate` | Applies the pending migrations and exits. Logs "The database is up to date." when there are none |
| `vintage-server all` | Checks that the mirror directory (`VINTAGE_MIRRORS`) can be written, and exits with status 1 where it cannot. Applies the pending migrations, then runs `vintage-server web` and `vintage-server worker` as its children, for a host that gives one container one disk ([Deploy on Render](../how-to/install/deploy-on-render.md)). When one of them ends it stops the other and exits with status 1, so the host starts the container again; a termination signal is passed on to both and the exit status is 0. With `JOOBQUI_URL` and `JOOBQUI_JOIN_TOKEN` it first takes the Redis connection from that JoobQUI server, for both children ([Configuration](configuration.md#joining-a-joobqui-server)) |
| `vintage-server version` | Prints the version |
| `vintage-server help`, `--help`, `-h` | Prints the usage above |

An unknown command prints the usage and exits with status 2.

In the bundle:

```bash
docker compose -f deploy/compose.yml exec web ./vintage-server version
```

## `deploy/init-env.sh`

```bash
deploy/init-env.sh https://vintage.example.com
```

Writes `deploy/.env` for the Docker bundle with fresh random secrets, readable by you only, and prints the setup
code that `/setup` asks for once. It takes the public address (`http://` or `https://`), needs `openssl`, and
never overwrites an existing file.

## `deploy/trust-certs.sh`

Adds the certificates in a directory to the authorities the image trusts. The `Dockerfile` runs it in both
stages with `deploy/certs/`; you do not run it yourself. With no certificate there it changes nothing.
[Trust your network's certificates](../how-to/install/trust-network-certificates.md) says when it is needed.

## The Compose services

`deploy/compose.yml` runs everything on one machine.

| Service | Does | Keeps |
| --- | --- | --- |
| `web` | pages, the MCP server and API for agents, webhooks from GitHub | nothing |
| `worker` | every Git and GitHub operation, reading revisions, the landing queues | nothing |
| `migrate` | applies pending migrations and exits; `web` and `worker` wait for it | nothing |
| `postgres` | the data (PostgreSQL 16) | volume `database` |
| `redis` | job queues, live updates, rate limits (Redis 7) | volume `queue` |
| (shared by `web` and `worker`) | Git mirrors under `/data/mirrors` | volume `mirrors` |

All three Vintage services are one image and one binary.

```bash
docker compose -f deploy/compose.yml up -d --build
```

```bash
docker compose -f deploy/compose.yml ps
```

```bash
docker compose -f deploy/compose.yml logs -f web worker
```

## Addresses an operator uses

| Address | For |
| --- | --- |
| `GET /health` | Answers 200 when the web process is up. The image's health check calls it |
| `/setup` | First-run setup: creates the GitHub App. Closed in production while `VINTAGE_SETUP_CODE` is unset |
| `POST /webhooks/github` | Where GitHub delivers webhooks |
| `POST /mcp` | The MCP server for agents |
| `/api/v1` | The JSON API for agents; `GET /api/v1/openapi.json` describes it |

## Development

A developer uses the [Azu CLI](https://github.com/azutoolkit/azu_cli) instead of the binary:
[Development setup](../contributing/setup.md).

## See also

- [Configuration](configuration.md)
- [Upgrade](../how-to/operate/upgrade.md), [Back up and restore](../how-to/operate/back-up-and-restore.md)
