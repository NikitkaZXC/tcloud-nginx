#!/bin/sh
set -euf

fail() {
    echo "$0: $1" >&2
    exit 1
}

hostname_ok() {
    case $1 in
        '' | *[!a-z0-9.-]* | [.-]* | *[.-]) return 1 ;;
    esac
}

hostname_ok "${DOMAIN:-}" || fail "DOMAIN='${DOMAIN:-}' must be a lowercase hostname (a-z, 0-9, '.', '-')"
[ -n "${FLOWER_DOMAIN:-}" ] || exit 0
hostname_ok "$FLOWER_DOMAIN" || fail "FLOWER_DOMAIN='$FLOWER_DOMAIN' must be a lowercase hostname (a-z, 0-9, '.', '-')"

n=0
for cidr in $(echo "${FLOWER_ALLOW:-}" | tr ',' ' '); do
    case $cidr in
        *[!0-9a-fA-F.:/]* | */*/* | /* | */) fail "FLOWER_ALLOW: '$cidr' is not an IP or CIDR" ;;
        */*) case ${cidr#*/} in *[!0]*) ;; *) fail "FLOWER_ALLOW: '$cidr' opens Flower to everyone" ;; esac ;;
    esac
    n=$((n + 1))
done
[ "$n" -gt 0 ] || fail "FLOWER_ALLOW must list the IPs/CIDRs allowed to open Flower"
