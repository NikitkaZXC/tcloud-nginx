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

log=$(docker run --rm --read-only --tmpfs /tmp:uid=101 --tmpfs /etc/nginx/conf.d:uid=101 --tmpfs /var/cache/nginx:uid=101 \
    -e DOMAIN=tcloud.test "$image" sh -c '/docker-entrypoint.sh nginx 2>/dev/null && sleep 1 &&
        for u in /s/secret1 "/s/secret2?path=a/b" /api/public/shares/secret3/files/x/download //s/secret4 /plain/path; do
            wget -q -O /dev/null --header "Referer: https://tcloud.test/s/secret5?path=a" --header "Authorization: Basic c2VjcmV0Njp4" "http://127.0.0.1:8080$u" 2>/dev/null || true
        done; sleep 1')
echo "$log"
if echo "$log" | grep -q secret; then echo "share token or Basic auth login in the access log"; exit 1; fi
for want in '"GET /s/*** HTTP' '"GET /s/***?path=a/b HTTP' '"GET /api/public/shares/***/files/x/download HTTP' \
    '"GET /plain/path HTTP' '"https://tcloud.test/s/***?path=a"'; do
    echo "$log" | grep -qF "$want" || { echo "missing in the access log: $want"; exit 1; }
done

for bad in "DOMAIN=tcloud.test;" "FLOWER_ALLOW=0.0.0.0/0" "FLOWER_ALLOW=::/0" "FLOWER_ALLOW=all" "FLOWER_ALLOW=*" "FLOWER_ALLOW="; do
    if docker run --rm --read-only --tmpfs /tmp:uid=101 --tmpfs /etc/nginx/conf.d:uid=101 --tmpfs /var/cache/nginx:uid=101 \
        -e DOMAIN=tcloud.test -e FLOWER_DOMAIN=flower.tcloud.test -e FLOWER_ALLOW=10.0.0.0/8 -e "$bad" \
        "$image" /docker-entrypoint.sh nginx -t >/dev/null 2>&1; then
        echo "started with $bad"; exit 1
    fi
done
