#!/bin/sh
# Writes deploy/.env for the Compose bundle with fresh random secrets. It never overwrites an existing file
# and prints only the setup code, which /setup asks for once.
set -eu

here=$(cd "$(dirname "$0")" && pwd)
target="$here/.env"
address=${1:-}

case "$address" in
  http://*|https://*) ;;
  *) echo "Usage: deploy/init-env.sh https://vintage.example.com" >&2; exit 2 ;;
esac
if [ -e "$target" ]; then
  echo "$target exists already; it was left alone." >&2
  exit 1
fi
command -v openssl >/dev/null 2>&1 || { echo "openssl is needed to generate the secrets." >&2; exit 1; }

setup_code=$(openssl rand -hex 16)
umask 077
cat > "$target" <<ENV
APP_URL=${address%/}
VINTAGE_BIND=127.0.0.1
VINTAGE_PORT=4000
POSTGRES_PASSWORD=$(openssl rand -hex 24)
CSRF_SECRET=$(openssl rand -hex 32)
SESSION_SECRET=$(openssl rand -hex 32)
SPARK_SECRET=$(openssl rand -hex 32)
SOCIAL_AUTH_SECRET=$(openssl rand -hex 32)
VINTAGE_SECRETS_KEY=$(openssl rand -hex 32)
VINTAGE_SETUP_CODE=$setup_code
ENV

echo "Wrote $target (readable by you only). Keep a copy somewhere safe."
echo "Setup code for ${address%/}/setup: $setup_code"
