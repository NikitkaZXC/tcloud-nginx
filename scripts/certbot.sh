#!/bin/sh
set -u

name=tcloud
renewal=/etc/letsencrypt/renewal/$name.conf
server=${ACME_SERVER:-https://acme-v02.api.letsencrypt.org/directory}
[ "${CERTBOT_STAGING:-0}" != 1 ] || server=https://acme-staging-v02.api.letsencrypt.org/directory
domains=$DOMAIN${FLOWER_DOMAIN:+,$FLOWER_DOMAIN}

issue() {
    for conf in /etc/letsencrypt/renewal/*.conf; do
        other=$(basename "$conf" .conf)
        [ ! -f "$conf" ] || [ "$other" = "$name" ] || certbot delete --non-interactive --cert-name "$other"
    done
    set --
    if [ -f "$renewal" ]; then
        grep -qxF "server = $server" "$renewal" || set -- --force-renewal
    fi
    certbot certonly --non-interactive --webroot --webroot-path /var/www/certbot \
        --server "$server" --cert-name "$name" --domains "$domains" \
        --email "$ACME_EMAIL" --agree-tos --no-eff-email \
        --keep-until-expiring "$@"
}

trap exit TERM
while :; do
    if issue; then
        sleep 12h & wait $!
    else
        sleep 10m & wait $!
    fi
done
