#!/bin/sh
# Adds the certificates in a directory to the authorities this image trusts. The Dockerfile runs it in both
# stages with deploy/certs; with no certificate there it changes nothing.
#
# It is for networks that re-sign HTTPS (a company proxy, some VPN and antivirus products), where the build
# stops at "certificate signer not trusted" and the running app could not reach GitHub either. Put the
# authority's certificate in deploy/certs as PEM text in a file ending in .crt; one file may hold several.
set -eu

source_dir=${1:?Usage: trust-certs.sh DIRECTORY}
target_dir=/usr/local/share/ca-certificates/vintage
added=0

for file in "$source_dir"/*.crt; do
  [ -f "$file" ] || continue
  if [ ! -s "$file" ]; then
    echo "$(basename "$file") is empty: the export found no certificate. Check the name it searched for." >&2
    exit 1
  fi
  found=$(grep -c -e '-----BEGIN CERTIFICATE-----' "$file" || true)
  if [ "$found" = 0 ]; then
    echo "$(basename "$file") holds no PEM certificate. A binary (DER) one converts with:" >&2
    echo "  openssl x509 -inform der -in FILE -out FILE.crt" >&2
    exit 1
  fi
  mkdir -p "$target_dir"
  name=$(basename "$file" .crt | sed 's/[^A-Za-z0-9_-]/_/g')
  # One certificate per file: OpenSSL finds an authority by the hash of a file's first certificate only.
  awk -v prefix="$target_dir/$name" '
    { sub(/\r$/, "") }
    /-----BEGIN CERTIFICATE-----/ { count += 1; out = sprintf("%s-%03d.crt", prefix, count) }
    out != "" { print > out }
    /-----END CERTIFICATE-----/ { if (out != "") close(out); out = "" }
  ' "$file"
  added=$((added + found))
done

[ "$added" = 0 ] && exit 0
update-ca-certificates > /dev/null
echo "Trusted $added more certificate(s) from deploy/certs."
