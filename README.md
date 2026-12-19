# Vintage

[![Azu Framework](https://img.shields.io/badge/using-azu_framework-blue.svg)](https://azutoolkit.org)

This is a web application built using [Azu](https://azutoolkit.org), a fast, simple, and productive web framework for Crystal.

## Getting Started

These instructions will get a copy of this project running on your machine for development and testing purposes.

## Prerequisites

This project requires [Crystal](https://crystal-lang.org/) ([installation guide](https://crystal-lang.org/docs/installation/)).

## Development

To start your Azu server:

1. Install dependencies with `shards install`
2. Start your postgresql server and check `DATABASE_URL` in `.env.development`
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

## Contributing

1. Fork it ( https://github.com/noreply/vintage/fork )
2. Create your feature branch ( `git checkout -b my-new-feature` )
3. Commit your changes ( `git commit -am 'Add some feature'` )
4. Push to the branch ( `git push origin my-new-feature` )
5. Create a new Pull Request

## License

This project is licensed under the MIT License - see the [LICENSE](LICENSE) file for details.

## Contributors

- [noreply](https://github.com/noreply) Vintage - creator, maintainer

## Links

- [Azu Framework](https://azutoolkit.org)
- [Crystal Language](https://crystal-lang.org)
- [CQL ORM](https://github.com/azutoolkit/cql)

## UI and navigation

Pages use **daisyUI 5 + Tailwind CSS 4**, with light/dark themes, a desktop sidebar and a mobile menu. The CSS is already compiled and served locally; Node and a CDN are not needed to run your app.

- Edit pages in `public/templates/` and reusable layout in `public/templates/app_layout.jinja`.
- Edit theme colors in `frontend/app.css`. Use daisyUI classes (`btn btn-primary`, `card`, `input`, `avatar`) directly in templates.
- To customize styles, install Node.js 20+ and run `npm ci`, then `npm run watch:css` alongside `azu dev`. Run `npm run build:css` before committing/deploying and include `public/assets/app.css`.
- `frontend/generator-classes.txt` keeps future scaffold/auth components available when CSS is rebuilt before those pages exist. Keep this file if you will continue generating pages.
- Navigation lives in `public/templates/helpers/_sections.jinja`. Scaffold generators and web `endpoint ... index` generators append links automatically. Authentication adds Account. Both desktop and mobile menus use this partial.
- Change labels/order or add your own links freely; keep `{# azu:sections:end #}` for future registration. Repeated generation preserves existing links and labels. API endpoints, writes and routes needing an `:id` do not get links. A standalone endpoint still needs its request/page/model dependencies.
- Delete buttons show a confirmation dialog when JavaScript is available. Forms, navigation, and theme defaults work without JavaScript.

The legacy `layout.jinja` delegates its `page_body` block to the same daisyUI shell. No Bootstrap runtime is loaded.

## Live components and CRUD

```sh
azu generate spark Counter count:int32 --page
azu generate scaffold Product name:string price_cents:int32 active:bool --spark
azu db:setup
```

Visit `/counters/live` and `/products`. Spark generators install the local client, register navigation, and add a development `SPARK_SECRET` to `.env`. Preserve that secret across restarts; supply a stable secret from your secret manager in production and enable WebSocket upgrades on `/spark`. The generated CSS sources include `src/components`.

Live CRUD supports required scalar fields and shares validation/persistence services with its HTTP form fallbacks. PubSub updates reach tabs in the same process by default; configure Redis PubSub for multiple instances. Generated CRUD is public: add authorization and tenant scoping in both HTTP and live paths before handling private data.
