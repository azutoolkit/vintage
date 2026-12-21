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
| `vintage-jobs` (web service, Docker) | the console, built from JoobQUI's repository |
| `vintage-jobs-db` (PostgreSQL 16) | the console's accounts, tokens and audit log |

## Before you start

- A Vintage deployed from `render.yaml`: [Deploy on Render](../install/deploy-on-render.md).
- The internal address of its Key Value instance: in the Render dashboard, the instance's page,
  **Internal Key Value URL**. It starts with `redis://` and works only inside your Render private network.

## Apply the Blueprint

1. In the Render dashboard choose **New**, **Blueprint**, pick the repository, and set the Blueprint path to
   `deploy/render-joobqui.yaml`.
2. Render asks for `REDIS_URL`: paste the internal address. The other secrets are generated.
3. Apply. The first build compiles the console and its server and takes several minutes.

The service is up when its page says **Live**; `GET /healthz` answers 200.

## What the console lists

Only Vintage's queues. The Blueprint sets `JOOBQUI_SAMPLES=off`, which leaves out the sample queues (`email`,
`fail`, `test`) and workflows (`smoke-test`, `frontend-e2e`) JoobQUI ships for trying it. It takes a JoobQUI
build that knows the setting; an older one ignores it and lists its samples too.

Under **Workers** the console lists Vintage's worker process with the queues it serves: the worker reports
itself every ten seconds, and is gone from the list thirty seconds after it stops. A worker count an operator
sets for a queue in the console is followed by the running worker until its next deploy.

## Create the first account

Nobody can sign up from outside (`JOOBQUI_SIGNUP=closed`). On the service's **Shell** page:

```bash
./joobqui-selfhosted accounts:create you@example.com you
```

It asks for a password twice. The first account is an admin. Sign in at `<address>/ui/` and invite the others
from the **Access** page.

## Who gets an account

{% hint style="warning" %}
An operator or admin of the console can retry, delete and purge Vintage's jobs and pause its queues, and anyone
signed in can read job arguments (ids of repositories, reviews and deliveries; never a token). Give accounts to
the people who operate this Vintage, turn on two-factor authentication, and keep sign-up closed.
{% endhint %}

## Things to know

- **It deploys when you ask.** The service does not follow JoobQUI's every push: use **Manual Deploy** on its
  page to move to a newer JoobQUI.
- **Versions.** The console and Vintage's worker must agree on JoobQ's Redis keys (`joobq:v1:`, since JoobQ
  0.8). Vintage's JoobQ version is in `shard.lock`.
- **Removing it** changes nothing for Vintage: delete the Blueprint's two resources.
- **Without Render**, JoobQUI's own guide covers Docker Compose; give it the `REDIS_URL` of Vintage's worker.

## See also

- [Deploy on Render](../install/deploy-on-render.md)
- [Back up and restore](back-up-and-restore.md): what losing Redis means for queued jobs.
