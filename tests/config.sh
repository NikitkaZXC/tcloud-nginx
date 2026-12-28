#!/bin/sh
set -eu

image=${1:-ghcr.io/nikitkazxc/tcloud-nginx:local}
certs=$(mktemp -d)
trap 'rm -rf "$certs"' EXIT
openssl req -x509 -newkey rsa:2048 -nodes -days 1 -subj /CN=tcloud.test \
    -keyout "$certs/privkey.pem" -out "$certs/fullchain.pem" 2>/dev/null
chmod 755 "$certs"
chmod 644 "$certs/privkey.pem"

docker run --rm --read-only --tmpfs /tmp:uid=101 --tmpfs /etc/nginx/conf.d:uid=101 --tmpfs /var/cache/nginx:uid=101 \
    -v "$certs:/etc/letsencrypt/live/tcloud:ro" \
    -e DOMAIN=tcloud.test -e FLOWER_DOMAIN=flower.tcloud.test -e FLOWER_ALLOW=10.0.0.0/8,192.0.2.1 \
    "$image" sh -c '/docker-entrypoint.sh nginx -t && ls /etc/nginx/conf.d && grep -q "client_body_buffer_size 2m;" /etc/nginx/conf.d/https.conf && cat /etc/nginx/conf.d/flower-allow.inc'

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

net=tcloud-nginx-config-test
docker network create "$net" >/dev/null
trap 'rm -rf "$certs"; docker network rm "$net" >/dev/null 2>&1 || true' EXIT
log=$(docker run --rm --network "$net" --read-only --tmpfs /tmp:uid=101 --tmpfs /etc/nginx/conf.d:uid=101 --tmpfs /var/cache/nginx:uid=101 \
    -v "$certs:/etc/letsencrypt/live/tcloud:ro" -e DOMAIN=tcloud.test "$image" sh -c '/docker-entrypoint.sh nginx >/dev/null && sleep 1 &&
        for u in /s/secret6 /api/public/shares/secret7/files/x/download /plain/upstream; do
            printf "GET %s HTTP/1.1\r\nHost: tcloud.test\r\nConnection: close\r\n\r\n" "$u" |
                openssl s_client -quiet -connect 127.0.0.1:8443 -servername tcloud.test >/dev/null 2>&1 || true
        done
        for u in /s/secret8 /plain/redirect; do
            wget -q -O /dev/null --header "Host: tcloud.test" "http://127.0.0.1:8080$u" 2>/dev/null || true
        done; sleep 1' 2>&1)
echo "$log" | grep -F '[error]' || true
echo "$log" | grep -F '[error]' | grep -q /plain/upstream || { echo "upstream errors must still reach the error log"; exit 1; }
if echo "$log" | grep -F '[error]' | grep -q secret; then echo "share token in the error log"; exit 1; fi

log=$(docker run --rm --network "$net" --read-only --tmpfs /tmp:uid=101 --tmpfs /etc/nginx/conf.d:uid=101 --tmpfs /var/cache/nginx:uid=101 \
    -v "$certs:/etc/letsencrypt/live/tcloud:ro" -e DOMAIN=tcloud.test -e FLOWER_DOMAIN=flower.tcloud.test -e FLOWER_ALLOW=127.0.0.2 \
    "$image" sh -c '/docker-entrypoint.sh nginx >/dev/null 2>&1 && sleep 1 &&
        for ip in 127.0.0.1 127.0.0.2; do
            curl -sk -o /dev/null -w "flower from $ip: %{http_code}\n" --interface "$ip" --connect-to ::127.0.0.1:8443 https://flower.tcloud.test/
        done
        for i in $(seq 30); do
            curl -sk -w " signin: %{http_code}\n" --connect-to ::127.0.0.1:8443 https://tcloud.test/api/auth/signin
        done | tail -n 1')
echo "$log"
for want in 'flower from 127.0.0.1: 403' 'flower from 127.0.0.2: 502' \
    '{"error":{"code":"rate_limited","message":"Too many requests","retry_after":60}} signin: 429'; do
    echo "$log" | grep -qxF "$want" || { echo "missing in the edge answers: $want"; exit 1; }
done

for bad in "DOMAIN=tcloud.test;" "FLOWER_ALLOW=0.0.0.0/0" "FLOWER_ALLOW=::/0" "FLOWER_ALLOW=all" "FLOWER_ALLOW=*" "FLOWER_ALLOW="; do
    if docker run --rm --read-only --tmpfs /tmp:uid=101 --tmpfs /etc/nginx/conf.d:uid=101 --tmpfs /var/cache/nginx:uid=101 \
        -e DOMAIN=tcloud.test -e FLOWER_DOMAIN=flower.tcloud.test -e FLOWER_ALLOW=10.0.0.0/8 -e "$bad" \
        "$image" /docker-entrypoint.sh nginx -t >/dev/null 2>&1; then
        echo "started with $bad"; exit 1
    fi
done
