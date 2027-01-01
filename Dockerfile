# The compiler: the same packages the CI job installs. CI builds this stage and `system` with certificates of its own.
FROM crystallang/crystal:1.22.1 AS toolchain
# Certificates in deploy/certs become trusted (a network that re-signs HTTPS); none there changes nothing.
RUN --mount=type=bind,source=deploy,target=/trust sh /trust/trust-certs.sh /trust/certs
RUN apt-get update \
 && apt-get install -y --no-install-recommends libreadline-dev libevent-dev libssl-dev libxml2-dev libyaml-dev libgmp-dev lld \
 && rm -rf /var/lib/apt/lists/*
# Link with lld. Crystal's symbol names hold `@`, which binutils 2.46's ld (Ubuntu 26.04) reads as symbol versions:
# past 32767 of them the binary dies at start ("undefined symbol: environ, version ..."). lld does not.
ENV CC="cc -fuse-ld=lld"

# One release build.
FROM toolchain AS build
WORKDIR /app
COPY shard.yml shard.lock* ./
RUN shards install --production
COPY . .
RUN mkdir -p bin && crystal build --release --no-debug src/main.cr -o bin/vintage-server \
 && crystal build --release --no-debug src/cli.cr -o bin/vintage

# The system the server runs on: the shared libraries the binary links against, and Git (every mirror operation runs it).
FROM ubuntu:26.04 AS system
RUN apt-get update \
 && apt-get install -y --no-install-recommends ca-certificates curl git tzdata libssl3t64 libyaml-0-2 libevent-2.1-7t64 libpcre2-8-0 libgc1 libxml2-16 libgmp10 zlib1g \
 && rm -rf /var/lib/apt/lists/* \
 && useradd --system --uid 10001 --home-dir /app --shell /bin/bash app \
 && mkdir -p /data/mirrors \
 && chown -R app /data
# For a host that brings an SSH server of its own to the container, as Render does; the image has none. Such a server lets
# in only an account that has a shell, is not locked (`*` is "no password", which no password matches), and keeps its keys
# in a directory that nobody else can read.
RUN usermod --password '*' app && install -d -o app -m 0700 /app/.ssh
RUN --mount=type=bind,source=deploy,target=/trust sh /trust/trust-certs.sh /trust/certs

FROM system
# GitHub links the package on ghcr.io to the repository by this label.
LABEL org.opencontainers.image.source="https://github.com/azutoolkit/vintage"
WORKDIR /app
COPY --from=build /app/bin/vintage-server ./vintage-server
# The command-line client, for `docker compose exec web vintage ...`.
COPY --from=build /app/bin/vintage /usr/local/bin/vintage
COPY --from=build /app/public ./public
COPY --from=build /app/config ./config
USER app

# One image, three processes: `web` (the default), `worker`, and `migrate` (run once before the other two).
# The web and worker containers must share /data: it holds the Git mirrors.
# Secrets (CSRF_SECRET, SESSION_SECRET, SPARK_SECRET, SOCIAL_AUTH_SECRET, VINTAGE_SECRETS_KEY) are required in
# production and are never part of the image: .dockerignore keeps .env* out. deploy/compose.yml passes them in.
# TZ: Crystal cannot read the zone from /etc/localtime on this base image; override with `-e TZ=...`.
ENV CRYSTAL_ENV=production HOST=0.0.0.0 PORT=4000 TZ=UTC VINTAGE_MIRRORS=/data/mirrors
VOLUME /data
EXPOSE 4000
HEALTHCHECK --interval=10s --timeout=3s --start-period=5s --retries=3 \
  CMD curl -fsS "http://127.0.0.1:${PORT}/health" || exit 1
ENTRYPOINT ["./vintage-server"]
CMD ["web"]
