---
description: Create the GitHub App Vintage works through, with /setup or by hand, on github.com or GitHub Enterprise Server.
---

# Create the GitHub App

Vintage works through one GitHub App that you own. `/setup` creates it with GitHub's app-manifest flow, so
nobody copies permissions or keys by hand.

## With /setup

1. Set `APP_URL` to the public address of this Vintage. GitHub sends browsers and webhooks there.
2. In production and staging set `VINTAGE_SETUP_CODE` to a long random value (`deploy/init-env.sh` does both).
   `/setup` asks for it and stays closed while it is unset.
3. Open `<APP_URL>/setup`. Under "Create the GitHub App", name the GitHub organization (you must be one of its
   owners; leave it empty to create the app under your own account), enter the setup code and press
   **Continue to GitHub**.
4. GitHub shows the app's name and permissions. Confirm there. You may change the name; names are unique
   across GitHub.
5. Back in Vintage, press **Install on GitHub**, choose the organization and the repositories Vintage may see.
   GitHub sends you back and the first sync runs.

The page ends with "First sync: Done" and the number of repositories and members. Then remove
`VINTAGE_SETUP_CODE` and restart.

Vintage stores the app's id, private key, client secret and webhook secret in the `settings` table, the secrets
sealed with `VINTAGE_SECRETS_KEY` (AES-256-GCM). Losing or changing that key makes them unreadable.

{% hint style="info" %}
Where GitHub cannot reach `APP_URL` (`localhost`, a private address, a name without a public suffix), the page
says so and the app is created without a webhook. The worker asks GitHub instead:
[Webhooks or polling](../operate/webhooks-or-polling.md).
{% endhint %}

## Things to know

- The app is created private (`"public": false`): only the account that owns it can install it. One Vintage
  serves the organizations that account can install on. To serve several unrelated organizations, make the app
  public in its GitHub settings.
- To add another organization later, open `/setup` and choose "Install it on another one".
- The setup link GitHub sends you back with is good for one hour, in the browser that started it.
- Setup cannot be run twice: see [Replace the app](#replace-the-app).

## Register the app by hand

If GitHub refuses what `/setup` sends, or you manage the app's secrets yourself, register it in your
organization's settings: Developer settings, GitHub Apps, **New GitHub App**. Replace the address with your
`APP_URL`.

| Field | Value |
| :--- | :--- |
| Homepage URL | `https://vintage.example.com` |
| Callback URL | `https://vintage.example.com/auth/github/callback` |
| Setup URL | `https://vintage.example.com/setup/installed`, with "Redirect on update" ticked |
| Webhook | URL `https://vintage.example.com/webhooks/github`, with a secret. Untick "Active" where GitHub cannot reach Vintage |
| Repository permissions | Contents: read and write. Metadata: read. Checks: read. Commit statuses: read and write. Workflows: read and write. Pull requests: read and write |
| Organization permissions | Members: read |
| Subscribe to events | Check run, Check suite, Status, Push, Pull request, Repository, Membership, Organization, Team (only with a webhook) |
| Where can this app be installed | Only on this account |

After **Create GitHub App**, generate a client secret and a private key on the app's page. Add these lines to
`deploy/.env` (the slug is the last part of the app's public link, `github.com/apps/<slug>`):

```
GITHUB_APP_ID=
GITHUB_APP_SLUG=
GITHUB_CLIENT_ID=
GITHUB_CLIENT_SECRET=
GITHUB_WEBHOOK_SECRET=
GITHUB_PRIVATE_KEY=
```

`GITHUB_WEBHOOK_SECRET` stays empty for an app without a webhook. The key goes on one line, its newlines
written as `\n`. This prints it that way from the file GitHub gave you:

```bash
awk 'NF { printf "%s\\n", $0 }' the-downloaded-key.pem
```

Run the `up` command again and open `<APP_URL>/setup`: it now shows only the install step.

Values in the environment win over the stored ones when they name the whole app (every line above; the webhook
secret may be empty).

## GitHub Enterprise Server

Set its web and API addresses before creating the app:

| Variable | Example |
| :--- | :--- |
| `GITHUB_URL` | `https://github.example.com` |
| `GITHUB_API_URL` | `https://github.example.com/api/v3` |

## Replace the app

To use another app, delete the `github.*` rows from the `settings` table (or change the `GITHUB_*` variables)
and restart. With the bundle:

```bash
docker compose -f deploy/compose.yml exec -T postgres psql -U vintage -d vintage -c "DELETE FROM settings WHERE key LIKE 'github.%'"
```

Then open `/setup` again. Delete the old app on GitHub under your organization's settings, Developer settings,
GitHub Apps.

## An app made before pull requests were mirrored

Mirroring needs the **Pull requests: read and write** permission and the **Pull request** event. An app
created by `/setup` before this existed asks its owner to accept them once (GitHub, the organization's
settings, GitHub Apps, **Review request**), or add both by hand in the app's settings.

## An app made before the Workflows permission

Landing a change that edits a file in `.github/workflows` needs the **Workflows: read and write** permission. An
app created before `/setup` asked for it does not get it by itself:
[New permissions](../operate/upgrade.md#new-permissions) has the steps.

## See also

- [The GitHub App](../../reference/github-app.md): what each permission is for and what Vintage writes.
- [The first installation](../../tutorials/first-installation.md): the same flow on `localhost`, with what to
  expect at each step.
