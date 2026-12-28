#!/bin/sh
set -eu

cd "$(dirname "$0")/.."
export NGINX_VERSION="${NGINX_VERSION:-local}" DOMAIN=tcloud.test ACME_EMAIL=admin@tcloud.test
export FLOWER_DOMAIN=flower.tcloud.test FLOWER_ALLOW=192.0.2.1
compose="docker compose -f docker-compose.prod.yml -f docker-compose.flower.yml -f docker-compose.shared.yml -f tests/docker-compose.shared.yml"
networks="tcloud-nginx-test tcloud-nginx-test-flower tcloud-nginx-test-edge"

cleanup() {
    status=$?
    [ "$status" -eq 0 ] || $compose logs --no-color --tail 40 proxy tcloud-frontend
    $compose down -v --remove-orphans >/dev/null 2>&1 || true
    # shellcheck disable=SC2086
    docker network rm $networks >/dev/null 2>&1 || true
    exit "$status"
}
trap cleanup EXIT

fail() {
    echo "FAILED: $1" >&2
    exit 1
}

expect() {
    case $2 in
        *"$3"*) ;;
        *) fail "$1: expected '$3' in: $2" ;;
    esac
}

as() {
    address=$1
    shift
    $compose exec -T entrance curl -sSk --connect-to ::tcloud-nginx:8444 --haproxy-clientip "$address" "$@"
}

stranger() {
    $compose exec -T stranger curl -sSk "$@"
}

docker network create tcloud-nginx-test >/dev/null
docker network create tcloud-nginx-test-flower >/dev/null
docker network create --subnet 172.31.239.0/24 tcloud-nginx-test-edge >/dev/null
$compose run --rm --no-deps certbot sh -c 'mkdir -p /etc/letsencrypt/live/tcloud && cd /etc/letsencrypt/live/tcloud &&
    openssl req -x509 -newkey rsa:2048 -nodes -days 1 -subj /CN=tcloud.test -keyout privkey.pem -out fullchain.pem' >/dev/null 2>&1
$compose up -d --wait proxy tcloud-frontend entrance stranger >/dev/null 2>&1
site=https://tcloud.test

echo "1. the entrance names the client"
if docker ps --filter name=tcloud-nginx-test --format '{{.Ports}}' | grep -q -- '->'; then fail "a port is published"; fi
expect "address" "$(as 192.0.2.7 -H 'X-Forwarded-For: 1.2.3.4' $site/)" "client=192.0.2.7 proto=https"
[ "$(as 192.0.2.7 -o /dev/null -w '%{http_version}' $site/)" = 2 ] || fail "http2"
if as 192.0.2.7 https://other.example/ >/dev/null 2>&1; then fail "an unknown SNI must be rejected"; fi
expect "FLOWER_ALLOW lets the client in" "$(as 192.0.2.1 --http1.1 -H 'Connection: Upgrade' -H 'Upgrade: websocket' https://flower.tcloud.test/)" "flower client=192.0.2.1 upgrade=websocket"
[ "$(as 192.0.2.2 -o /dev/null -w '%{http_code}' https://flower.tcloud.test/)" = 403 ] || fail "FLOWER_ALLOW must see the client"

echo "2. nobody else can"
foreign=$($compose exec -T stranger hostname -i | tr -d ' \r')
expect "a stranger on 8444" "$(stranger --connect-to ::proxy:8444 --haproxy-clientip 1.2.3.4 $site/)" "client=$foreign "
[ "$(stranger --connect-to ::proxy:8444 --haproxy-clientip 192.0.2.1 -o /dev/null -w '%{http_code}' https://flower.tcloud.test/)" = 403 ] || fail "a stranger must not pass FLOWER_ALLOW"
expect "8443 stays as it was" "$(stranger --connect-to ::proxy:8443 -H 'X-Forwarded-For: 1.2.3.4' $site/)" "client=$foreign "
if stranger --connect-to ::proxy:8444 $site/ >/dev/null 2>&1; then fail "8444 needs the PROXY protocol"; fi

echo "3. limits count the client"
codes=$(as 192.0.2.8 --parallel -X POST -o /dev/null -w '%{http_code}\n' "$site/api/auth/signin?[1-60]")
expect "flood" "$codes" 429
[ "$(as 192.0.2.9 -X POST -o /dev/null -w '%{http_code}' $site/api/auth/signin)" = 200 ] || fail "another client must not be limited"
codes=$(as 192.0.2.12 --parallel --parallel-max 200 -o /dev/null -w '%{http_version} %{http_code}\n' "$site/slow?[1-200]")
[ "$(echo "$codes" | grep -cx '2 200')" = 200 ] || fail "200 parallel requests of one page: $(echo "$codes" | sort | uniq -c)"

echo "4. port 80"
$compose exec -T entrance curl -sS -o /dev/null -H 'Host: tcloud.test' -H 'X-Real-IP: 192.0.2.10' http://tcloud-nginx:8080/friend
stranger -o /dev/null -H 'Host: tcloud.test' -H 'X-Real-IP: 192.0.2.11' http://proxy:8080/stranger
log=$($compose logs --no-color --no-log-prefix proxy)
expect "through the entrance" "$(echo "$log" | grep '/friend')" "192.0.2.10 "
expect "past the entrance" "$(echo "$log" | grep '/stranger')" "$foreign "

echo "Shared entrance test passed"
