#!/bin/sh
set -euf

[ -n "${FLOWER_DOMAIN:-}" ] || exit 0

{
    for cidr in $(echo "${FLOWER_ALLOW:-}" | tr ',' ' '); do
        echo "allow $cidr;"
    done
    echo "deny all;"
} > /etc/nginx/conf.d/flower-allow.inc
envsubst "\$FLOWER_DOMAIN" < /etc/nginx/flower.conf.template > /etc/nginx/conf.d/flower.conf
