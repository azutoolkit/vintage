---
description: What to look at when Vintage does not do what a guide said it would, by symptom.
---

# Troubleshooting

Each entry is a symptom, the cause, and what to do. Two commands answer most questions on the Docker bundle:

```bash
docker compose -f deploy/compose.yml ps
```

```bash
docker compose -f deploy/compose.yml logs -f web worker
```

`web` and `worker` should be running and `migrate` exited with 0. Logs never contain tokens or keys, but leave
`deploy/.env` out of anything you share.

## Installing and starting

| Symptom | Cause and fix |
| :--- | :--- |
| The build stops at "certificate signer not trusted" | Your network re-signs HTTPS with an authority a container does not trust. [Trust your network's certificates](how-to/install/trust-network-certificates.md) |
| The build stops with "... holds no PEM certificate" or "... is empty" | A file in `deploy/certs/` is binary (DER) or the export found nothing. The message names the file and the command that converts it |
| `deploy/init-env.sh` says "exists already; it was left alone" | `deploy/.env` is there from an earlier run. The script never overwrites it: edit the file, or remove it to start over (that discards its secrets) |
| Compose stops with "Set APP_URL in deploy/.env" (or another name) | The variable is missing from `deploy/.env`. `deploy/init-env.sh` writes all of the required ones |
| `web` exits at once in production | A required secret is unset. [Configuration](reference/configuration.md) lists the ones production refuses to start without |
| Signing in returns you to the sign-in page | Sessions use `Secure` cookies: the address must be https, except `http://localhost`, where Chrome, Edge and Firefox accept them and Safari does not |
| The container is killed for memory (`oomKilled` on Render) every ten minutes or so, with nothing in the log before it | In images before 2027, a fetch could start Git's own repack of a large mirror, which takes more than 512 MB. Upgrade: the worker now repacks within a bound |
| Pages load but never update by themselves | The proxy in front of Vintage buffers responses. It must pass `GET` requests that stay open (server-sent events) without buffering |

## Setup and sign-in

| Symptom | Cause and fix |
| :--- | :--- |
| `/setup` says "Setup is closed" | `VINTAGE_SETUP_CODE` is unset in production or staging. Set it, restart, open the page again |
| GitHub shows an error instead of the app's confirmation page | Its message names the part of the manifest it refuses. Register the app by hand: [Create the GitHub App](how-to/install/create-the-github-app.md#register-the-app-by-hand) |
| The browser comes back from GitHub to an error page | Look at the `web` log. The setup link is good for one hour and only in the browser that started it |
| The sign-in page offers only "Set up Vintage" | This Vintage has no GitHub App yet, so nobody can sign in with GitHub |
| "No organization yet" after signing in | You are not a member of an organization that installed the app, or the last sync was before you joined. An owner presses **Sync now** under Settings, Repositories |
| The log says "the stored secret for ... cannot be opened: was VINTAGE_SECRETS_KEY changed?" | It was. Put the old key back; without it the stored GitHub App key is lost and the app must be [replaced](how-to/install/create-the-github-app.md#replace-the-app) |
| "The app is suspended on ..." in the inbox or under Repositories | An owner suspended the installation on GitHub. They resume it there |

## Reviews

| Symptom | Cause and fix |
| :--- | :--- |
| A review stays on "Reading v1 from Git" | The worker is not running, or cannot reach GitHub. Check `worker` in the two commands above |
| "v1 could not be read" with "has no branch ... to compare with" | The target branch does not exist in the repository. Close the review and open it with the right **Into** |
| "... shares no history with ..." | The branch was not created from the target branch's history |
| "Everything on ... is already in ..." | The branch has no commit of its own yet. Push one, then **Try again** |
| "GitHub did not let Vintage fetch this repository" | The app lost access to it: check the installation's repositories on GitHub |
| A push did not add a revision | Without webhooks, a push shows up within the polling pause (30 seconds by default). **Check for new commits** on the review asks at once |
| The repository is not in the **New review** list | You cannot read it on GitHub, or the app was not given it. An owner chooses repositories on GitHub and presses **Sync now** |
| A page that exists answers 404 | You are not a member of the organization, or cannot read the repository. Vintage answers both the same as "does not exist" |
| "Approve" is missing | The note under the button's place says why: you opened the review, you lack write access, or the revision is still being read |
| "You opened this review. Someone else approves it." and there is nobody else | You are the only member. Add `sole_maintainer: true` to the default policy ([One maintainer](reference/policy-file.md#one-maintainer)), or have your agent open the review: a pull request an agent opens with your GitHub account counts as yours |
| A team is shown as unknown and never satisfied | The policy names a team GitHub does not have. Fix the policy, or create the team and **Sync now** |

## Landing

| Symptom | Cause and fix |
| :--- | :--- |
| "Landing through Vintage is off for ..." | An owner turns it on under Settings, Repositories: [Turn on landing](how-to/landing/turn-on-landing.md) |
| "No check reported on ... within 60 minutes. CI has to run on branches named vintage/landing/*." | The workflow does not run on the landing branches. Add `"vintage/landing/**"` to its push branches |
| "The checks on ... did not finish within 60 minutes." | CI is slower than `LANDING_CHECK_TIMEOUT_MINUTES`, or a named check never reports. Raise the timeout or correct "Checks that must pass" |
| "... could not be moved: the Git host refused the push (...)" | A branch protection rule or ruleset applies. Add the Vintage app to those who may bypass it |
| "The Git host refused the commit to test: it changes a GitHub Actions workflow ..." | The app lacks the **Workflows** permission: [New permissions](how-to/operate/upgrade.md#new-permissions) |
| The worker logs "landing: repository ... could not be stepped (...)" | A step failed and is tried again; no change is blamed. The words after "Git could not do this:" are Git's own |
| The worker logs "Resource not accessible by integration" | The app lacks a permission. Compare its permissions on GitHub with [The GitHub App](reference/github-app.md) |
| "It no longer merges into main: ... conflict." | The change conflicts with what landed meanwhile. [When a landing fails](how-to/landing/when-a-landing-fails.md) |
| A queued review left the queue by itself | A new revision arrived or an approval was withdrawn. The new revision needs its own approvals |

## Agents

| Symptom | Cause and fix |
| :--- | :--- |
| The agent says it has no Vintage tools | The MCP server was added in another folder, or with an empty token. Run `claude mcp list` in the folder the agent works in |
| `401` with `unauthorized` | No token, a wrong one, or a revoked one. An owner makes a new one with **Replace token** under Settings, Agents |
| `403` with `forbidden_origin` | The call came from a web page of another site. Call from the agent's own process |
| `429` with `too_many_requests` | Over 300 calls a minute for the agent, or 20 wrong tokens a minute from one address. `Retry-After` has the seconds to wait |
| Settings, Agents shows "Never connected" or "Offline" | Nothing is pushed to an agent: it shows as online only while it calls. Start it and let it call `vintage_wait_for_work` |
| "... has had 3 attempts in this thread. A person takes it from here." | The limit of three instructions per thread. Finish it yourself or start a new thread |
| A submitted branch shows a revision in state `failed` | The branch was never pushed, or is not in this repository. The feedback's `error` says which |

## Pull requests

| Symptom | Cause and fix |
| :--- | :--- |
| "The pull request on GitHub is out of date: ..." on a review | GitHub refused a call; the worker tries again. If it says "Resource not accessible by integration", the app lacks the **Pull requests** permission: accept the request under the organization's settings, GitHub Apps |
| A pull request opened on GitHub is not in the inbox | It is a draft, comes from a fork, or the repository's "Mirror reviews as pull requests" is off. Drafts are taken when they are marked ready |
| GitHub shows a landed change as "closed", not "merged" | Vintage lands a change as one new commit, so GitHub sees no merge. The closing comment names the landed commit |

## If Redis is lost

Queued jobs are lost with it. Open reviews stay: **Sync now**, **Check for new commits** and **Try again** on a
review start the work again, and the worker looks at every landing queue every 20 seconds.

## What to report

For anything that did not behave as written: the step, what you saw, and the lines the worker or the web
process logged at that moment.
