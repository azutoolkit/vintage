---
description: Run Vintage from source, with the demo data, and the checks a change has to pass.
---

# Development setup

## What you need

[Crystal](https://crystal-lang.org/install/) 1.22.1 or newer, Git, PostgreSQL and Redis, and the
[Azu CLI](https://github.com/azutoolkit/azu_cli) (`azu`).

## Run it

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

- `azu dev` serves `http://localhost:4000/` and rebuilds on change; the worker is a second process. In
  development the server listens on `127.0.0.1` only; set `HOST=0.0.0.0` to reach it from elsewhere.
- `DATABASE_URL` is in `.env.development` and `.env.test`; `.env` (git-ignored) holds your secrets, and
  `.env.example` lists every variable. [Configuration](../reference/configuration.md) explains them.

## The demo data

`azu db:seed` adds two demo organizations, repositories written to `data/local`, reviews in every state
(threads, agents, a landing queue) and the account `dev@vintage.test`. Its password is printed once; set
`SEED_PASSWORD` to choose it.

Nothing in the seed talks to GitHub. The demo agents' tokens are thrown away: give one a new token under
Settings, Agents to connect it.

## Working without GitHub

With `VINTAGE_LOCAL_REPOSITORIES` set (`.env.development` sets `data/local`), repositories are bare Git
repositories at `<directory>/<owner>/<name>.git` and every member may write. This is for development, the specs
and the demo seed; production and staging ignore the variable. Remove the line to develop against a real
GitHub App.

Email-and-password accounts exist in development and the specs for the same reason. A local account belongs to
no organization; the seed's account is given its memberships directly.

## Before a change is done

```bash
crystal tool format --check src spec
```

```bash
crystal spec
```

```bash
shards build
```

All three must pass. The specs need PostgreSQL and Redis; migrate the test database once with
`azu db:migrate --env test`. `.github/workflows/ci.yml` runs the same three; beside them it
[simulates landing](simulate-landing.md), and builds the image and boots the Docker bundle.

CI runs what a change can break: nothing for a change to the docs, no simulation for one that only touches pages or specs. Code
that passed on its landing branch is not tested again on `main` (`scripts/ci_tested_tree.sh`), which publishes the image that
was tested there. A new job goes into the `needed` list of the `changes` job and into the `needs` of `ci-passed`.

## Schema changes

A schema change is a new migration (`azu generate migration ...`, then `azu db:migrate`, which also rewrites
`src/db/schema.cr`). Do not edit that file by hand, and do not edit a migration that has been applied.

## The interface

The interface is hand-written: `public/assets/vintage.css` (design tokens as CSS custom properties, light and
dark) and `public/assets/vintage.js` (theme switch, command palette, keyboard shortcuts). There is no Node build
step and no CSS framework. Inter and JetBrains Mono are served from `public/assets/fonts/` under the SIL Open
Font License.

- `public/templates/base_layout.jinja` is the document; `app_layout.jinja` adds the top bar for signed-in pages
  and `blank_layout.jinja` centers a single card (sign-in, setup).
- Colour carries meaning only: risk, agent identity, diff additions and removals, passed and failed.
- Every page renders completely without JavaScript; the script only adds conveniences.
- Add a class to the stylesheet instead of a `style` attribute.
- The logo is in `public/assets/logo/`: the mark, the single-colour glyph and the lockups. The header draws it
  from `public/templates/partials/_mark.jinja`.

## The rules the code follows

`AGENTS.md` at the root of the repository is the rule book, for people and for coding agents: where things are,
the conventions every endpoint, service and template follows, and what must hold before a change is called
done. Read it before your first change.

## The documentation

The pages you are reading are in `docs/`, one Markdown file each, listed in `docs/SUMMARY.md`. A new page goes
into that list. A page cites only commands, settings, tool names and screens that exist in the code, and never
a secret's value.

## See also

- [Architecture](../explanation/architecture.md)
- [Commands](../reference/commands.md)
