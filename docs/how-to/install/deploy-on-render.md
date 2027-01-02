---
description: "Run Vintage on Render from the Blueprint in render.yaml, with PostgreSQL from another provider."
---

# Deploy on Render

`render.yaml` at the root of the repository is a [Render](https://render.com) Blueprint. It creates:

| Resource | Does | Keeps |
| :--- | :--- | :--- |
| `vintage` (web service, Docker, 0.5 CPU and 512 MB, paid) | the web process and the worker, in one container (`vintage-server all`) | nothing: the Git mirrors are fetched again after each start |
| `vintage-queue-free` (Key Value, free) | job queues, live updates, rate limits | nothing when it restarts |

The data is in a PostgreSQL 16 you bring. Render has a free one, but deletes it after 30 days.

The web process and the worker must see the same mirror directory. So both run in one container: `vintage-server all` applies the pending migrations, then runs `vintage-server web` and
`vintage-server worker` side by side ([Commands](../../reference/commands.md)).

## Before you start

- A Render account that can read the repository (your fork, or `azutoolkit/vintage`).
- No other free Key Value in the workspace: Render allows one.
- An empty PostgreSQL 16 from another provider, near the region `oregon`, and its address with `sslmode=require`. Use the
  **direct** address, not a pooled one: Vintage holds locks that belong to a connection.

## What it costs, and what is missing

The web service is Render's smallest paid one, `0.5c-512mb`, about $7 a month ([Render's prices](https://render.com/pricing)).
It does not sleep and has [SSH](#open-a-shell). Key Value is free.

- **No disk.** Each restart and each deploy fetches the mirrors again. A revision whose branch was deleted on GitHub may
  not be readable afterwards.
- **Queued jobs are lost** when Key Value restarts: [If Redis is lost](../operate/back-up-and-restore.md#if-redis-is-lost).
- **The database's own limits.** While Vintage is awake its worker looks at the database every 20 seconds, so a database
  that is free for a number of hours a month stays awake with it.

[Add a disk, or keep more at Render](#add-a-disk-or-keep-more-at-render) has the changes that remove these.

To try Vintage out for nothing, set the web service's `plan` to `free` in your copy of `render.yaml`. Then also:

- **It sleeps** when no request comes for a while. Jobs wait, and a GitHub webhook that arrives meanwhile may be lost:
  use **Sync now** under Settings, Repositories.
- **No SSH**, and so no [dashboard for production](../operate/look-at-production.md).
- **Free hours.** All free web services of a workspace share 750 hours a month. When they run out, all of them stop until
  the next month.

Only the dashboard (**Settings**, **Instance Type**) turns a free service into a paid one or back: Render's API refuses.

## Create the Blueprint

1. In the Render dashboard choose **New**, **Blueprint**, and pick the repository and the branch.
2. Render lists the two resources and asks for one value, `DATABASE_URL`: the address of your PostgreSQL. The secrets (`CSRF_SECRET`, `SESSION_SECRET`,
   `SPARK_SECRET`, `SOCIAL_AUTH_SECRET`, `VINTAGE_SECRETS_KEY`, `VINTAGE_SETUP_CODE`) are generated, and the
   Key Value address is filled in.
3. Apply. Render downloads the image CI published for the commit. A fork
   [compiles instead](#the-image).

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

## The image

CI builds and tests an image of each commit on `main` of `azutoolkit/vintage` and publishes it as
`ghcr.io/azutoolkit/vintage:sha-<commit>`. `Dockerfile.render`, which the Blueprint names, makes Render download that one
in place of compiling for about ten minutes. Keep deploying after CI passes (`autoDeployTrigger: checksPass`): the image
exists by then.

- **A commit without an image** (from before CI published them, one CI did not finish, or one on another branch) cannot be
  deployed this way: the build fails with "not found" and the running version stays.
- **A fork** has no such images. Remove `dockerfilePath` from your copy of `render.yaml` and it compiles, or change the
  image's name in `Dockerfile.render` and in `ci.yml`.

## Add a disk, or keep more at Render

In your copy of `render.yaml`:

1. Give the web service a disk for the mirrors:

   ```yaml
       disk:
         name: mirrors
         mountPath: /data
         sizeGB: 10
   ```

2. Set the Key Value's `plan` to `starter` and remove `REDIS_POOL_SIZE`.
3. To keep the database at Render too, add it, and take `DATABASE_URL` from it in place of `sync: false`:

   ```yaml
   databases:
     - name: vintage-db
       plan: basic-256mb
       region: oregon
       postgresMajorVersion: "16"
       databaseName: vintage
       user: vintage
       ipAllowList: []
   ```

   ```yaml
         - key: DATABASE_URL
           fromDatabase:
             name: vintage-db
             property: connectionString
   ```

Render does not turn a paid Key Value into a free one: going back takes a new one, under another name.

## Open a shell

Render lets the people of your workspace into a paid service with SSH; a free one has none. Render brings the SSH
server; the image has none, and is only prepared for it.

1. Add your public key to your Render account.
2. Copy the service's SSH address from its page in the Render dashboard: `srv-...@ssh.<region>.render.com`.
3. Connect:

   ```bash
   ssh srv-...@ssh.oregon.render.com
   ```

Whoever gets a shell runs as Vintage and can read its secrets: give access to the workspace accordingly.

The same address carries a tunnel to a port inside the container, which is how
[the dashboard for production](../operate/look-at-production.md) is reached. To see that yours works, ask the web process
for its health through one:

```bash
ssh -N -L 9229:127.0.0.1:10000 srv-...@ssh.oregon.render.com
```

```bash
curl http://127.0.0.1:9229/health
```

10000 is the port Render gives a web service, unless you set `PORT`.

## What the Blueprint keeps private

`render.yaml` is in a public repository and is the same for everyone: it names no account and holds no secret.

- Every secret is generated by Render when the Blueprint is applied, differs per deployment and lives only in
  your Render account. Read one on the service's Environment page; never copy one into a file, an issue or a log.
- Key Value accepts connections from your Render private network only (`ipAllowList: []`). Who can reach PostgreSQL is set
  at its provider.
- When you change the file, a secret stays `generateValue: true` or `sync: false` (Render asks for it), never
  a `value`. `spec/render_blueprint_spec.cr` fails otherwise.
- Whoever can push to the Blueprint's branch can deploy to your account. Use a repository and a branch you
  control (your fork), with the branch protected.

## Things to know

- **One instance.** Keep it at one: a second has mirrors of its own. With a disk, the service stops for a moment on each
  deploy; without one, the old and the new version run side by side for a moment. The worker finishes the jobs it holds first, within the 30 seconds Render gives a stopping container.
- **If one process ends, the container ends** and Render starts it again: a web process without its worker
  would look alive and do nothing.
- **The mirror directory is checked at start.** `vintage-server all` writes a file under `/data/mirrors` and
  removes it; where it cannot, the deploy fails and the log names the directory and the user id.
- **Upgrades.** A push to the Blueprint's branch builds and deploys once its checks passed
  (`autoDeployTrigger: checksPass`); the migrations run at start.
- **The mirrors** need no backup: a lost one is fetched again from GitHub. Raise the disk's size on the
  service's Disks page, if you gave it one, when the repositories outgrow it (a disk cannot shrink). Repacking a mirror
  writes the new pack before it removes the old ones, so keep as much free as the largest repository takes.

## See also

- [Watch the jobs](../operate/watch-the-jobs.md): the optional JoobQUI console, from a second Blueprint, and
  how Vintage takes its Redis connection from it with a join token (`JOOBQUI_URL`, `JOOBQUI_JOIN_TOKEN`).
- [Configuration](../../reference/configuration.md)
- [Back up and restore](../operate/back-up-and-restore.md): what to keep. Back the database up yourself unless its provider does.
- [Webhooks or polling](../operate/webhooks-or-polling.md)
