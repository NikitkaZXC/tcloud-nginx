#!/bin/sh
set -eu

exec /usr/bin/docker exec tcloud-nginx-proxy nginx -s reload
