# Vintage

Intent-first code review and landing for teams that ship with coding agents. Vintage sits over Git and GitHub:
it shows what a change is meant to do before the diff, orders the diff by risk, lets a reviewer hand an
instruction to the agent that wrote the change, and lands approved work through a queue that keeps `main` green.

Vintage is an [Azu](https://azutoolkit.org) application written in Crystal, on PostgreSQL (CQL) and Redis (JoobQ,
live updates).

> **Status:** under construction. What works today: the application shell, the design system, sign-in pages and
> local accounts for development. Organizations, reviews, agents and landing are being built in that order.

## Getting Started

These instructions will get a copy of this project running on your machine for development and testing purposes.

## Prerequisites

This project requires [Crystal](https://crystal-lang.org/) ([installation guide](https://crystal-lang.org/docs/installation/)).

## Development

To start your Azu server:

1. Install dependencies with `shards install`
2. Start PostgreSQL and Redis and check `DATABASE_URL` in `.env.development`
3. Create and migrate your database with `azu db:setup`
4. Start the development server with `azu serve`

Now you can visit http://localhost:4000/ from your browser.

In development the server listens on `127.0.0.1` only (azu's default; `.env` does not set `HOST`). To reach it from
another machine or from inside a container, set `HOST=0.0.0.0` in the environment (a real environment variable wins
over `.env`); other environments listen on `0.0.0.0` by default.

## Configuration

- **Database**: `DATABASE_URL` in `.env.development` and `.env.test`; `src/initializers/cql_config.cr` connects with it
- **Server**: Adjust server settings in `src/server.cr`
- **Environment**: Use environment variables for configuration

## Database

This project uses [CQL](https://github.com/azutoolkit/cql) as the ORM. Database operations:

```bash
azu db:setup     # Create the database and run the migrations
azu db:migrate   # Run migrations
azu db:seed      # Seed with data
azu db:reset     # Reset database
```

## Tests

To run the test suite:

```bash
crystal spec
```

## Docker

The `Dockerfile` builds a release binary and runs it as a non-root user in production mode
(`CRYSTAL_ENV=production`), listening on `HOST` (`0.0.0.0` in the image) and `PORT` (4000). To run the app
in development inside a container, pass `-e HOST=0.0.0.0` (azu's development default `127.0.0.1` is unreachable from the host). The secrets are not in the image: pass them in.

```bash
docker build -t vintage .
docker run -p 4000:4000 -e CSRF_SECRET=$(openssl rand -hex 32) -e SESSION_SECRET=$(openssl rand -hex 32) vintage
```

Without `CSRF_SECRET` the container exits with `CSRF_SECRET is not set`. `SESSION_SECRET` is only needed once you
generate authentication (`azu generate auth`).
Point `DATABASE_URL` at your database server (`-e DATABASE_URL=...`).

## License

This project is licensed under the MIT License - see the [LICENSE](LICENSE) file for details.

## Links

- [Azu Framework](https://azutoolkit.org)
- [Crystal Language](https://crystal-lang.org)
- [CQL ORM](https://github.com/azutoolkit/cql)

## User interface

The interface is hand-written: `public/assets/vintage.css` (design tokens as CSS custom properties, light and dark)
and `public/assets/vintage.js` (theme switch, command palette, keyboard shortcuts). There is no Node build step and
no CSS framework. Inter and JetBrains Mono are served from `public/assets/fonts/` under the SIL Open Font License.

- `public/templates/base_layout.jinja` is the document; `app_layout.jinja` adds the top bar for signed-in pages and
  `blank_layout.jinja` centers a single card (sign-in, setup).
- Colour carries meaning only: risk, agent identity, diff additions and removals, passed and failed.
- Every page renders completely without JavaScript; the script only adds conveniences.
- Shortcuts: `Ctrl K` (or `⌘ K`) opens the command palette, `?` lists the rest.

## Sign-in

People sign in with GitHub. Email-and-password accounts exist for development and the specs only: in production
and staging the password routes answer 404 (`Vintage.local_accounts?`).
