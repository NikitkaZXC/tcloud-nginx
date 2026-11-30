#!/bin/sh
set -eu

cert=/etc/letsencrypt/live/$DOMAIN/fullchain.pem
cd /etc/nginx/conf.d

if [ ! -f "$cert" ]; then
    for f in https.conf flower.conf; do
        [ ! -f "$f" ] || mv "$f" "$f.off"
    done
fi

(
    seen=$(stat -Lc %Y "$cert" 2>/dev/null || true)
    while sleep 60; do
        now=$(stat -Lc %Y "$cert" 2>/dev/null || true)
        [ "$now" != "$seen" ] || continue
        for f in *.conf.off; do
            [ ! -f "$f" ] || mv "$f" "${f%.off}"
        done
        nginx -s reload && seen=$now
    done
) &
