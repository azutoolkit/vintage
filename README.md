# Vintage

Intent-first code review and landing for teams that ship with coding agents. Vintage sits over Git and GitHub:
it shows what a change is meant to do before the diff, orders the diff by risk, lets a reviewer hand an
instruction to the agent that wrote the change, and lands approved work through a queue that keeps `main` green.

Vintage is an [Azu](https://azutoolkit.org) application written in Crystal, on PostgreSQL (CQL) and Redis (JoobQ,
live updates).

> **Status:** the review and landing loop works end to end. It ran against the real GitHub for the first time on
> 2026-12-19, on one computer with a throwaway repository and one agent.
> [Before the first real organization](#before-the-first-real-organization) says what that run exercised and
> what it did not.

| [![The inbox of the demo organization: seven open reviews grouped into security and high-risk logic, mechanical, and approved, each with its risk, what it still needs and its size](docs/screenshots/inbox.png)](docs/screenshots/inbox.png) | [![A review page: what the change does and why, four claims marked as in the diff or not, the approvals it still needs, and the changed files grouped as read closely, logic and mechanical](docs/screenshots/review.png)](docs/screenshots/review.png) |
| --- | --- |
| The inbox: open reviews across an organization, riskiest first. | A review: the intent, the author's claims checked against the diff, and the files ordered by risk. |
| [![A diff with a thread under line 10: a reviewer's comment sent as an instruction to refactor-agent, with the agent's status below it](docs/screenshots/thread.png)](docs/screenshots/thread.png) | [![The landing page of acme/docs: nothing in line, review V-9 under test with one of two checks passed, main passing, one change that did not land, and the activity log](docs/screenshots/landing.png)](docs/screenshots/landing.png) |
| A thread on a line of the diff, sent as an instruction to the agent that wrote the change. | A repository's landing page: what is in line, what is under test, and what reached `main`. |
| [![Settings, Agents: three agents with their supervisors, repositories and connection state, beside the seven calls a connected agent can make](docs/screenshots/agents.png)](docs/screenshots/agents.png) | [![The same review page in the light theme](docs/screenshots/review-light.png)](docs/screenshots/review-light.png) |
| Settings, Agents: who supervises each agent, which repositories it may use, and what it can do. | The same review in the light theme. |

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
the setup code. The second builds the image, applies the database migrations and starts the rest. On a network
that re-signs HTTPS (the build stops at "certificate signer not trusted"), put its authority's certificate in
`deploy/certs/` first: [docs/first-installation.md](docs/first-installation.md) says how. Then:

1. Put a TLS-terminating proxy in front of `127.0.0.1:4000` and point your address at it. Sessions use `Secure`
   cookies, so sign-in needs https. The proxy must pass `GET` requests that stay open (server-sent events) without
   buffering them.
2. Open `<APP_URL>/setup`, enter the setup code and create the GitHub App ("Connecting GitHub" below).
3. Clear `VINTAGE_SETUP_CODE` in `deploy/.env` and run the `up` command again.

What runs:

| Service | Does | Keeps |
| --- | --- | --- |
| `web` | pages, the MCP server and API for agents, webhooks from GitHub | nothing |
| `worker` | every Git and GitHub operation, reading revisions, the landing queues | nothing |
| `migrate` | applies pending migrations and exits; `web` and `worker` wait for it | nothing |
| `postgres` | the data | volume `database` |
| `redis` | job queues, live updates, rate limits | volume `queue` |
| (shared by `web` and `worker`) | Git mirrors under `/data/mirrors` | volume `mirrors` |

All three Vintage services are one image and one binary: `vintage web`, `vintage worker`, `vintage migrate`.

### Settings

`deploy/.env.example` lists what the bundle reads; `.env.example` lists every variable the application knows.

| Variable | Needed | For |
| --- | --- | --- |
| `APP_URL` | yes | the public address: links, the GitHub App's callback and webhook addresses, the address agents connect to |
| `POSTGRES_PASSWORD` | yes | the bundle's database (letters and digits only) |
| `CSRF_SECRET`, `SESSION_SECRET`, `SPARK_SECRET`, `SOCIAL_AUTH_SECRET` | yes | signing forms, sessions and sign-in; production refuses to start without them |
| `VINTAGE_SECRETS_KEY` | yes | sealing the GitHub App's key in the database; **changing or losing it makes the stored key unreadable** |
| `VINTAGE_SETUP_CODE` | for first-run setup | `/setup` asks for it and is closed while it is unset |
| `VINTAGE_BIND`, `VINTAGE_PORT` | no (`127.0.0.1`, `4000`) | where the web container listens on the machine |
| `GITHUB_URL`, `GITHUB_API_URL` | GitHub Enterprise Server | its web and API addresses |
| `LANDING_CHECK_TIMEOUT_MINUTES` | no (60) | how long a batch under test waits for CI |
| `GITHUB_POLL_SECONDS` | no | how often the worker asks GitHub for news ("Connecting GitHub" below) |

With your own PostgreSQL or Redis, set `DATABASE_URL` and `REDIS_URL` on the three Vintage services instead and
remove the two bundled ones. The web process and the worker must be given the same `APP_URL`, the same secrets
and the same mirror volume.

### Day to day

```bash
docker compose -f deploy/compose.yml ps
```

```bash
docker compose -f deploy/compose.yml logs -f web worker
```

- **Health.** `GET /health` answers 200 when the web process is up; the image's health check calls it.
- **Upgrade.** Pull the new source, then run the `up -d --build` command again: `migrate` runs first, and
  `web` and `worker` restart on the new image. Migrations are reversible, but a downgrade is not automatic: back
  up first.
- **Back up** the database and `deploy/.env`. The mirrors need no backup: a lost mirror is fetched again from
  GitHub (only a revision whose branch was deleted there cannot be read again).

  ```bash
  docker compose -f deploy/compose.yml exec -T postgres pg_dump -U vintage -Fc vintage > vintage.dump
  ```

- **Restore** into an empty database, then start the bundle:

  ```bash
  docker compose -f deploy/compose.yml exec -T postgres pg_restore -U vintage -d vintage --clean --if-exists < vintage.dump
  ```

- **More than one machine.** Any number of `web` and `worker` containers may run against the same PostgreSQL and
  Redis. They all need the same mirror directory, so put `/data` on a shared filesystem. Each repository's
  landing queue is stepped by one process at a time (a PostgreSQL advisory lock), whichever worker gets there.
- **If Redis is lost**, queued jobs are lost with it: open reviews stay, and "Sync now", "Check for new commits"
  and "Try again" on a review start the work again. The worker looks at every landing queue every 20 seconds.

### Before the first real organization

Vintage ran against the real GitHub for the first time on 2026-12-19, following
[docs/first-installation.md](docs/first-installation.md): one computer with Docker, a GitHub App created by
`/setup`, a throwaway private repository with one workflow, and an agent connected over MCP. That guide lists
what the run showed, what it changed in Vintage, and what it did not reach. In short:

- **Worked against GitHub:** the app created from the manifest without a webhook, sign-in, reviews mirrored as
  pull requests with the `vintage/review` status, approval, landing through a tested `vintage/landing/...` branch
  (four times), a landing that failed its check and left `main` alone, a pull request opened by hand adopted as
  a review and closed with it, an instruction to an agent answered with a new revision.
- **Not exercised yet:** webhook delivery (the run was on `localhost`, where Vintage polls GitHub instead), two
  reviews landing in one batch, a conflict with the default branch, a second commit on a pull request opened by
  hand, branch protection or rulesets on the default branch, more than one organization, and anything larger
  than a toy repository.

Run the guide once on your own setup before you invite an organization: it takes about twenty minutes.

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

- `DATABASE_URL` is in `.env.development` and `.env.test`; `.env` (git-ignored) holds your secrets, and
  `.env.example` lists every variable.
- `azu db:seed` adds two demo organizations, repositories written to `data/local`, reviews in every state
  (threads, agents, a landing queue) and the account `dev@vintage.test`. Its password is printed once; set
  `SEED_PASSWORD` to choose it. Nothing in the seed talks to GitHub. The demo agents' tokens are thrown away:
  give one a new token under Settings, Agents to connect it.
- `azu dev` serves http://localhost:4000/ and rebuilds on change; the worker is a second process. In development
  the server listens on `127.0.0.1` only; set `HOST=0.0.0.0` to reach it from elsewhere.
- A schema change is a new migration (`azu generate migration ...`, then `azu db:migrate`, which also rewrites
  `src/db/schema.cr`).

Before a change is done:

```bash
crystal tool format --check src spec
```

```bash
crystal spec
```

```bash
shards build
```

The specs need PostgreSQL and Redis; migrate the test database once with `azu db:migrate --env test`.
`.github/workflows/ci.yml` runs the same three, then builds the image and boots the bundle.
`AGENTS.md` has the rules the code follows.

## User interface

The interface is hand-written: `public/assets/vintage.css` (design tokens as CSS custom properties, light and dark)
and `public/assets/vintage.js` (theme switch, command palette, keyboard shortcuts). There is no Node build step and
no CSS framework. Inter and JetBrains Mono are served from `public/assets/fonts/` under the SIL Open Font License.

- `public/templates/base_layout.jinja` is the document; `app_layout.jinja` adds the top bar for signed-in pages and
  `blank_layout.jinja` centers a single card (sign-in, setup).
- Colour carries meaning only: risk, agent identity, diff additions and removals, passed and failed.
- Every page renders completely without JavaScript; the script only adds conveniences.
- Shortcuts: `Ctrl K` (or `⌘ K`) opens the command palette, `?` lists the rest.
- The screenshots at the top of this file are the demo seed, taken by `docs/screenshots/capture.mjs`. Run it again
  when a page changes; its first lines say how.

## Sign-in

People sign in with GitHub. Email-and-password accounts exist for development and the specs only: in production
and staging the password routes answer 404 (`Vintage.local_accounts?`). A local account belongs to no
organization, because membership is read from GitHub.

Everything except the sign-in pages, `/setup`, `/webhooks/github`, `/health` and the static assets needs a
session (`Vintage::SignInGate`); a signed-out visitor is sent to `/login` and brought back afterwards.

## Connecting GitHub

Vintage works through one GitHub App that you own. `/setup` creates it with GitHub's app-manifest flow, so nobody
copies permissions or keys by hand:

1. Set `APP_URL` to the public address of this Vintage. GitHub sends browsers and webhooks there.
2. In production and staging set `VINTAGE_SETUP_CODE` to a long random value; `/setup` asks for it, and stays
   closed while it is unset. Remove it once the app exists.
3. Open `/setup`, name the GitHub organization (you must be one of its owners) and confirm the app on GitHub.
   Vintage stores the app's id, private key, client secret and webhook secret in the `settings` table, the
   secrets sealed with `VINTAGE_SECRETS_KEY` (AES-256-GCM). Losing or changing that key makes them unreadable.
4. Install the app on the organization and choose its repositories. GitHub sends you back and the first sync runs.

Things to know:

- The app is created private (`"public": false`): only the account that owns it can install it. One Vintage
  serves the organizations that account can install on; to serve several unrelated organizations, make the app
  public in its GitHub settings.
- An app registered by hand works too: set the `GITHUB_*` variables listed in `.env.example` (in the bundle:
  `deploy/.env`). They win over the stored values, and `/setup` then only shows the install step.
  [docs/first-installation.md](docs/first-installation.md), "The app by hand", lists what to enter on GitHub.
- Setup cannot be run twice. To replace the app, delete the `github.*` rows from `settings` (or change the
  `GITHUB_*` variables) and restart.
- Webhooks arrive at `POST /webhooks/github`. Each is checked against the webhook secret (`X-Hub-Signature-256`),
  stored in `webhook_deliveries` and handled once, by the worker.
- **Where GitHub cannot reach Vintage** (`APP_URL` is `localhost`, a private address or a name without a public
  suffix) the app is created without a webhook (GitHub refuses one it cannot reach, switched off or not), and the
  worker asks GitHub instead, every 30 seconds:
  it fetches the repositories that have an open review or a change in the landing queue, gives a review a revision
  when its branch moved, reads what CI says about the commits being tested for landing, and adopts pull requests
  where a repository mirrors them. With webhooks on, the same round runs every 10 minutes and catches a missed
  delivery. `GITHUB_POLL_SECONDS` sets the pause (at least 10; `0` turns it off). Members, teams and the list of
  repositories still sync on install, from the redirect back to `/setup/installed`, and from **Sync now** under
  Settings, Repositories (owners only).
- The worker (`vintage worker`, JoobQ on Redis) does the syncing; run it next to the web process.

## Organizations and access

An organization, its repositories, members and teams are what the last sync read from GitHub. A person sees the
organizations whose member list holds their GitHub account, and every page below `/:org` answers 404 to anyone
else (`Vintage::OrganizationPolicy`), the same as for an organization that does not exist. Owners of the GitHub
organization are its admins here.

## Reviews

A review is one change to one repository: a branch (or a commit) and the branch it is meant for. Its number is
counted per organization and shown as `V-12`. Every state of the change is a revision (`v1`, `v2`, ...).

- **Opening one**: Inbox, New review. Push the branch to GitHub first; Vintage reads it from there. Whoever can
  read the repository on GitHub can see its reviews, open one and add a revision (the branch has to be on GitHub
  already, which is where write access is checked). A member without read access gets the same 404 as for a
  review that does not exist, and the inbox leaves it out. A repository that is not private is readable by every
  member; other answers come from GitHub and are remembered for ten minutes.
- **New revisions**: a `push` webhook to a branch an open review follows adds a revision by itself. "Check for new
  commits" on the review does the same on request. A review opened from a commit id takes the next commit id.
- **Reading**: the worker (`DeriveRevisionJob`) fetches the repository into a mirror, finds where the branch left
  the target, and stores the diff. The page shows it per file; `v1 → v2` shows only what changed between two
  revisions. While a revision is being read the page refreshes itself; a revision that could not be read says why
  and can be tried again.
- **Limits**: a binary file and a file with more than 3,000 changed lines are listed without lines. A revision
  keeps its first 3,000 files and says so when there were more. A page draws about 4,000 lines; the files after
  that open one at a time.

### Risk and what to read first

When a revision is read, every hunk gets tags and the revision gets a risk: high, medium or low. The review
page orders files by it ("Read closely", "Logic", "Mechanical"), folds the mechanical ones, and `]` / `[` step
through the risky hunks. The inbox is grouped the same way.

| Tag | Means |
| --- | --- |
| `security_sensitive` | the path or the changed lines touch authentication, tokens, keys, crypto, permissions or secrets |
| `public_api_change` | an exported declaration changed, or the file is a contract (`.proto`, GraphQL, OpenAPI, `.d.ts`) |
| `internal_logic` | code changed and nothing above applies |
| `test_only`, `moved`, `generated`, `formatting_only`, `comments_only` | mechanical: tests, code moved unchanged, lock files and build output, whitespace, comments and docs |

The classifier is a set of rules over paths and lines, not a parser. It errs towards the riskier tag, so expect
a false "security-sensitive" now and then and no false "mechanical". Exported declarations are recognised in
Rust, JavaScript and TypeScript, Go, Python, PHP and the JVM-style languages; in Ruby and Crystal, where nothing
in a line says "public", a change counts as logic.

### Claims

Whoever opens a review can state what the change does, one claim per line (at most 12). A line may end with
`path:line` to point at the code. Vintage checks one thing: that the line is part of the revision's diff. A claim shows
"In the diff" with a link to the line, or "Not in the diff". It does not judge whether the claim is true;
that stays with the reader.

### Policy and approvals

A policy says who has to approve which kind of change. The organization's default is under Settings, Default
policy: every member can read it and try it on an open review, owners edit it as YAML.

```yaml
default:
  approvals: 1              # from anyone with write access, when no rule below asks for something

rules:
  - name: auth-logic
    when:
      paths: ["**/auth/**"]                      # any of these paths ...
      tags: [security_sensitive, internal_logic] # ... with any of these tags, in the same file
    require:
      team: sec-team        # a GitHub team of the organization
      approvals: 1
  - name: docs
    when:
      only_tags: [comments_only, formatting_only] # every file carries only these tags
    require:
      approvals: 0          # nothing needed
```

- The file is read strictly: an unknown key, tag or a malformed name is an error that names the rule, and a
  policy with errors is not saved (the draft is kept for 30 minutes so it can be fixed).
- Every matching rule with a team adds that team. Of the rules without a team, the first that matches decides
  how many approvals from anyone with write access are needed. `default` applies when no rule asked for anything.
- A repository can add its own rules in `.vintage/policy.yml`. They are read **at the commit the change
  started from**, not from the change itself, so a change cannot loosen the rules that judge it. Repository
  rules can add teams and raise counts; they cannot remove a team or lower a count. A repository file that
  cannot be used is left out, and the review says so.
- An approval belongs to one revision. A new revision needs approving again. Approving needs write access to
  the repository on GitHub, and the person who opened the review cannot approve it.
- One approval counts for every team its giver is in. A team GitHub does not know is shown as such and can
  never be satisfied, so fix the policy rather than wait.
- From the inbox, "Approve all" covers only low-risk reviews that need nothing but an approval from anyone, and
  each is checked again when the button is pressed.
- Changing the organization's policy re-judges open reviews the next time each is opened.

### Threads

A thread is a conversation about one line of the change, or about the change as a whole. Click a line number
in the diff to start one there (without JavaScript: "Start a thread" under the files, with the file and the
line). Anyone who can read the review can comment and reply. Whoever started a thread, the review's author and
anyone with write access can resolve it or open it again. Comments are plain text.

- **A new revision moves threads with their lines.** Vintage follows each line through the difference between
  the two revisions (renames included). When the line was rewritten or removed, the thread stays on the
  revision it was written on and is marked "Outdated", with the line it was about.
- **Instructing an agent.** On a review an agent opened, a comment can be sent as an instruction ("Instruct
  <agent>", needs write access). The thread then shows what the agent is doing: waiting, its last status line,
  the revision it answered with, or why it could not. An agent gets three instructions per thread; after that
  the thread says a person takes it from here. When the agent is not connected the thread says so: never
  connected, offline with the time of its last call, or its token revoked.

### Agents

A coding agent works in Vintage as itself: it opens reviews in its own name, answers the instructions reviewers
leave in threads, and asks for its change to land. It cannot approve, and it changes only the reviews it opened.

- **Making one.** Settings, Agents (owners): a name, the person who supervises it, and all repositories or the
  ones you tick. The page then shows the agent's token **once**, with the command that connects Claude Code and
  the same as an `.mcp.json` entry. Vintage keeps a SHA-256 digest of the token, never the token. "Replace token"
  makes a new one and the old one stops working at once; "Revoke" takes access away and keeps the agent's reviews.
- **Connecting.** `POST <APP_URL>/mcp` is an [MCP](https://modelcontextprotocol.io) server (Streamable HTTP, one
  JSON answer per request, no session). The same operations are a JSON API under `/api/v1`, described at
  `GET /api/v1/openapi.json`. Both take the token as `Authorization: Bearer <token>`.
  [docs/connect-an-agent.md](docs/connect-an-agent.md) has the steps, the tools and a prompt for the agent.
- **What the supervisor's approval is worth.** A rule that asks for a team does not count the approval of the
  person supervising the agent that wrote the change, unless the rule says `supervisor_counts: true`. The review
  says so when it happens.
- **Getting work to the agent.** The agent asks for work and waits (`vintage_wait_for_work`, up to 50 seconds per
  call); an instruction reaches a waiting agent at once. Nothing is pushed to the agent, so it works behind a
  firewall, and an agent that is not running shows as offline.
- **Limits.** 300 calls a minute per agent (`AGENT_RATE_LIMIT`), 20 wrong tokens a minute per address; both are
  counted per web process unless `THROTTLE_STORE=redis`. A request body is at most 1 MB.

### Landing

Where a repository has landing on (Settings, Repositories, owners), an approved review reaches the default branch
through Vintage instead of a merge button.

- **Asking.** "Land" on the review page, or `vintage_request_land` from the agent that wrote it. It needs write
  access to the repository. Asked early, the review lands the moment it has its approvals.
- **One commit per review.** Vintage squashes the review onto the tip of the default branch: the author is the
  review's author, the committer is Vintage, the message carries the title, the intent, a link to the review and
  who approved. History stays linear.
- **Tested as it will land.** Up to four queued reviews that touch different files are stacked on the tip and
  pushed to `vintage/landing/<n>`. CI has to run on those branches (GitHub Actions:
  `on: push: branches: ["vintage/landing/**"]`). When the checks pass, the default branch moves to exactly that
  commit, by a compare-and-swap push; it never moves to a commit that was not tested. If someone pushed to the
  default branch meanwhile, the batch is built and tested again.
- **What "the checks pass" means.** Every check that reported on the commit, or the checks named for the
  repository when you list them. A repository can also land without waiting (`CI: none`). A batch that hears
  nothing for `LANDING_CHECK_TIMEOUT_MINUTES` (default 60) is stopped.
- **When it does not land.** A failed batch of several is taken apart and each change tested alone. A change
  that fails alone, or no longer merges, stays open with the reason on its page and on the landing page. If an
  agent wrote it, the agent gets the repair as a task (three per review at most); its answer is a new revision,
  which needs its approvals again.
- **A new revision or a withdrawn approval** takes the review out of the line.
- **A failing default branch.** The landing page of a repository shows what CI said about the newest commits.
  When the newest one fails it names the commit it started with, or lists the commits CI skipped, and "Revert"
  opens a review that takes one back out. A revert is approved, tested and landed like any other change.
- **On GitHub.** The Vintage app must be allowed to push to the default branch: where a branch protection rule or
  a ruleset applies, add the app to those who may bypass it.

The worker runs the queue; each repository is stepped by one process at a time.

### Pull requests

Off by default, per repository: Settings, Repositories, **Change**, "Mirror reviews as pull requests on GitHub"
(owners only, since it writes to GitHub). With it on, a review and a pull request are two views of one change:

- **A review gets a pull request.** Its title is the review's; its body is the intent, the why and the claims,
  followed by a block Vintage keeps current (a link to the review, the revision, the risk, what is still needed).
  Only that block, between `<!-- vintage:start -->` and `<!-- vintage:end -->`, is ever replaced. A review of a
  bare commit gets a branch `vintage/review/<number>`, removed when the review ends.
- **A commit status `vintage/review`** on the head commit: pending with what the policy still needs, success once
  approved. A branch protection rule can require it.
- **A pull request opened on GitHub becomes a review**, with its author (matched by GitHub login) and its
  description as the intent. New commits add revisions; a new title is taken over; closing it closes the review;
  merging it on GitHub marks the review landed outside Vintage and takes it out of the queue. Drafts wait until
  they are ready. Pull requests from forks are not adopted: Vintage reads code from the repository itself.
- **Landing closes the pull request** with a comment naming the landed commit. Vintage lands a change as one new
  commit, so GitHub shows "closed", not "merged". Closing a review in Vintage (**Close review** on its page, for
  its author or anyone with write access) closes the pull request too; reopening opens it again.
- **Comments stay in Vintage.** Threads, approvals and instructions to agents are not copied to GitHub, and
  comments made on GitHub are not read.

Vintage calls GitHub only when what the pull request should say has changed. When GitHub refuses, the review says
so in one line and the worker tries again. The app needs the **Pull requests: read and write** permission and
the **Pull request** event: an app created by `/setup` before this existed asks its owner to accept them once
(GitHub, the organization's settings, GitHub Apps, **Review request**), or add both by hand in the app's settings.

### Live updates

An open review page and the inbox update themselves: a new comment, an approval, a resolved thread, a revision
that has been read. The server sends "something changed" over server-sent events (`/:org/reviews/:number/events`,
`/:org/inbox/events`), never the content; the page then asks for itself again, so access is checked as for any
request. A new revision never replaces the diff someone is reading: a notice offers it. A part of the page someone
is typing in is left alone until they are done. Web processes and the worker pass these messages through Redis
(`PUBSUB_REDIS_URL`, else `REDIS_URL`, else Redis on localhost); an announcement that
cannot be sent is logged and never fails the request that made the change.

### Git mirrors

Code is read from Git, never through the GitHub API. Each repository has one bare mirror under `VINTAGE_MIRRORS`
(default `data/mirrors`), fetched with a short-lived installation token that is passed to Git in its environment,
never in a URL or an argument. Every revision is pinned under `refs/vintage/` so its commits stay readable after
the branch is deleted. **The web process and the worker must see the same directory**: one volume when they run
in different containers, a shared filesystem when they run on different machines. A lost mirror is fetched again;
only revisions whose branch is gone on GitHub cannot be read again.

### Working without GitHub

With `VINTAGE_LOCAL_REPOSITORIES` set (`.env.development` sets `data/local`), repositories are bare Git
repositories at `<directory>/<owner>/<name>.git` and every member may write. This is for development, the specs
and the demo seed; production and staging ignore the variable. Remove the line to develop against a real
GitHub App.

## License

MIT, see [LICENSE](LICENSE). Built on [Azu](https://azutoolkit.org), [CQL](https://github.com/azutoolkit/cql),
[JoobQ](https://github.com/azutoolkit/joobq) and [Crystal](https://crystal-lang.org).
