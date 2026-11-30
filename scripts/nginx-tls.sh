#!/bin/sh
set -eu

live=/etc/letsencrypt/live/tcloud
cd /etc/nginx/conf.d

if [ ! -f "$live/fullchain.pem" ]; then
    for f in https.conf flower.conf; do
        [ ! -f "$f" ] || mv "$f" "$f.off"
    done
fi

(
    seen=$(stat -Lc %i:%Y "$live/fullchain.pem" "$live/privkey.pem" 2>/dev/null || true)
    while sleep 2; do
        now=$(stat -Lc %i:%Y "$live/fullchain.pem" "$live/privkey.pem" 2>/dev/null) || continue
        [ "$now" != "$seen" ] || continue
        for f in *.conf.off; do
            [ ! -f "$f" ] || mv "$f" "${f%.off}"
        done
        nginx -s reload && seen=$now
    done
) &
