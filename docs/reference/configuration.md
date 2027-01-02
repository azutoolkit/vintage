---
description: Every environment variable Vintage reads, what it is for and what it defaults to. Names only.
---

# Configuration

Vintage is configured through environment variables. This page lists their names, never a value: generate each
secret yourself (`openssl rand -hex 32`) or let `deploy/init-env.sh` do it.

Two files in the repository list the same names with comments: `.env.example` (every variable the application
knows) and `deploy/.env.example` (what the Docker bundle reads).

## Where values come from

Highest precedence first: the process environment, `.env.local`, `.env.<CRYSTAL_ENV>`, `.env`. The files are
read from the working directory at boot. A container that injects real values is unaffected by them.

The Docker bundle reads `deploy/.env` and passes the values to the three Vintage services; it sets
`CRYSTAL_ENV`, `DATABASE_URL`, `REDIS_URL` and `THROTTLE_STORE` itself.

{% hint style="warning" %}
The web process and the worker must be given the same `APP_URL`, the same secrets and the same mirror directory.
{% endhint %}

## Required in production

Production and staging refuse to start without these. Elsewhere a missing one is random per process.

| Variable | For |
| --- | --- |
| `APP_URL` | The public address of this Vintage, without a trailing slash: links, the GitHub App's callback and webhook addresses, the address agents connect to (`<APP_URL>/mcp`). Unset or empty: `RENDER_EXTERNAL_URL`, which Render sets on a web service, else `http://localhost:4000` |
| `CSRF_SECRET` | Signs the tokens in forms |
| `SESSION_SECRET` | Encrypts the session cookie |
| `SPARK_SECRET` | Signs the join token of live components |
| `SOCIAL_AUTH_SECRET` | Signs the state of a sign-in with GitHub |
| `VINTAGE_SECRETS_KEY` | Seals the GitHub App's private key and secrets in the database (AES-256-GCM). **Changing or losing it makes the stored secrets unreadable** |
| `DATABASE_URL` | The PostgreSQL database. Development and the specs read it from `.env.development` and `.env.test` |
| `REDIS_URL` | Redis: the job queues and, unless set apart below, live updates and rate limits |

## Joining a JoobQUI server

Optional. With both set, `vintage-server worker` and `vintage-server all` ask that server for the Redis connection
and the job payload keys before they start, and fill what the environment leaves unset: a `REDIS_URL` set here wins.
[Watch the jobs](../how-to/operate/watch-the-jobs.md#take-redis-from-the-console) has the steps.

| Variable | For |
| --- | --- |
| `JOOBQUI_URL` | The JoobQUI server's address: `https://`, without a path (`http://` only to this host) |
| `JOOBQUI_JOIN_TOKEN` | A join token from its Settings → Workers (`jq_join_...`). A secret: it gives the Redis connection and the payload keys |

Neither is passed on to the processes `vintage-server all` starts. With only one of them, a token of another shape or a
refused token, the process exits with status 1 and says why. It does the same when the server refuses the connection
or does not answer within a minute, unless `REDIS_URL` or `REDIS_HOST` is set here: then it logs an error, starts with
that Redis and goes on asking.
When the server later changes what it gives, or refuses the token, three answers in a row, the process exits
with status 1 so that its host starts it again.

## First-run setup

| Variable | For |
| --- | --- |
| `VINTAGE_SETUP_CODE` | `/setup` asks for this code in production and staging, and is closed while it is unset there. Clear it once the GitHub App exists |

## The GitHub App

`/setup` creates the app and stores these in the database. Set them only for an app
[registered by hand](../how-to/install/create-the-github-app.md#register-the-app-by-hand). The environment wins
over the stored values only when it names the whole app: every one of the first six but the webhook secret.

| Variable | For |
| --- | --- |
| `GITHUB_APP_ID` | The app's id |
| `GITHUB_APP_SLUG` | The app's name in its GitHub address |
| `GITHUB_CLIENT_ID` | The app's client id, for sign-in |
| `GITHUB_CLIENT_SECRET` | The app's client secret |
| `GITHUB_PRIVATE_KEY` | The app's private key in PEM, newlines kept or written as `\n` |
| `GITHUB_WEBHOOK_SECRET` | The webhook's secret. Empty for an app without a webhook |
| `GITHUB_POLL_SECONDS` | How often the worker asks GitHub for what a webhook would have told. Unset: every 30 seconds where GitHub cannot reach `APP_URL`, every 10 minutes otherwise. At least 10; `0` turns it off |
| `GITHUB_URL` | GitHub Enterprise Server: its web address. Default `https://github.com` |
| `GITHUB_API_URL` | GitHub Enterprise Server: its API address. Default `https://api.github.com` |

## Agents

| Variable | Default | For |
| --- | --- | --- |
| `AGENT_TASK_QUIET_MINUTES` | `30` | How long an agent may hold a task without a word. The first silence puts the task back in the queue, the second fails it and tells the agent's supervisor. Give the web process and the worker the same value: a watch keeps the time of the process that started it (the one the agent called) |

## The server

| Variable | Default | For |
| --- | --- | --- |
| `CRYSTAL_ENV` | `development` | `development`, `test`, `staging` or `production`. Production and staging are strict: secrets are required, sign-in is with GitHub only |
| `PORT` | `4000` | The port the web process listens on |
| `HOST` | loopback in development | The address it binds. The image sets `0.0.0.0` |
| `PORT_REUSE` | | Lets several web processes share the port |
| `LOG_LEVEL` | `INFO` | How much is logged |
| `CRYSTAL_LOG_SOURCES` | | Which log sources are written |
| `TEMPLATES_PATH` | | Where the Jinja templates are |
| `DATABASE_POOL_SIZE` | `10` | Connections to PostgreSQL per process, at least `2`. Up to half of them may be held for a lock (a landing, a pull request, a polling round); with fewer connections, fewer of these run at once |
| `TZ` | `UTC` in the image | The time zone of the process |

## Git

| Variable | Default | For |
| --- | --- | --- |
| `VINTAGE_MIRRORS` | `data/mirrors` (`/data/mirrors` in the image) | Where the Git mirrors are kept. Web and worker must see the same directory |
| `VINTAGE_GIT` | `git` | The Git program to run |
| `VINTAGE_GIT_HOME` | a directory that does not exist | The home directory Git is given, so no personal Git configuration is read |
| `VINTAGE_LOCAL_REPOSITORIES` | | Development and the specs: read repositories from this directory instead of GitHub. Ignored in production and staging |

## Agents and rate limits

| Variable | Default | For |
| --- | --- | --- |
| `SEARCH_RATE_LIMIT` | `30` | Code searches one person or agent may make per minute |
| `AGENT_RATE_LIMIT` | `300` | Calls one agent may make per minute; over it, the agent waits 30 seconds |
| `THROTTLE_STORE` | `memory` | Where that limit and the limit on wrong tokens are counted: `memory` (per web process) or `redis` (shared). The bundle sets `redis` |
| `THROTTLE_REDIS_URL` | `REDIS_URL` | The Redis that counts them |
| `AUTH_THROTTLE_LOGIN` | `5` | Sign-in attempts per window for one address and email (local accounts) |
| `AUTH_THROTTLE_ADDRESS` | `20` | Sign-in attempts per window for one address, any email |
| `AUTH_THROTTLE_REGISTER` | `5` | Sign-up attempts per window for one address |
| `AUTH_THROTTLE_WINDOW` | `60` | Seconds in a window |
| `AUTH_THROTTLE_TRUST_PROXY` | | `true` to take the caller's address from the last `X-Forwarded-For` entry. Set it only behind a proxy you run: the header is otherwise the caller's to write |

## Landing and live updates

| Variable | Default | For |
| --- | --- | --- |
| `LANDING_CHECK_TIMEOUT_MINUTES` | `60` | How long a batch under test waits for its checks before it is stopped (1 to 1440) |
| `PUBSUB_REDIS_URL` | `REDIS_URL` | The Redis that carries "something changed" between processes |

## Notifications

Nothing to set in the environment. An organization's Slack channel is a setting its owners make on the
Notifications page, kept sealed with `VINTAGE_SECRETS_KEY` like the GitHub App's secrets. The worker runs the
`notify` queue that posts to it. See [Get notified](../how-to/review/get-notified.md).

## Model check

Nothing to set in the environment. The provider, the model and the API key are a setting an organization's
owners make under **Settings**, **Repositories**, **Model check**; the key is kept sealed with
`VINTAGE_SECRETS_KEY`. The worker runs the `model-check` queue and must be able to reach the chosen provider
over HTTPS: `api.anthropic.com`, `api.openai.com`, `generativelanguage.googleapis.com` or `api.x.ai`. See
[Check changes against your invariants](../how-to/review/check-against-invariants.md).

## The dashboard for production

Optional, and off by default. [Look at production](../how-to/operate/look-at-production.md) has the steps.

| Variable | Default | For |
| --- | --- | --- |
| `REMOTE_DASHBOARD_PEOPLE` | | Who may look: a name and the line of their SSH public key, several separated by `;`. Opens the private listener of the web process |
| `REMOTE_DASHBOARD_APPROVERS` | | Who has to approve each visit, written the same way. Nobody approves their own |
| `REMOTE_DASHBOARD_EDIT` | | What they may [change](../how-to/operate/look-at-production.md#change-something) there, one signature each: `tasks`, `flags` or both as `tasks,flags`. Nothing when it is not set |
| `REMOTE_DASHBOARD_REQUIRE_TOUCH` | `false` | `true` takes only hardware keys that were touched: the approver's, or without approvers the visitor's |
| `REMOTE_DASHBOARD_ENABLED` | | `false` closes the dashboard whatever the lists say |
| `REMOTE_DASHBOARD_URL` | `APP_URL` | The name of this deployment that a visitor signs for, an `https` address |
| `REMOTE_DASHBOARD_PORT` | `7070` | The listener's port on `127.0.0.1` |

## The Docker bundle only

| Variable | Default | For |
| --- | --- | --- |
| `POSTGRES_PASSWORD` | | The bundled database's password. Letters and digits only: it is part of the database address |
| `VINTAGE_BIND` | `127.0.0.1` | The address the web container listens on, on the machine |
| `VINTAGE_PORT` | `4000` | Its port on the machine |
| `VINTAGE_VERSION` | `local` | The tag of the image Compose builds and runs |

## Development only

| Variable | For |
| --- | --- |
| `SEED_PASSWORD` | The password of the demo account `azu db:seed` creates. Unset: a random one, printed once |
| `PERFORMANCE_MONITORING` | `true` records requests for the development dashboard; `.env.development` sets it |

## See also

- [Deploy with Docker](../how-to/install/deploy-with-docker.md)
- [Commands](commands.md)
- [Security](../explanation/security.md): what each secret protects.
