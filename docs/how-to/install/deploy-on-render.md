---
description: Run Vintage on Render from the Blueprint in render.yaml: one web service with a disk, PostgreSQL and Key Value.
---

# Deploy on Render

`render.yaml` at the root of the repository is a [Render](https://render.com) Blueprint. It creates:

| Resource | Does | Keeps |
| :--- | :--- | :--- |
| `vintage` (web service, Docker) | the web process and the worker, in one container (`vintage all`) | the disk `mirrors` at `/data`: the Git mirrors |
| `vintage-db` (PostgreSQL 16) | the data | its own storage |
| `vintage-queue` (Key Value) | job queues, live updates, rate limits | its own storage |

The web process and the worker must see the same mirror directory, and a Render disk belongs to one service.
So both run in one container: `vintage all` applies the pending migrations, then runs `vintage web` and
`vintage worker` side by side ([Commands](../../reference/commands.md)).

## Before you start

- A Render account that can read the repository (your fork, or `azutoolkit/vintage`).
- A payment method there: a disk needs a paid instance.

## Create the Blueprint

1. In the Render dashboard choose **New**, **Blueprint**, and pick the repository and the branch.
2. Render lists the three resources. Nothing is asked for: the secrets (`CSRF_SECRET`, `SESSION_SECRET`,
   `SPARK_SECRET`, `SOCIAL_AUTH_SECRET`, `VINTAGE_SECRETS_KEY`, `VINTAGE_SETUP_CODE`) are generated, and the
   database and Key Value addresses are filled in.
3. Apply. The first build compiles Vintage and takes several minutes.

The service is up when its page says **Live**; `GET /health` answers 200.

## The address

`APP_URL` is not set by the Blueprint: Vintage uses the address Render gives the service
(`RENDER_EXTERNAL_URL`, `https://<name>.onrender.com`). With a custom domain, set `APP_URL` to it on the
service's Environment page **before** you create the GitHub App: the app's callback and webhook addresses are
taken from it.

## Create the GitHub App

1. On the service's Environment page, copy the value of `VINTAGE_SETUP_CODE`.
2. Open `<address>/setup`, enter the code and create the app:
   [Create the GitHub App](create-the-github-app.md).
3. Delete `VINTAGE_SETUP_CODE` on the Environment page and save. Setup stays closed while it is unset.

## Keep the secrets key

Copy `VINTAGE_SECRETS_KEY` from the Environment page to somewhere safe, apart from the database's backups.
Without it the GitHub App's stored key cannot be read, and the app has to be
[replaced](create-the-github-app.md#replace-the-app).

## Things to know

- **One instance.** A service with a disk runs as one instance and stops for a moment on each deploy. The worker
  finishes the jobs it holds first (`maxShutdownDelaySeconds`).
- **If one process ends, the container ends** and Render starts it again: a web process without its worker
  would look alive and do nothing.
- **Upgrades.** A push to the Blueprint's branch builds and deploys; the migrations run at start.
- **The mirrors** need no backup: a lost one is fetched again from GitHub. Raise the disk's size on the
  service's Disks page when the repositories outgrow it (a disk cannot shrink).
- **Plans** are named in `render.yaml` (`plan:`). The smallest paid ones are there; change them in the file.

## See also

- [Configuration](../../reference/configuration.md)
- [Back up and restore](../operate/back-up-and-restore.md): what to keep. Render backs up the database on paid plans.
- [Webhooks or polling](../operate/webhooks-or-polling.md)
