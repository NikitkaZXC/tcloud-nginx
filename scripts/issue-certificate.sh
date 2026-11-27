#!/bin/sh
set -eu

cd "$(dirname "$0")/.."

if [ ! -f .env ]; then
    echo "Copy .env.example to .env and set DOMAIN and ACME_EMAIL first." >&2
    exit 1
fi

set -a
. ./.env
set +a

: "${DOMAIN:?Set DOMAIN in .env}"
: "${ACME_EMAIL:?Set ACME_EMAIL in .env}"

sudo certbot certonly --webroot \
    --webroot-path "$PWD/acme-webroot" \
    --domain "$DOMAIN" \
    --email "$ACME_EMAIL" \
    --agree-tos \
    --no-eff-email
