#!/bin/sh
set -eu

cd "$(dirname "$0")/.."
compose="docker compose -f docker-compose.prod.yml -f tests/docker-compose.acme.yml"
export NGINX_VERSION="${NGINX_VERSION:-local}" ACME_EMAIL=admin@tcloud.test ACME_SERVER=https://pebble:14000/dir
export DOMAIN=tcloud.test FLOWER_DOMAIN=

cleanup() {
    status=$?
    [ "$status" -eq 0 ] || $compose logs --no-color certbot proxy pebble | tail -80
    $compose down -v --remove-orphans >/dev/null 2>&1 || true
    docker network rm tcloud-nginx-test >/dev/null 2>&1 || true
    rm -f tests/pebble.minica.pem
    exit "$status"
}
trap cleanup EXIT

served() {
    $compose exec -T proxy sh -c "openssl s_client -connect 127.0.0.1:8443 -servername $1 </dev/null 2>/dev/null \
        | openssl x509 -noout -serial -ext subjectAltName 2>/dev/null | tr -d '\n '" || true
}

wait_for() {
    i=0
    until out=$(served "$1") && echo "$out" | grep -q "$2" && [ "$out" != "${3:-}" ]; do
        i=$((i + 1))
        [ "$i" -lt 90 ] || { echo "timeout waiting for $1 to serve $2${3:+ other than $3}, got: $out"; return 1; }
        sleep 1
    done
    echo "$out"
}

only_tcloud() {
    [ "$($compose exec -T certbot sh -c 'cd /etc/letsencrypt && ls live archive renewal | grep -v README | xargs')" = \
        "archive: tcloud live: tcloud renewal: tcloud.conf" ] || { echo "lineages other than tcloud are left"; exit 1; }
}

break_lineage() {
    $compose rm -sf certbot >/dev/null 2>&1
    $compose run --rm --no-deps -T certbot sh -euc "cd /etc/letsencrypt; $1" </dev/null
}

docker network create tcloud-nginx-test >/dev/null
$compose create pebble >/dev/null
$compose cp pebble:/test/certs/pebble.minica.pem tests/pebble.minica.pem >/dev/null

echo "1. first issuance and HTTPS switch-on"
$compose up -d --wait proxy tcloud-frontend pebble
[ -z "$(served tcloud.test)" ] || { echo "HTTPS must be off before the certificate exists"; exit 1; }
i=0
until $compose exec -T proxy wget -qO /dev/null --no-check-certificate https://pebble:14000/dir 2>/dev/null; do
    i=$((i + 1))
    [ "$i" -lt 30 ] || { echo "Pebble is not listening on :14000"; exit 1; }
    sleep 1
done
$compose up -d certbot
first=$(wait_for tcloud.test DNS:tcloud.test)
$compose exec -T proxy wget -qO- --no-check-certificate https://tcloud.test:8443/ | grep -q nginx
$compose exec -T proxy wget -qS -O /dev/null --header "Host: tcloud.test" http://127.0.0.1:8080/x 2>&1 | grep -q "Location: https://tcloud.test/x"
[ -z "$(served unknown.test)" ] || { echo "an unknown SNI must be rejected on 443"; exit 1; }
if $compose exec -T proxy wget -qO /dev/null --no-check-certificate https://127.0.0.1:8443/ 2>/dev/null; then
    echo "HTTPS without SNI must be rejected"; exit 1
fi
if $compose exec -T proxy wget -qS -O /dev/null --header "Host: unknown.test" http://127.0.0.1:8080/x 2>&1 | grep -q Location; then
    echo "an unknown Host on 80 must not be redirected"; exit 1
fi
$compose exec -T certbot stat -c '%a %U' /etc/letsencrypt/archive/tcloud/privkey1.pem | grep -qx '600 nginx'

echo "2. renewal reloads nginx"
$compose exec -T certbot certbot renew --force-renewal --no-random-sleep-on-renew --non-interactive >/dev/null
wait_for tcloud.test DNS:tcloud.test "$first"

echo "3. stale lineages are removed, names follow DOMAIN and FLOWER_DOMAIN"
$compose exec -T certbot certbot certonly --non-interactive --webroot --webroot-path /var/www/certbot \
    --server "$ACME_SERVER" --cert-name old --domains tcloud.test --register-unsafely-without-email --agree-tos >/dev/null
DOMAIN=new.tcloud.test FLOWER_DOMAIN=flower.tcloud.test $compose up -d --wait proxy
DOMAIN=new.tcloud.test FLOWER_DOMAIN=flower.tcloud.test $compose up -d certbot
wait_for new.tcloud.test 'DNS:new.tcloud.test,DNS:flower.tcloud.test\|DNS:flower.tcloud.test,DNS:new.tcloud.test'
DOMAIN=new.tcloud.test $compose up -d certbot
wait_for new.tcloud.test 'Name:[a-z]*DNS:new.tcloud.test$'
[ "$($compose exec -T certbot ls /etc/letsencrypt/live | grep -v README)" = tcloud ] || { echo "stale lineage left"; exit 1; }
[ "$($compose ps --format '{{.Health}}' certbot)" != unhealthy ]

echo "4. an interrupted first issuance: only an empty renewal conf"
break_lineage 'rm -r live/tcloud archive/tcloud; : > renewal/tcloud.conf'
$compose up -d --wait --force-recreate proxy
[ -z "$(served tcloud.test)" ] || { echo "HTTPS must be off without a certificate"; exit 1; }
$compose up -d certbot
wait_for tcloud.test DNS:tcloud.test
only_tcloud

echo "5. an interrupted first issuance: partial files, and a broken tcloud-0001 next to them"
break_lineage ': > renewal/tcloud.conf; : > live/tcloud/fullchain.pem; rm live/tcloud/README
    cp -a live/tcloud live/tcloud-0001; cp -a archive/tcloud archive/tcloud-0001; : > renewal/tcloud-0001.conf'
$compose up -d --wait --force-recreate proxy
[ -z "$(served tcloud.test)" ] || { echo "HTTPS must be off without a certificate"; exit 1; }
$compose up -d certbot
partial=$(wait_for tcloud.test DNS:tcloud.test)
only_tcloud

echo "6. a working certificate without its renewal conf is kept until the new one is issued"
break_lineage ': > renewal/tcloud.conf'
ACME_SERVER=https://pebble:1/dir $compose up -d certbot
i=0
until $compose logs --no-color certbot | grep -q 'Connection refused'; do
    i=$((i + 1))
    [ "$i" -lt 60 ] || { echo "certbot did not try the unreachable CA"; exit 1; }
    sleep 1
done
$compose up -d --wait --force-recreate proxy
[ "$(served tcloud.test)" = "$partial" ] || { echo "the working certificate was lost"; exit 1; }
$compose up -d certbot
wait_for tcloud.test DNS:tcloud.test "$partial"
only_tcloud

echo "ACME end-to-end test passed"
