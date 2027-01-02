---
description: Run the JoobQUI console beside a Vintage on Render to watch and operate its job queues.
---

# Watch the jobs

Everything Vintage does with Git and GitHub is a background job: syncing an installation, reading a revision,
stepping a landing queue, mirroring a pull request, running a proof, posting to Slack. The queues are
`webhooks`, `sync`, `revisions`, `landing`, `pulls`, `pull-sync`, `proof` and `notify`.

[JoobQUI](https://github.com/azutoolkit/joobqui) is a console for those queues: depth and throughput, the jobs
waiting, running and retrying, the dead letters, and the workers. It is free (MIT), reads the same Redis as
Vintage's worker, and keeps its own accounts in a PostgreSQL database of its own. Vintage needs no change.

`deploy/render-joobqui.yaml` is a second, optional Render Blueprint for it. It creates:

| Resource | Does |
| :--- | :--- |
| `vintage-jobs` (web service, Docker, 0.5 CPU and 512 MB, paid) | the console, built from JoobQUI's repository |

Its accounts, tokens and audit log are in a PostgreSQL database you bring.

## Before you start

- A Vintage deployed from `render.yaml`: [Deploy on Render](../install/deploy-on-render.md).
- An empty PostgreSQL database for the console, and its address with `sslmode=require`. It can be a second database at the
  provider Vintage's is at, never Vintage's own: both keep a migrations table. Remove `channel_binding` from the address if
  it has one (Neon adds it): JoobQUI does not start with it.
- The internal address of its Key Value instance: in the Render dashboard, the instance's page,
  **Internal Key Value URL**. It starts with `redis://` and works only inside your Render private network.

## Apply the Blueprint

1. In the Render dashboard choose **New**, **Blueprint**, pick the repository, and set the Blueprint path to
   `deploy/render-joobqui.yaml`.
2. Render asks for `REDIS_URL`, the internal address, and for `DATABASE_URL`, the console's database. The other secrets
   are generated.
3. Apply. The first build compiles the console and its server and takes several minutes.

The service is up when its page says **Live**; `GET /healthz` answers 200.

## What the console lists

Only Vintage's queues. The Blueprint sets `JOOBQUI_SAMPLES=off`, which leaves out the sample queues (`email`,
`fail`, `test`) and workflows (`smoke-test`, `frontend-e2e`) JoobQUI ships for trying it. It takes a JoobQUI
build that knows the setting; an older one ignores it and lists its samples too.

The **Workers** page lists Vintage's worker, with its queues, once it has run for a few seconds. It needs no join
token for that, only the same Redis.

## Sign in for the first time

Nobody can sign up from outside (`JOOBQUI_SIGNUP=closed`). The console therefore makes its first account, an
admin, when it starts.

1. Copy `JOOBQUI_ACCOUNT_PASSWORD` from the service's **Environment** page.
2. Open `<address>/ui/` and sign in as `admin@example.com` with it. The user name `admin` does not sign in, the email does.
3. Turn on two-factor authentication on the **Security** page.
4. Keep the password in a password manager, then delete `JOOBQUI_ACCOUNT_PASSWORD` from the service. The console changes a
   password only by a link it mails, and no mail is set up here.
5. Invite the others from the **Access** page.

## Who gets an account

{% hint style="warning" %}
An operator or admin of the console can retry, delete and purge Vintage's jobs and pause its queues, and anyone
signed in can read job arguments (ids of repositories, reviews and deliveries; never a token). Give accounts to
the people who operate this Vintage, turn on two-factor authentication, and keep sign-up closed.
{% endhint %}

## Take Redis from the console

Optional. Vintage can ask the console where Redis is, with a join token, in place of being given `REDIS_URL`.
The console's admins can then end that access by revoking the token.

The console accepts a join token only over HTTPS, and behind Render's proxy it knows a request came that way only
when `JOOBQUI_CLIENT_IP_HEADER` is set. The Blueprint sets it to `CF-Connecting-IP`. A console deployed from an
earlier one answers 403, and Vintage's log says `refused to serve the join bundle over this connection (it needs
HTTPS)`: set **Settings**, **Access**, **Client address header** to `CF-Connecting-IP` first. It applies at once.

1. In the console, **Settings**, **Workers**: make a join token. It is shown once.
2. On Vintage's service, Environment page, add `JOOBQUI_URL` (the console's address,
   `https://<name>.onrender.com`) and `JOOBQUI_JOIN_TOKEN` (the token), and save. Render deploys again.
3. The log says `Joined https://...: took nothing (the environment sets everything)` while `REDIS_URL` is still
   set on the service: what the environment sets wins. Remove `REDIS_URL` there for Vintage to take the
   connection from the console; the log then names `REDIS_URL` among what it took.

{% hint style="warning" %}
A join token gives the Redis connection and the job payload keys: treat it like the Redis password. Keep it on
the Environment page only, never in `render.yaml`, an issue or a log. After revoking one that leaked, change
the Redis password and the payload keys too.
{% endhint %}

Vintage asks again every minute. When the console gives another connection, or refuses the token (revoked or
expired), the container ends within about a minute and a half and Render starts it again; with a refused token
it does not start until the variable holds a working one, or both variables are removed.

A console that is down, or refuses the connection, does not keep Vintage from starting while `REDIS_URL` is set on
its service: the log says `Could not join the JoobQUI server`, and Vintage runs on that Redis. Without a `REDIS_URL`
of its own it cannot start until the console answers.

## Things to know

- **It is paid by the month**, about $7 ([Render's prices](https://render.com/pricing)), and has
  [SSH](../install/deploy-on-render.md#open-a-shell).
- **With `plan: free`** it has no SSH, and it sleeps when nobody looks at it: the first visit then takes a while. Nothing is
  lost: the jobs are in Redis and Vintage's worker runs them. Close its tab when you are done, as an open page keeps it
  awake and a workspace's free services share one allowance of hours a month.
- **Connections.** A free Key Value takes 50. The console keeps to about six (`REDIS_POOL_SIZE`, and three of its own).
- **It deploys when you ask.** The service does not follow JoobQUI's every push: use **Manual Deploy** on its
  page to move to a newer JoobQUI.
- **Versions.** The console and Vintage's worker must agree on JoobQ's Redis keys (`joobq:v1:`, since JoobQ
  0.8). Vintage's JoobQ version is in `shard.lock`.
- **Removing it** changes nothing for Vintage: delete the Blueprint's service, and its database at your provider.
- **Without Render**, JoobQUI's own guide covers Docker Compose; give it the `REDIS_URL` of Vintage's worker.

## See also

- [Deploy on Render](../install/deploy-on-render.md)
- [Back up and restore](back-up-and-restore.md): what losing Redis means for queued jobs.
