#!/bin/sh
set -eu

{
    for cidr in $(echo "$FLOWER_ALLOW" | tr ',' ' '); do
        echo "allow $cidr;"
    done
    echo "deny all;"
} > /etc/nginx/flower-allow.conf
