<p align="center">
  <img src="public/assets/logo/vintage-mark.svg" width="72" height="72" alt="Vintage">
</p>

# Vintage

Intent-first code review and landing for teams that ship with coding agents. Vintage sits over Git and GitHub:
it shows what a change is meant to do before the diff, orders the diff by risk, lets a reviewer hand an
instruction to the agent that wrote the change, and lands approved work through a queue that keeps `main` green.

Vintage is an [Azu](https://azutoolkit.org) application written in Crystal, on PostgreSQL (CQL) and Redis (JoobQ,
live updates).

| [![The inbox of the demo organization: seven open reviews grouped into security and high-risk logic, mechanical, and approved, each with its risk, what it still needs and its size](docs/screenshots/inbox.png)](docs/screenshots/inbox.png) | [![The overview of a review: where the change stands, what it does and why, four claims each marked with where it points, and the approvals it still needs](docs/screenshots/review.png)](docs/screenshots/review.png) |
| --- | --- |
| The inbox: open reviews across an organization, riskiest first. | A review: the intent, where each of the author's claims points, and what it still needs. |
| [![A diff with a thread under line 10: a reviewer's comment sent as an instruction to refactor-agent, with the agent's status below it](docs/screenshots/thread.png)](docs/screenshots/thread.png) | [![The landing page of acme/docs: nothing in line, review V-9 under test with one of two checks passed, main passing, one change that did not land, and the activity log](docs/screenshots/landing.png)](docs/screenshots/landing.png) |
| A thread on a line of the diff, sent as an instruction to the agent that wrote the change. | A repository's landing page: what is in line, what is under test, and what reached `main`. |
| [![Settings, Agents: three agents with their supervisors, repositories and connection state, beside the calls a connected agent can make](docs/screenshots/agents.png)](docs/screenshots/agents.png) | [![The diff of the same review in the light theme: files grouped by risk with a mark for those already viewed, a thread under a line, and a bar with the reading progress and Approve](docs/screenshots/diff.png)](docs/screenshots/diff.png) |
| Settings, Agents: who supervises each agent, which repositories it may use, and what it can do. | The diff of the same review, in the light theme. |

> **Status:** version 0.1.0. The review and landing loop is covered by specs against local repositories and a
> stand-in for GitHub, and it ran against the real GitHub for the first time on 2026-12-19: one computer with
> Docker, a GitHub App created by `/setup`, a throwaway private repository with one workflow, and an agent
> connected over MCP. [The first installation](docs/tutorials/first-installation.md) lists what that run showed,
> what it changed in Vintage, and what it did not reach. Expect fixes as more setups run it.

## What it does

- **Intent before the diff.** A review opens with what the change does, why, and the author's claims. Vintage
  checks that each claim points at a line of the diff.
- **The diff ordered by risk.** Every hunk is tagged, and security-sensitive and public API changes come first.
  Mechanical changes (tests, moved code, generated files, formatting, comments) are folded.
- **Policies.** Who has to approve which kind of change, as a short YAML file per organization, with rules a
  repository can add.
- **Agents as authors.** A coding agent opens reviews in its own name over MCP or HTTP, answers the
  instructions reviewers leave in threads, and asks for its change to land. It cannot approve.
- **A landing queue.** Approved reviews are squashed, tested together on a branch, and the default branch moves
  only to the tested commit.
- **Pull requests, if you want them.** A review and a GitHub pull request can be two views of one change.

## Running Vintage

The bundle in `deploy/` runs everything on one machine with Docker Compose: the web process, the worker,
PostgreSQL 16, Redis 7 and a volume for the Git mirrors.

```bash
deploy/init-env.sh https://vintage.example.com
```

```bash
docker compose -f deploy/compose.yml up -d --build
```

The first command writes `deploy/.env` (git-ignored, readable by you only) with fresh random secrets and prints
the setup code. The second builds the image, applies the database migrations and starts the rest. Then put a
TLS-terminating proxy in front of `127.0.0.1:4000`, open `<APP_URL>/setup`, enter the setup code and create the
GitHub App.

- On your own computer first, against the real GitHub, in about twenty minutes:
  [The first installation](docs/tutorials/first-installation.md).
- On a server: [Deploy with Docker](docs/how-to/install/deploy-with-docker.md).
- On Render, from the Blueprint in `render.yaml`: [Deploy on Render](docs/how-to/install/deploy-on-render.md),
  or [create it in your own account](https://render.com/deploy?repo=https://github.com/azutoolkit/vintage).
- On a network that re-signs HTTPS (the build stops at "certificate signer not trusted"):
  [Trust your network's certificates](docs/how-to/install/trust-network-certificates.md).

## Documentation

Everything is in [`docs/`](docs/README.md), listed in [`docs/SUMMARY.md`](docs/SUMMARY.md).

| You want to | Read |
| --- | --- |
| Understand the model | [How a change moves](docs/explanation/how-a-change-moves.md) |
| Review and land a first change | [Review and land a change](docs/tutorials/review-and-land-a-change.md) |
| Connect Claude Code or another agent | [Connect an agent](docs/how-to/agents/connect-an-agent.md), [MCP tools](docs/reference/mcp-tools.md) |
| Drive reviews from a terminal or a script | [Use the command line](docs/how-to/agents/use-the-cli.md), [The `vintage` command](docs/reference/cli.md) |
| Create or replace the GitHub App | [Create the GitHub App](docs/how-to/install/create-the-github-app.md), [The GitHub App](docs/reference/github-app.md) |
| Turn on landing, and deal with a failure | [Turn on landing](docs/how-to/landing/turn-on-landing.md), [When a landing fails](docs/how-to/landing/when-a-landing-fails.md) |
| Mirror reviews as pull requests | [Mirror reviews as pull requests](docs/how-to/pull-requests/mirror-reviews-as-pull-requests.md) |
| Say who must approve what | [Write a policy](docs/how-to/policies/write-a-policy.md), [Policy file](docs/reference/policy-file.md) |
| Look up a setting | [Configuration](docs/reference/configuration.md) |
| Operate it | [Webhooks or polling](docs/how-to/operate/webhooks-or-polling.md), [Look at production](docs/how-to/operate/look-at-production.md), [Back up and restore](docs/how-to/operate/back-up-and-restore.md), [Upgrade](docs/how-to/operate/upgrade.md), [Run on several machines](docs/how-to/operate/run-on-several-machines.md) |
| Find out why something did not work | [Troubleshooting](docs/troubleshooting.md) |
| Know how it is built and what it protects | [Architecture](docs/explanation/architecture.md), [Security](docs/explanation/security.md) |

## Development

You need [Crystal](https://crystal-lang.org/install/) 1.22.1 or newer, Git, PostgreSQL and Redis, and the
[Azu CLI](https://github.com/azutoolkit/azu_cli) (`azu`).

```bash
shards install
```

```bash
azu db:setup
```

```bash
azu db:seed
```

```bash
azu dev
```

```bash
crystal run src/worker.cr
```

`azu db:seed` adds demo organizations, repositories and reviews in every state, and prints the demo account's
password once. The screenshots at the top of this file are that seed, taken by `docs/screenshots/capture.mjs`: run it
again when a page changes (its first lines say how). Before a change is done:

```bash
crystal tool format --check src spec
```

```bash
crystal spec
```

```bash
shards build
```

[Development setup](docs/contributing/setup.md) has the details, and `AGENTS.md` has the rules the code follows.

## License

MIT, see [LICENSE](LICENSE). Built on [Azu](https://azutoolkit.org), [CQL](https://github.com/azutoolkit/cql),
[JoobQ](https://github.com/azutoolkit/joobq) and [Crystal](https://crystal-lang.org).
