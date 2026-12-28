#!/bin/sh
set -u

name=tcloud
renewal=/etc/letsencrypt/renewal/$name.conf
live=/etc/letsencrypt/live/$name
archive=/etc/letsencrypt/archive/$name
server=${ACME_SERVER:-https://acme-v02.api.letsencrypt.org/directory}
[ "${CERTBOT_STAGING:-0}" != 1 ] || server=https://acme-staging-v02.api.letsencrypt.org/directory
domains=$DOMAIN${FLOWER_DOMAIN:+,$FLOWER_DOMAIN}

certificate_works() {
    for kind in cert chain fullchain; do
        openssl x509 -checkend 0 -noout -in "$live/$kind.pem" >/dev/null 2>&1 || return 1
    done
    openssl pkey -noout -in "$live/privkey.pem" 2>/dev/null
}

repair() {
    ! grep -qxF '[renewalparams]' "$renewal" 2>/dev/null || return 0
    if certificate_works; then
        mkdir -p "$(dirname "$renewal")" && {
            for kind in cert privkey chain fullchain; do
                echo "$kind = $live/$kind.pem"
            done
            echo '[renewalparams]'
        } > "$renewal"
    else
        rm -rf "$renewal" "$live" "$archive"
    fi
}

issue() {
    for conf in /etc/letsencrypt/renewal/*.conf; do
        other=$(basename "$conf" .conf)
        [ ! -f "$conf" ] || [ "$other" = "$name" ] || certbot delete --non-interactive --cert-name "$other" ||
            rm -rf "$conf" "/etc/letsencrypt/live/$other" "/etc/letsencrypt/archive/$other"
    done
    repair || return 1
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
