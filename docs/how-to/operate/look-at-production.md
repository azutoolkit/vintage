---
description: Open the development dashboard of a deployed Vintage from your machine, read-only.
---

# Look at production

The dashboard you know from development (requests, traces, SQL, errors) also opens on a deployed Vintage, for the
people you list. It is off until you list somebody, read-only, and answers only on the machine or in the container
Vintage runs in.

You need SSH into that place, an Ed25519 SSH key, and the azu CLI, 0.14.0 or later.

## The first time

Say where the web process runs:

```bash
azu connect deploy@vintage-1.example.com
```

Compare the fingerprint it shows with the one your host publishes, and answer `yes`. The command then prints the one
variable Vintage needs, with your public key in it:

```bash
REMOTE_DASHBOARD_PEOPLE="ana ssh-ed25519 AAAA..."
```

Give it to the web process and restart it. Several people are separated by `;`.

- **On Render** (a paid service: a free one has no SSH) use
  [the service's own SSH address](../install/deploy-on-render.md#open-a-shell), and set the variable under
  **Environment**.
- **With Docker** the listener is inside the container: an SSH server on the machine outside does not reach it, and the
  image has none of its own.

{% hint style="warning" %}
Never publish port 7070, and never route a public address to it.
{% endhint %}

## Look

```bash
azu connect vintage
```

It asks why, signs with your SSH key, and opens the browser. **Ctrl-C** ends the visit, and so does its time: an hour,
or what you say with `--minutes`.

## Who can get in

Whoever has SSH to the web process and a key on the list, without asking anybody.

{% hint style="danger" %}
Whoever can change Vintage's variables can put themselves on the list. They can already read its secrets, so this adds
nothing new to guard, but keep that group small.
{% endhint %}

To have a second person agree to each visit, name who may approve:

```bash
REMOTE_DASHBOARD_APPROVERS="sam ssh-ed25519 AAAA..."
```

`azu connect` then prints a request to send to one of them, who reads and signs it with `azu approve`. Nobody approves
their own. [Inspect production from your machine](https://azutoolkit.org/docs/azu/how-to/deployment/inspect-production)
has the details.

## What it shows

- **The web process only.** Jobs run in the worker: [Watch the jobs](watch-the-jobs.md) has them.
- **From the moment somebody looks.** Requests and SQL are kept in memory while a visit lasts, and then forgotten.
- **Shapes, not contents.** Headers, cookies, parameters and bodies are never kept, SQL is shown without its values, and
  a path without its query. An error's message is free text, which azu cleans as well as it can: treat the page as
  internal.
- **Nothing to change.** Every page is read-only.

A deploy or a restart ends the visit; run `azu connect` again.

## Who has looked

Each visit is a row in the table `dashboard_sessions`, written **before** anything is shown. When the row cannot be
written, nobody gets in.

```sql
SELECT created_at, person, approver, reason, ticket, ended_at, ended_because
FROM dashboard_sessions ORDER BY id DESC LIMIT 20;
```

`approver` is the person themselves when nobody had to approve. `ended_at` stays empty while a visit lasts, and for good
when the process was killed during one. Nothing deletes these rows.

## Turn it off

Remove `REMOTE_DASHBOARD_PEOPLE`, or set `REMOTE_DASHBOARD_ENABLED=false`, and restart. Every visit ends with the old
process.

## See also

- [Configuration](../../reference/configuration.md#the-dashboard-for-production): the variables.
- [Security](../../explanation/security.md): what an operator has to protect.
