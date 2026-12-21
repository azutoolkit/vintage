---
description: Who can see and do what in Vintage, how secrets and tokens are kept, and what an operator has to protect.
---

# Security

This page says what Vintage protects and how, so an operator knows what is theirs to protect. It names
settings, never values.

## Signing in

People sign in with GitHub. Email-and-password accounts exist for development and the specs only: in production
and staging the password routes answer 404. A local account belongs to no organization, because membership is
read from GitHub.

Everything except the sign-in pages, `/setup`, `/webhooks/github`, `/health`, the agent addresses and the static
assets needs a session. A signed-out visitor is sent to `/login` and brought back afterwards. Endpoints check
for themselves as well; the gate is what makes a missed check fail closed.

The session is kept in an encrypted cookie (`Secure`, `HttpOnly`, `SameSite=Strict`) and ends after 8 hours.
Because the cookie is `Secure`, sign-in needs https: put a TLS-terminating proxy in front of Vintage. The proxy
must add the `Strict-Transport-Security` header; Vintage sends it only when it terminates TLS itself.

Every form carries a signed token (CSRF protection).

## Organizations and access

An organization, its repositories, members and teams are what the last sync read from GitHub.

- A person sees the organizations whose member list holds their GitHub account. Every page below an
  organization answers 404 to anyone else, the same as for an organization that does not exist.
- A member without read access to a repository gets the same 404 for its reviews as for a review that does not
  exist, and the inbox leaves them out.
- Approving, instructing an agent and landing need write access to the repository on GitHub.
- Owners of the GitHub organization are its admins: they edit the policy, make agents, and switch landing and
  pull-request mirroring on.

An organization's policy may also keep some paths for some teams (`visibility`). Vintage then leaves those files
out of what it shows everyone else and lets only people who see a whole revision approve it. That is a rule about
Vintage's pages and tools, not about the code: see [Hidden paths](../reference/policy-file.md#hidden-paths).

What GitHub said about a person's access is remembered for ten minutes. Removing someone on GitHub takes effect
within that time for repository access, and at the next sync for membership.

## Agents

- An agent's token is shown **once**, when it is made or replaced. Vintage stores a SHA-256 digest, never the
  token. "Replace token" makes the old one stop working at once; "Revoke" takes access away and keeps the
  agent's reviews.
- The agent addresses (`/mcp`, `/api/v1`) never read a cookie, so a signed-in browser cannot be made to act as
  an agent. A request that names another site's `Origin` is refused.
- An agent reads the reviews of the repositories it was given and changes only the reviews it opened. It cannot
  approve.
- Calls are limited per agent, and wrong tokens per address ([Limits](../reference/limits.md)).

Treat a token as a password: keep it in the agent's environment, not in a repository.

## The GitHub App's credentials

`/setup` stores the app's private key, client secret and webhook secret in the database, sealed with
AES-256-GCM under `VINTAGE_SECRETS_KEY`. Each value is sealed for the place it is stored in, so a sealed value
copied into another row does not open there.

{% hint style="danger" %}
Changing or losing `VINTAGE_SECRETS_KEY` makes the stored secrets unreadable. Keep it as carefully as the
database, and back up `deploy/.env` with it.
{% endhint %}

`/setup` is closed in production and staging while `VINTAGE_SETUP_CODE` is unset, and asks for the code while it
is set. Clear it once the app exists.

## The Slack channel

An organization's Slack address lets anyone who holds it post to that channel, so it is kept like the GitHub
App's secrets: sealed under `VINTAGE_SECRETS_KEY`, set and removed by owners only, never shown again, never
logged and never put in an error message. Only `https://hooks.slack.com/services/...` is accepted, so the
setting cannot make Vintage call another host. What is posted is escaped, so a review title cannot ping a
channel or carry a link of its own.

## Webhooks

Each delivery to `/webhooks/github` is checked against the webhook secret (`X-Hub-Signature-256`) before
anything else, then stored and handled once by the worker. An app without a webhook has no secret, and every
delivery is refused.

## Code under review

- Vintage reads code; it never runs it. CI runs on GitHub, on the branches Vintage pushes.
- Git runs only with argument lists, a clean environment, a timeout and a cap on its output. A branch name or
  commit id from outside is checked before it reaches Git.
- The installation token is passed to Git in its environment, never in a URL or an argument.
- Templates escape everything. Comments are plain text. The diff is drawn by Vintage with every line escaped.
- Files that steer review or automation (`.vintage/`, CI workflows, `CODEOWNERS`, instructions to agents) are
  tagged security sensitive, and a repository's policy is read at the base commit, so a change cannot loosen
  the rules that judge it.

## What the default branch is protected by

The default branch moves only in the landing queue, under a lock per repository, by a push that names the commit
it replaces, and only to a commit whose checks passed (or at once where the repository lands without waiting).
An agent can ask for a landing; the policy and the checks decide.

## What the operator protects

| Thing | Why |
| --- | --- |
| `deploy/.env` | Holds every secret. `init-env.sh` writes it readable by you only; it is git-ignored |
| The database | Holds the sealed credentials, the token digests and every review |
| The mirror volume | Holds a copy of your repositories' code |
| The address | Keep the web port on loopback behind your TLS proxy |

## Known limits

- Sign-in attempts are counted per web process. Agent limits are too, unless `THROTTLE_STORE` is `redis`, which
  the Docker bundle sets.
- Hidden paths (`visibility`) hide files inside Vintage only. Anyone who can read the repository on GitHub can
  still clone it, and titles, intents and commit subjects are not hidden.
- A strict Content-Security-Policy is planned; the templates carry no inline styles so that it can be turned on.
- Vintage has been run against the real GitHub once, on one computer
  ([The first installation](../tutorials/first-installation.md#what-the-first-run-showed)).

## See also

- [Configuration](../reference/configuration.md)
- [The GitHub App](../reference/github-app.md)
- [Back up and restore](../how-to/operate/back-up-and-restore.md)
