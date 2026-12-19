# Build stage: the same packages the CI job installs, then a release build.
FROM crystallang/crystal:1.22.1 AS build
RUN apt-get update \
 && apt-get install -y --no-install-recommends libreadline-dev libevent-dev libssl-dev libxml2-dev libyaml-dev libgmp-dev \
 && rm -rf /var/lib/apt/lists/*
WORKDIR /app
COPY shard.yml shard.lock* ./
RUN shards install
COPY . .
RUN mkdir -p bin && crystal build --release --no-debug src/server.cr -o bin/vintage

# Runtime stage: only the shared libraries the binary links against.
FROM ubuntu:26.04
RUN apt-get update \
 && apt-get install -y --no-install-recommends ca-certificates curl tzdata libssl3t64 libyaml-0-2 libevent-2.1-7t64 libpcre2-8-0 libgc1 libxml2-16 libgmp10 zlib1g \
 && rm -rf /var/lib/apt/lists/* \
 && useradd --system --uid 10001 --home-dir /app app
WORKDIR /app
COPY --from=build /app/bin/vintage ./vintage
COPY --from=build /app/public ./public
COPY --from=build /app/config ./config
USER app

# CSRF_SECRET (and SESSION_SECRET, once you generate authentication) are required in production:
# pass them with `docker run -e`; they are deliberately not part of the image (.dockerignore keeps .env* out,
# and real environment variables win over any .env file anyway).
# TZ: Crystal cannot read the zone from /etc/localtime on this base image; override with `-e TZ=...`.
ENV CRYSTAL_ENV=production HOST=0.0.0.0 PORT=4000 TZ=UTC
EXPOSE 4000
HEALTHCHECK --interval=10s --timeout=3s --start-period=5s --retries=3 \
  CMD curl -fsS "http://127.0.0.1:${PORT}/health" || exit 1
CMD ["./vintage"]
