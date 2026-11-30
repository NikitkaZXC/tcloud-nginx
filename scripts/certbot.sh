#!/bin/sh
set -u

set -- --domain "$DOMAIN"
[ -z "$FLOWER_DOMAIN" ] || set -- "$@" --domain "$FLOWER_DOMAIN"
[ "$CERTBOT_STAGING" != 1 ] || set -- "$@" --staging

trap exit TERM
sleep 5 & wait $!
while :; do
    if certbot certonly --webroot --webroot-path /var/www/certbot \
        --cert-name "$DOMAIN" "$@" \
        --email "$ACME_EMAIL" --agree-tos --no-eff-email \
        --non-interactive --keep-until-expiring --expand; then
        sleep 12h & wait $!
    else
        sleep 10m & wait $!
    fi
done
