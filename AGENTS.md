# Working in vintage

`vintage` is an Azu web application written in Crystal, created with the Azu CLI (`azu`).
The module is `Vintage` and the entry point is `src/vintage.cr`. This file is for AI coding agents and
for people who are new to the project: it says how to find out what is here, how to run things, and which
rules the code follows.

## Start here

```bash
azu context --json    # this project: versions, database, models, routes, jobs, env names (reads files only)
azu commands --json   # every azu command with its options (the CLI described as data)
azu doctor --json     # is this machine ready: Crystal, shards, database, env, port
```

## Running azu without a terminal

- Add `--json` and you get exactly one JSON document on stdout; log lines go to stderr.
- Exit codes: `0` done, `1` it ran and failed, `2` the call was wrong (unknown option, bad value) and nothing changed.
- A destructive command (`db:drop`, `db:reset`, `db:rollback`, `session:clear`) asks first. Without a terminal it
  ends with exit code 2 instead: pass `--yes` when the change is intended, and `--dry-run` first where it exists.
- `azu <command> --help` prints the options and never runs the command.
- `azu dev`, `azu console` and `azu joobq` are interactive screens for a person. Do not start them from a script.

## Everyday commands

```bash
shards install                         # dependencies
azu db:setup                           # create the database and run the migrations
azu db:status --json                   # which migrations are applied
azu db:migrate                         # run pending migrations
azu db:seed                            # run src/db/seed.cr and src/db/seeds/, once each
azu routes --json                      # the routes, exact (compiles the app)
azu test                               # crystal spec (azu test --filter NAME runs matching examples)
azu test --json                        # the counts and the failing examples as one JSON document
crystal tool format --check src spec sim # formatting, as CI checks it
shards build                           # compile bin/vintage-server (the app) and bin/vintage (the CLI)
```

## Generating code

Prefer the generators to hand-written boilerplate: they keep names, files, schema and templates in step.

```bash
azu generate scaffold Post title:string body:text published:bool --dry-run   # lists the files, writes nothing
azu generate scaffold Post title:string body:text published:bool --yes       # writes them
azu undo --dry-run                                                           # what the last generate would revert
azu undo                                                                     # revert it (files edited since are kept)
```

`azu commands --json` lists the generator types (`generators`) and the field types (`field_types`). Fields are
`name:type`, with `user:references` for a foreign key. After a generator that adds a table, run `azu db:migrate`.

## Documentation for the installed versions

After `shards install` the documentation of each library, at the version this project uses, is on disk.
Read it there instead of answering from memory: these libraries change between releases.

| Library | Start at | For |
| --- | --- | --- |
| Azu | `lib/azu/docs/SUMMARY.md` | endpoints, request contracts, responses, templates, channels, handlers |
| CQL | `lib/cql/docs/SUMMARY.md` | models, queries, migrations, schema |
| JoobQ | `lib/joobq/docs/SUMMARY.md` | background jobs, queues, the worker (when the project has jobs) |

`lib/` is installed code: read it, never edit it.

## Where things are

| Path | Holds |
| --- | --- |
| `src/vintage.cr` | Boot: loads `.env`, configuration, the handler pipeline |
| `src/main.cr`, `src/services/processes.cr` | The deployed binary: `vintage-server web`, `vintage-server worker`, `vintage-server migrate`, `vintage-server all` (migrate, then web and worker as children: `Processes.supervise`) (`src/server.cr` and `src/worker.cr` start the first two in development) |
| `src/join.cr` | `Vintage::Join`: with `JOOBQUI_URL` and `JOOBQUI_JOIN_TOKEN`, `worker` and `all` take the Redis connection and job payload keys from a JoobQUI server before anything else loads (`src/main.cr`), and end when it changes them or refuses the token (`Processes.follow_join`). Standard library only |
| `src/cli.cr`, `src/cli/` | The `vintage` command-line client: `Cli.run` (commands and options), `Http` (the one place it talks to a server), `Render` (text output), `Workdir` (what the Git directory says) |
| `render.yaml` | The Render Blueprint, on free plans: one web service running `vintage-server all` (web and worker in one container, sharing the mirrors, which no disk keeps) from the image CI published, and Key Value; PostgreSQL comes from another provider (`docs/how-to/install/deploy-on-render.md`) |
| `deploy/render-joobqui.yaml` | A second, optional Render Blueprint: the JoobQUI console on the same Redis, free too, with a database of its own from another provider (`docs/how-to/operate/watch-the-jobs.md`) |
| `Dockerfile`, `deploy/` | The image and the Compose bundle (`compose.yml`, `init-env.sh`, `.env.example`); CI boots it and, on `main`, publishes it as `ghcr.io/azutoolkit/vintage:sha-<commit>`, which `Dockerfile.render` deploys on Render without compiling. `deploy/trust-certs.sh` adds the certificates in `deploy/certs/` (git-ignored) to what the image trusts, in the stages `toolchain` and `system` |
| `src/endpoints/<plural>/<action>_endpoint.cr` | One route each: `Vintage::Posts::CreateEndpoint` |
| `src/requests/` | Input contracts: `Azu::Request` structs with `validate` |
| `src/pages/` and `public/templates/` | Response pages and their Jinja templates |
| `src/services/` | Business logic the endpoints call |
| `src/models/` | CQL models (`CQL::ActiveRecord::Model`) |
| `src/db/schema.cr`, `src/db/migrations/` | Table declarations and timestamped migrations |
| `src/db/seed.cr`, `src/db/seeds/` | Seed data |
| `src/jobs/`, `src/channels/` | Background jobs (JoobQ) and WebSocket channels |
| `src/services/git/`, `src/services/diff/`, `src/services/hosts/` | Git mirrors and commands, the diff parser, where repositories come from (GitHub App or local directories) |
| `src/services/semantic/` | The classifier: tags per hunk and a risk per file and revision (`Semantic::VERSION` changes when its answers do) |
| `src/services/policy/` | The policy file (`Document`, strict), the engine (`Engine`), who has approved (`Status`), wording (`Describe`) |
| `src/services/reviews/`, `src/services/revisions/` | Opening and reading reviews (`DiffHtml` draws the diff, `Syntax` colours its code, `Inline` finds what changed inside a line; `Since` and `Timeline` say what a viewer missed and what happened); deriving, classifying and judging a revision |
| `src/services/threads/`, `src/services/agents/` | Threads on a review (`Open`, `Reanchor`, `Board`); agents: `Registry` (names, tokens, repositories), `Operations` (everything a connected agent can do), `Tasks` and `Waiting` (the work handed to one), `Quiet` (work an agent went silent on) and `Watch` (the `agent-task` run that asks it) |
| `src/endpoints/api/`, `src/services/mcp/` | The JSON API under `/api/v1`, whose endpoints are also the MCP tools (`mcp_tool`), and `Mcp.handler` with the instructions an agent gets at `/mcp`; the endpoints call `Agents::Operations` |
| `src/services/landing/` | Landing: `Queue` (who asked, who is in line), `Orchestrator` (batches, the tested commit, the compare-and-swap), `Checks` and `Feed`, `Standing` and `Panel` (what a review page says), `Board` and `Health` (the landing pages), `Revert`, `Bisect` (finds the commit a failing default branch started with and opens its revert) |
| `src/services/conflicts/` | Whether open reviews still merge into their target branch: `Detect` (run when a revision is read and when a branch moves), `Conflicts.of` (the conflict of a revision, for a page); `Reading` (the conflicts page: `Merged` takes a file apart into `Region`s, `Evidence` says who wrote the target branch's side); `Draft`, `Answer` and `Rules` (what a person decided, and what is filled in for them), `Resolution` (the files that makes), `Commit` (pushes it to the review's branch); `Suggest` (what a model proposes) |
| `src/services/pull_requests/` | Reviews and GitHub pull requests in step: `Publish` (review to pull request, the `vintage/review` status), `Adopt` (pull request to review), `Body` (the block Vintage owns); `Reviews::Close` ends a review without landing it |
| `src/services/github/` | The GitHub seam: `Api` (abstract; `HttpApi` is the real one), `Manifest` (the app Vintage asks for, `reachable?`), `Credentials`, `Poll` (what a webhook would have told, asked for by the worker; safe to repeat) |
| `src/middleware/agent_gate.cr` | `AgentGate`: the bearer-token check in front of `/mcp` and `/api/v1`, built on Azu's `Azu::Handler::AgentGate` (`AgentGate.build`); `Agents::Principal` is an `Azu::Auth::Agent` and `Agents::Token` an `Azu::Auth::AgentToken` with the `vtg_` prefix |
| `src/middleware/request_log.cr` | `RequestLog`: the line per request, without its query string (it can hold an OAuth `code` or a token); mounted in place of Azu's `Logger` |
| `src/services/proofs/` | Proof-carrying changes: `Proofs` (a review's declaration, starting a revision's proof), `Build` (the commits, `Mirror#overlay`), `Step` (deciding from the checks), `Words`, `Run` (the `proof` run on azu/runs that builds one) |
| `src/services/insights/` | The Insights page: `Insights.for` loads the rows, `Report.build` computes (no database); reasons come from `Landing::Failure`, which also writes the orchestrator's failure sentences. `ci.cr` is its Continuous integration part, from `check_runs`: every finished attempt, kept by the webhook and the poller through `CheckRuns.keep` and read by nothing that decides a landing (`checks` holds only the latest word). `CiChart` (`src/pages/insights/`) places the marks of its charts, plain SVG |
| `src/services/invariants/` | The model check: `Check` (one revision read against `INVARIANTS.md`), `Config` (provider, model, sealed key), `Prompt`, `Client` with the `Anthropic` and `ChatCompletions` requests. A check remembers what the review said when it was sent (`described`); a revision whose review says something else afterwards is read again (`Invariants.redescribed`) |
| `src/services/notify/` | Notifications: `Notify` (the events), `Recipients`, `Lines` (the wording), `Slack` (the sealed channel address and the post) |
| `src/services/dashboard_sessions.cr` | `DashboardSessions`: writes down who looks at a deployed Vintage through azu's remote dashboard (`azu/dev/remote`, off unless `REMOTE_DASHBOARD_PEOPLE` lists somebody), before it opens, and each change they make in edit mode (`REMOTE_DASHBOARD_EDIT`), before it is made |
| `src/tasks/production.cr` | The tasks that may run in production from that dashboard (`remote: true`): each does only what the worker does anyway, and is safe to repeat |
| `src/initializers/features.cr` | The feature flags, kept in `settings` (`FlagStore`). `landing` off holds every landing queue (`Landing::Hold`) |
| `src/services/live.cr` | "Something changed" for open pages: `Live.review(review, kind)`, sent through `Azu::PubSub` (Redis outside the specs) |
| `data/` | Mirrors and local demo repositories (git-ignored) |
| `docs/screenshots/` | The README's screenshots and `capture.mjs`, which retakes them from the demo seed (demo data only: never a token or a real organization) |
| `spec/` | Specs, mirroring `src/` |
| `sim/` | The landing simulation (`sim/landing_sim.cr`, Azu Sim): actors in `sim/support/actors.cr`, the rules it checks after every step in `sim/support/rules.cr` (`docs/contributing/simulate-landing.md`) |
| `docs/` | The documentation: one page per file, listed in `docs/SUMMARY.md` (tutorials, how-to guides, reference, explanation); screenshots in `docs/assets/` are taken from the running app |
| `public/assets/logo/`, `public/templates/partials/_mark.jinja` | The logo (mark, single-colour glyph, lockups) and the inline mark the layouts draw |

## Rules the code follows

- An endpoint is `Azu::Endpoint(Request, Response)` with exactly one response type. An action that writes
  answers with a redirect and status 303 (`Azu::Response::Empty`); an action that renders returns its page.
  Never a union of response types.
- Input goes through a request struct and its `validate` rules before a service sees it.
- Names follow `Vintage::<Plural>::<Action><Layer>` and the file path follows the name.
- Templates autoescape. Use `| safe` only on HTML this application built itself (the CSRF tag, the diff from
  `Reviews::DiffHtml`, which escapes every line, and `Vintage::Markdown.html`), never on a value that came from a
  user. Every form carries the CSRF field.
- Text a person or an agent wrote that is drawn as rich text (a review's intent and why, a comment, a pending
  comment) goes through `Vintage::Markdown.html` and is wrapped in `class="md"`: raw HTML in it is shown as
  text, a link goes only to `http(s)` or `mailto`, an image is a link. Nothing else turns authored text into HTML.
- In a template only `false`, `0`, `nil` and undefined are false: an empty list or string is true, so test
  `list | length > 0` and `text != ""`. Do not name a loop variable `t`: it hides the `t()` translation helper.
- Git runs only through `Vintage::Git::Command` (argument arrays, a clean environment, a timeout and an output cap)
  and reads only from a mirror (`Vintage::Git::Mirror`), never from the GitHub API. A branch name or commit id from
  outside passes `Git.branch?` / `Git.sha?` before it reaches Git.
  CI and the image run a newer Git (Ubuntu 26.04's) than many machines: `VINTAGE_GIT` runs the specs with another one, and
  a change to a Git command is tried on both, or on CI by hand (`workflow_dispatch`), before it lands.
  Every command carries `Command::BOUNDS` (memory, one thread, no repack of Git's own): a container of 512 MB holds the
  web process, the worker and whatever Git they start. Only `Git::Maintenance` (the worker, hourly) repacks a mirror,
  through `Mirror#maintain`. `core.bigFileThreshold` belongs to fetching and repacking only: elsewhere it hides diffs.
- Everything below `/:org` goes through `Tenancy`: the organization policy first, then `Repositories::Access` for
  the repository. A page that shows a review uses `review!`, which answers 404 to anyone who may not read it.
- A job queue runs as many jobs at once as it has `workers` (`src/initializers/joobq.cr`; `worker_batch_size` stays 1).
- An advisory lock is taken only on the connection `AdvisoryLocks.connection` yields, never on one from
  `VintageDB.exec_query`, and given back with `Landing::Orchestrator.unlock`, which closes a connection that refuses.
  Whoever holds one keeps that connection while the work asks the pool for others (`landing`, `pulls`, the poll). It lets
  at most half of the pool hold locks, so the holders cannot end up waiting for each other, also when someone gives a
  queue more workers in JoobQUI.
- What a revision needs is decided by `Policy::Engine` from the organization's policy and the repository's
  `.vintage/policy.yml` **at the base commit**, and stored on the revision (`Revisions::Judge`). A repository rule may
  add a team or raise a count, never loosen. Whether someone may approve is `Reviews::Approve.refusal`, asked by every
  endpoint that writes an approval; an approval belongs to one revision. A revision is a revert (for the policy's
  `reverts`) only when its head is the review's `revert_commit`, which `Landing::Revert` alone sets; never by a
  branch name.
- Which files a viewer sees is `Repositories::Visibility` (the organization policy's `visibility`), and nothing
  else decides it: a page, a tool or a message that shows a path, a diff line, a thread or a sentence naming files
  asks it (`visible?`, `sees?`, `scrub`), with `.on(review)` so an author sees their own change. A channel gets
  `Visibility.nobody`. `Reviews::Approve.refusal` takes the viewer's visibility: approving takes seeing every file.
- A new tag goes into `Semantic::Tag::ALL`, its label, the engine's `because` wording and `Policy::Describe::WORDS`.
  When the classifier or the engine would answer differently for the same input, raise its `VERSION`.
- Telling a person goes through `Vintage::Notify` only: one method per event (`approval_needed`, `comment`,
  `did_not_land`, `agent_stuck`, `approved`, `landed`, `red`), called once where the event happens. It decides
  who is told (never the actor, never someone who cannot read the repository), stores one row per person and
  event (`notifications`, unique on person and key) and posts to the organization's Slack channel. A call site
  never names a channel. A new event gets a method, a line in `Notify::Lines`, a label on the For you page and a
  row in `docs/how-to/review/get-notified.md`.
- Whatever changes what a review page or the inbox shows ends with `Live.review(review, kind)`. The message carries
  the kind only, never content. A part of a page that should follow such changes is marked `data-live="<name>"`
  (the name must exist on every render of the page); `vintage.js` swaps it.
- An agent reaches Vintage only through `AgentGate` (`/mcp`, `/api/v1`): a token, never a cookie. What it may do
  is one method of `Agents::Operations`, called by one endpoint under `/api/v1`; a refusal is
  `Agents::Refused` (said to the agent) or `Agents::Missing` (not the agent's to see). An agent reads reviews of
  the repositories it was given and changes only reviews it opened. A new tool is an endpoint under `/api/v1` that
  declares `mcp_tool` (name `vintage_...`, title, description, hints; `arguments:` for a name the agent writes
  differently), with `@[Azu::Doc]` on every field of its request contract; `Azu::MCP::Handler` (`Mcp.handler`)
  serves it at `/mcp`. It also goes into `docs/reference/mcp-tools.md`, `docs/reference/http-api.md` and
  `docs/how-to/agents/connect-an-agent.md`.
- The default branch moves only in `Landing::Orchestrator`, under the repository's advisory lock, never while `Landing::Hold.on?`, by
  `Git::Mirror#push` with the expected old commit, and only to a commit whose checks passed (or at once where the
  repository's `ci_mode` is `none`). A branch Vintage pushes is named `vintage/...` (`Mirror#publish`), but for
  one case: `Conflicts::Commit` adds a merge to a review's own branch (`Mirror#advance`: only if the branch is still where
  the person saw it, never a force push). When the host
  will not have a landing commit (`Git::Refused`), the change leaves the queue with the reason; any other `Git::Error`
  of a push blames no change and is tried again. What Git said (`Error#detail`, `#logged`) has its credentials taken
  out in `Git::Command.detail`, the only place that reads it. The model
  for the table `landings` is `LandingEntry`: `Vintage::Landing` is the module. Why a landing stopped is written by `Landing::Failure`
  (a new reason gets a builder, a `kind` and a label in `Insights::Words`). Whatever changes a queue, a check or
  a default branch ends with `Live.landing(repository)` (`Landing::Feed.add` does it).
- Which checks a landing waits for is `Repository#required_check_names`, and nothing else decides it: the names an owner
  typed (`required_checks`), else the ones GitHub requires (`github_checks`, written only by `Organizations::Sync`, never
  with `vintage/review` in it, which itself waits for the landing), else every check that reports.
- Whether a review still merges is found only by `Conflicts::Detect` and kept in `review_conflicts`, one row per review
  (`Conflicts.of` ignores a row about an older revision). It informs: a landing merges for itself, and an agent gets a
  `conflict` task only when a landing stopped, so its tries are not spent on every move of the branch.
- What a person decides about conflicts is kept in `conflict_resolutions`, only by `Conflicts::Draft` and `Conflicts::Commit`:
  a draft while `commit_sha` is empty, which nobody else sees, then the record of that commit. A form's keys name regions
  of `Reading` and its texts only ever replace a region; the rest of the file comes from Git. `Commit` writes the record
  before it pushes, since the webhook may come first. Whoever wrote lines (`typed`, decided by `Answer.from` on the texts)
  cannot approve that review (`Reviews::Approve.refusal`), and trust does not cover it (`Agents::Trust`). A rule
  (`Conflicts::Rules`) fills in the form and never decides.
- The contents of a conflict are worked out from Git when they are asked for (`Conflicts::Reading`); only lines a person
  wrote are stored. They
  are taken from `Mirror#merge_texts` with a marker longer than any run in the file, never from a file with ordinary
  conflict markers, and drawn by `Reviews::DiffHtml.version`.
- A failing default branch is searched only by `Landing::Bisect` (`consider` from `Health.noticed`, `step` from the
  poller and the check webhook). It pushes commits unchanged as `vintage/landing/bisect-<id>-<commit>` and removes
  them, runs once per failing commit, and opens the culprit's revert through `Revert#open_found`: it never moves a
  branch itself.
- Work an agent holds without a word is taken back only by `Agents::Quiet` (`check`, asked by the `agent-task` run
  of each claim, `Agents::Watch`): once back to the queue, a second time failed with `Quiet::REASON` and
  `Notify.agent_stuck`. A batch is held, watched and taken back together. Durable work of several steps is a run
  on azu/runs (`Runs.define`, started with an id of its own so a repeat does nothing), not a JoobQ job; the specs
  run none (`Background.inline?`), except those that start a runs worker against Redis in a namespace of their own.
- A proof is decided only by `Proofs::Step` (`Step.finish`, a conditional update on a live proof), from what CI
  said about its commits. Its commits are pushed only as `vintage/landing/proof-<review>-<revision>-with|without`
  (they run on CI's landing pattern) and unpublished once it is decided. A revision has at most one proof; starting
  one stops the review's earlier live ones. A failed proof hands the agent a task of kind `proof`, counted apart
  from the landing repairs (`AgentTask::LANDING_REPAIRS`).
- Trust is decided only by `Agents::Trust` (`applies?`, from the stored `Requirements#trust`, the proof and the
  agent's record), and strikes are written only by `Trust.strike`/`withdraw`, each telling the supervisor. Trust
  never relaxes a team, a change of high risk, a person's review or a repository rule; `trust` in a repository's
  policy file is refused. A new kind of strike gets a constant in `AgentStrike`, a sentence in `Notify::Lines`
  and words on the agent page.
- GitHub is written to only through `Vintage::GitHub::Api` (the fake in `spec/support/fake_github.cr` implements every
  method), and a pull request only by `PullRequests::Publish`, for a repository whose `pull_requests` switch is on.
  It is triggered by `Live.review` (kinds in `PullRequests::KINDS`), is safe to repeat (it compares a digest of what
  the pull request should say) and announces itself with the kind `pull`, which never triggers it again. Of the updates
  that come during a write one waits and the others are dropped, so the one that waits gives back its lock (`WAITING`)
  before it reads the review, never after. `Adopt`
  never takes a pull request the app opened, one from a fork, or one from a `vintage/` branch. A review ends
  through `Reviews::Close` (closed, reopened, merged elsewhere), never by setting its status.
- A page endpoint includes `Authentication` (or `Tenancy`) and asks for the CSRF field with `csrf_tag` before it
  renders. Azu keeps the token the visitor already holds, so the forms of a page that is already open (after a live
  refresh, or in another tab) are not refused.
- A token is shown once (the flash `agent_token`) and stored as a digest. Never log one or put one in a spec.
- The model for a thread is `ReviewThread` (table `threads`): `Thread` is Crystal's own class. A thread is opened
  through `Threads::Open`, which checks that the line is in the revision's diff.
- A comment a person has not sent yet is a `DraftComment`, read only through `Threads::Drafts` (always by its
  author): no page, tool, notification or mirror shows one. `Threads::Batch` sends a person's drafts together
  (one `ReviewBatch`, threads and tasks sharing its `batch_id`), tells people once (`Notify.batch`) and wakes the
  agent once; `Agents::Tasks.claim` hands a batch's tasks over together. A comment is deleted only by
  `Threads::Delete` (its text is erased; `Threads::Delete.may?` says who may), and unfinished work is taken back
  only by `Agents::Tasks.withdraw`; whatever ends a review calls `Agents::Tasks.retire`, which withdraws all of it.
  The words for where an agent stands with queued work are `Agents::Tasks.waiting`.
- A diff is drawn only by `Reviews::DiffHtml`: `split:` sets old beside new, and every line keeps the id the
  unified view gives it (`<anchor>-L<old>`, `<anchor>-R<new>`), which threads, pending comments and the page script
  rely on. A person's layout is `users.diff_view`, written only by `Reviews::Reading.view`. Blame is
  `Reviews::Blame.of`: one file, at the revision's base commit, for the lines its hunks cover
  (`Git::Mirror#blame`), asked only for a file in `Workspace#files` (what the viewer's visibility shows).
- Code is searched only by `Search::Code.run` (`Git::Mirror#grep`, the one command whose path is a glob, checked by
  `Mirror.glob?`). The caller hands it repositories it has already checked (`Access#readable` for a person,
  `Agents::Registry.repositories` for an agent) and the viewer's `Repositories::Visibility`; a hidden file is left
  out and never counted. A query is text unless the caller asks for a regular expression.
- A model is asked only by `Invariants::Check` and `Conflicts::Suggest`, both with `Invariants.ask`, through `Invariants::Client` (the specs install
  `ModelRecorder`; nothing else opens a connection to a provider), for a repository whose `model_check` an owner
  switched on, with the organization's own key (`Invariants::Config`, sealed; never logged, shown or put in an
  error). It gets `INVARIANTS.md` at the base commit and the patch of the files `Visibility.nobody` sees, whole
  or not at all. Its answer is untrusted text (`Invariants.reading` bounds it and drops what names a file that
  was not sent) and decides nothing: no approval, trust, policy or landing reads an `InvariantCheck`. A provider
  is a row of `Invariants::Providers` with a fixed host; an address is never typed. Claude's request follows
  `Invariants::Anthropic` (no sampling settings, `stop_reason` read before the content).
- `Conflicts::Suggest` runs only when a person with write access asked, once for a pair of commits (`conflict_suggestions`).
  It sends what `Visibility.nobody` sees of the conflicts, never the rest of a file. A proposal is dropped, never cut, when it
  cannot be used as it is; the page never preselects one, and taking it is an edit like any other (`Answer.from`), so the
  rule on typed lines covers it. Agents get the conflicts (`Operations#conflicts`), never a proposal, and never commit one.
- The `vintage` command (`src/cli/`) requires the standard library and `src/version.cr` only: never Azu, a model
  or a service. A command is one existing route of `/api/v1` and sends what the user gave, nothing derived; a
  new route gets its command, a row in `docs/reference/cli.md` and a line in `spec/cli/cli_spec.cr`. The token
  comes from `VINTAGE_TOKEN` alone: never an option, a file or any output. There is no switch that turns
  certificate checks off.
- The join token (`JOOBQUI_JOIN_TOKEN`) is read by `Vintage::Join.from_env` alone, which removes it from the
  environment; it reaches the JoobQUI server in an Authorization header and nowhere else. It is never a `value`
  in a Blueprint, never logged, and a spec uses a made-up one. Of a bundle, only the names in `Join::TAKEN` are applied.
- The remote dashboard stays on loopback, and its people come from the environment, never from the code. `DashboardSessions.record`
  raises when it cannot write: a rescue there would let somebody look, or change something, without a record. A new task gets
  `remote: true` only when it decides nothing about who may do what, prints no secret and is safe to repeat.
- Secrets are read with `Azu::Env.secret("NAME")`. The value lives in `.env` (git-ignored); the name is listed
  in `.env.example`. Never write a secret into source, a template, a spec or a log line, and never commit `.env`.
- A schema change is a new migration (`azu generate migration ...`) with a reversible `change` method; `azu db:migrate`
  regenerates `src/db/schema.cr` from the database, so do not edit that file by hand. Do not edit a migration that
  has been applied.
- SQL values are bound as parameters through CQL; never interpolate input into SQL.

## User interface

- Styles are hand-written in `public/assets/vintage.css` from the tokens at its top; there is no Node build and no
  CSS framework. Add a class there instead of a `style` attribute (a strict Content-Security-Policy is planned).
- One typeface (Inter); mono only for code, paths and SHAs. Colour only for risk, agent identity, what reaches
  outside the diff (`--reach`), diff and passed/failed, always with a text label beside it; inside a diff, three
  quiet hues colour the code itself (`Reviews::Syntax`).
- A page must render completely without JavaScript. `public/assets/vintage.js` adds the palette and shortcuts:
  `data-command="Label"` puts a link or button in the palette, `data-key="g i"` gives it a shortcut,
  `data-row` makes an element a `j`/`k` stop.
- Signed-in pages extend `app_layout.jinja`; single-card pages extend `blank_layout.jinja`.
- A review page has three parts (`Reviews::ShowRequest#place`, `?tab=`): Overview, Diff and Activity. All three are in every
  response, so that every `data-live` name exists and a link to an anchor in any of them works; the style sheet shows
  the one in front, or without JavaScript the one that holds the `:target`. Never render a part only when it is asked for.
- The strip under the title (`Reviews::Journey`) says where the change stands and links to the one thing to do next; it
  never does it. A review page has one place to approve, the approval card on Overview; the bar at the bottom stands
  in for it on Diff and on a phone. When the intent check found something (`Reviews::Approve.flagged?`) the approval
  takes an acknowledgement, which `Approvals::CreateEndpoint` checks and the bar only links to, and asking to land is
  held until the revision has its approvals (`Landing::Queue.held`). A claim is never drawn as verified: a pill says
  where it points, `Reviews::DiffHtml` says it above the line it names, and `Reviews::Peek` shows the lines it names
  outside the diff. `Reviews::Posture` words what to check. The folded line of settled checks names only checks that ran.
- A row of the inbox says one thing, its pill (`Inbox::Pills`), and the views count what the pills say (`Inbox::Views::Sorted`).
- A "Viewed" mark lives in the reader's browser under `Reviews::Viewed.digest`, never in the database: nobody else is told
  what someone has read.

## Before you say it is done

```bash
crystal tool format --check src spec sim
azu test
shards build
```

All three must pass. If a command fails, report its output; do not skip or delete the failing spec.
On Ubuntu 26.04 (binutils 2.46) link with lld, as CI and the image do: `apt-get install lld` and
`export CC="cc -fuse-ld=lld"`. Its `ld` turns the `@` in Crystal's symbol names into symbol versions, and a binary with
more than 32767 of them dies at start with "undefined symbol: environ" (`-Wl,--no-export-dynamic` does not avoid it).
If a binary built in `crystallang/crystal` without lld does that, this is the cause.

A change to landing (`src/services/landing/`, the queue, checks, the mirror's push) also runs the simulation:

```bash
crystal build sim/landing_sim.cr -Dazu_sim -o bin/landing_sim && bin/landing_sim --seeds 20 --chaos
```

A failing seed is fixed in Vintage with a spec that fails without the fix, never by loosening a rule in `sim/support/rules.cr`.

The specs need PostgreSQL and Redis running. `spec/support/web.cr` has one test client for the whole run:
`Web.signed_in_as(user)` signs that same client in as someone else, so call it again to act as an earlier person.
