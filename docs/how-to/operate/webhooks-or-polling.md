---
description: How Vintage hears about pushes, checks and pull requests, with webhooks or by asking GitHub.
---

# Webhooks or polling

Vintage learns what happened on GitHub in two ways. Webhooks tell it at once. Where GitHub cannot reach it, the
worker asks instead. You choose neither: Vintage decides from `APP_URL` when the app is created, and polls in
both cases.

## With webhooks

Webhooks arrive at `POST /webhooks/github`. Each is checked against the webhook secret
(`X-Hub-Signature-256`), stored once in `webhook_deliveries` and handled once, by the worker. The request is
answered before any work happens, so GitHub never waits on Vintage.
A handled delivery is removed after a week; one that failed stays, with its error.

The worker still asks GitHub every 10 minutes, which catches a missed delivery.

## Without webhooks

Where `APP_URL` is `localhost`, a private address or a name without a public suffix, GitHub refuses a webhook
it cannot reach (switched off or not). The app is then created without one, and the worker asks GitHub every
30 seconds:

- it fetches the repositories that have an open review or a change in the landing queue;
- it gives a review a revision when its branch moved;
- it reads what CI says about the commits being tested for landing;
- it adopts pull requests where a repository mirrors them.

Everything then shows up to half a minute after it happened. `/setup` says so before the app is created.

## Change the pause

`GITHUB_POLL_SECONDS` sets the pause between two rounds, on the worker:

| Value | Effect |
| :--- | :--- |
| unset or empty | 30 seconds where GitHub cannot reach `APP_URL`, 10 minutes otherwise |
| a number | That many seconds, at least 10 |
| `0` | Polling is off |

A round runs in one worker at a time, and everything it does is safe to repeat.

## What polling does not cover

Members, teams and the list of repositories sync on install, from the redirect back to `/setup/installed`, and
from **Sync now** under Settings, Repositories (owners only). With webhooks, GitHub's membership, team and
repository events keep them current as well.

## Move from polling to webhooks

An app created without a webhook has none. After giving Vintage a public address:

1. Set `APP_URL` to it and restart.
2. On GitHub, in the app's settings, set the callback URL, the setup URL and the homepage to the new address,
   add the webhook URL `<APP_URL>/webhooks/github` with a secret, tick "Active" and subscribe to the events
   listed in [The GitHub App](../../reference/github-app.md).
3. Give Vintage the secret in `GITHUB_WEBHOOK_SECRET`. The environment wins over the stored values only when
   it names the whole app, so set the other `GITHUB_*` variables too, as for an app registered
   [by hand](../install/create-the-github-app.md#register-the-app-by-hand): generate a new private key and
   client secret on the app's page for them.

{% hint style="warning" %}
Webhook delivery was not exercised by the first run against the real GitHub: that run was on `localhost`,
where everything arrives by polling. Watch the `web` and `worker` logs the first time.
{% endhint %}

## See also

- [The GitHub App](../../reference/github-app.md)
- [Configuration](../../reference/configuration.md)
