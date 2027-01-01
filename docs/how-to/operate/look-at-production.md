---
description: Open the development dashboard of a deployed Vintage from your machine, read-only, once a second person has approved it.
---

# Look at production

The dashboard you know from development (requests, traces, SQL, errors) also opens on a deployed Vintage, to one
person, for a limited time, after **somebody else approved** it. It is off until you turn it on, read-only, and
answers only on the machine or in the container Vintage runs in.

It is azu's remote dashboard: [Inspect production from your machine](https://azutoolkit.org/docs/azu/how-to/deployment/inspect-production)
explains how an approval is checked.

## Before you start

- **Two people**, each with an Ed25519 SSH key. Nobody approves their own request.
- **The azu CLI**, 0.13.0 or later, on both machines.
- **SSH into the place where the web process runs.** The listener is on `127.0.0.1:7070` there. With Docker that is
  inside the container: an SSH server on the machine outside does not reach it. On Render it is
  [the service's own SSH address](../install/deploy-on-render.md#open-a-shell).
- **One plain `ssh` to that place, done once**, to compare and accept its host key. `azu connect` refuses a server
  whose key nobody has accepted.

{% hint style="warning" %}
Never publish port 7070, and never route a public address to it.
{% endhint %}

## Name the people

Each of them runs one of these and sends you the line it prints. It is no secret.

```bash
azu connect --setup
```

```bash
azu approve --setup
```

## Turn it on

Give the web process these variables and restart it:

```bash
REMOTE_DASHBOARD_ENABLED=true
REMOTE_DASHBOARD_URL=https://vintage.example.com
REMOTE_DASHBOARD_ASKERS="ana ssh-ed25519 AAAA..."
REMOTE_DASHBOARD_APPROVERS="sam ssh-ed25519 AAAA..."
```

`REMOTE_DASHBOARD_URL` is the name an approval is given for: use another one for each deployment. Several people are
separated by `;`. Vintage refuses to start with the dashboard on and nobody to approve, and the log says why.

{% hint style="danger" %}
Whoever can change these variables can let themselves in. They can already read Vintage's secrets, so this adds
nothing new to guard, but keep that group small.
{% endhint %}

## Look

Whoever wants to look gives the SSH host of the web process, and sends the printed request to an approver:

```bash
azu connect vintage-production --reason "Reviews open slowly" --minutes 30
```

The approver runs `azu approve`, pastes the request, reads it, signs it and sends the answer back. Pasted into the
waiting command, it opens the dashboard in the browser. **Ctrl-C** ends the visit.

## What it shows

- **The web process only.** Jobs run in the worker: [Watch the jobs](watch-the-jobs.md) has them.
- **From the moment somebody looks.** Requests and SQL are kept in memory while a visit lasts, and then forgotten.
- **Shapes, not contents.** Headers, cookies, parameters and bodies are never kept, SQL is shown without its values, and
  a path without its query. An error's message is free text, which azu cleans as well as it can: treat the page as
  internal.
- **Nothing to change.** Every page is read-only.

A deploy or a restart ends the visit; `azu connect` opens it again while the approval lasts.

## Who has looked

Each visit is a row in the table `dashboard_sessions`, written **before** anything is shown. When the row cannot be
written, nobody gets in.

```sql
SELECT created_at, person, approver, reason, ticket, ended_at, ended_because
FROM dashboard_sessions ORDER BY id DESC LIMIT 20;
```

`ended_at` stays empty while a visit lasts, and for good when the process was killed during one. Nothing deletes
these rows.

## Turn it off

Remove `REMOTE_DASHBOARD_ENABLED` and restart. Every visit ends with the old process.

## See also

- [Configuration](../../reference/configuration.md#the-dashboard-for-production): the variables.
- [Security](../../explanation/security.md): what an operator has to protect.
