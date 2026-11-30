#!/bin/sh
set -eu

image=${1:-ghcr.io/nikitkazxc/tcloud-nginx:local}
certs=$(mktemp -d)
trap 'rm -rf "$certs"' EXIT
openssl req -x509 -newkey rsa:2048 -nodes -days 1 -subj /CN=tcloud.test \
    -keyout "$certs/privkey.pem" -out "$certs/fullchain.pem" 2>/dev/null
chmod 644 "$certs/privkey.pem"

docker run --rm --read-only --tmpfs /tmp:uid=101 --tmpfs /etc/nginx/conf.d:uid=101 --tmpfs /var/cache/nginx:uid=101 \
    -v "$certs:/etc/letsencrypt/live/tcloud:ro" \
    -e DOMAIN=tcloud.test -e FLOWER_DOMAIN=flower.tcloud.test -e FLOWER_ALLOW=10.0.0.0/8,192.0.2.1 \
    "$image" sh -c '/docker-entrypoint.sh nginx -t && ls /etc/nginx/conf.d && cat /etc/nginx/conf.d/flower-allow.inc'
