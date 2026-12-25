# tcloud-nginx

[![CI](https://github.com/NikitkaZXC/tcloud-nginx/actions/workflows/ci.yml/badge.svg)](https://github.com/NikitkaZXC/tcloud-nginx/actions/workflows/ci.yml)
[![Release](https://img.shields.io/github/v/release/NikitkaZXC/tcloud-nginx)](https://github.com/NikitkaZXC/tcloud-nginx/releases)
[![License: MIT](https://img.shields.io/badge/license-MIT-green.svg)](LICENSE)

**English** | [Русский](README.ru.md)

Public TLS edge for [tcloud](https://github.com/NikitkaZXC/tcloud-backend), a file storage built on top of Telegram
channels. One image, `ghcr.io/nikitkazxc/tcloud-nginx`, runs as two containers: `proxy` (Nginx, HTTPS on 80/443 in
front of [tcloud-frontend](https://github.com/NikitkaZXC/tcloud-frontend)) and `certbot` (issues and renews the
Let's Encrypt certificate). Nothing is installed on the host and nothing is built on the server.

```mermaid
flowchart LR
    client["Browser"] -- ":80 ACME, redirect<br/>:443 HTTPS" --> proxy["proxy<br/>tcloud-nginx"]
    proxy -- "tcloud-edge" --> frontend["tcloud-frontend:8080<br/>SPA, /api proxy"]
    frontend -- "tcloud_default" --> app["app:8000<br/>tcloud-backend"]
    proxy -. "FLOWER_DOMAIN, allowlist" .-> flower["flower:5555"]
    certbot["certbot<br/>every 12 h"] -- "http-01 files" --> acme[("acme-challenge")]
    acme --> proxy
    certbot -- "lineage tcloud" --> certs[("certs")]
    certs -- "checked every 2 s:<br/>HTTPS on, reload" --> proxy
    le["Let's Encrypt"] <--> certbot
```

## Quick start

DNS `A` record of `DOMAIN` points to the server (IPv4 only, no `AAAA`: docs/deployment.md), ports 80 and 443 are open. Start in this order:

```bash
cd tcloud-backend && make up                                      # 1. API as `app` on tcloud_default
cd tcloud-frontend && make up                                     # 2. web app, creates tcloud-edge
cd tcloud-nginx && cp .env.example .env && nano .env && make up   # 3. set DOMAIN, ACME_EMAIL; HTTPS in seconds
```

The server needs only `docker-compose.prod.yml`, `docker-compose.flower.yml`, `docker-compose.shared.yml`, `Makefile` and
`.env`. Several projects on one server behind a shared entrance: [`SHARED_EDGE=1`](docs/deployment.md#shared-entrance).

## Commands

| Command | What it does |
|---|---|
| `make up` | pull the image and start `proxy` and `certbot` |
| `make update` | same as `up`: recreates the containers whose image changed |
| `make pull` / `make start` | the two halves of `make up`: download only / start what changed |
| `make down` | stop and remove the containers (certificates stay in the volume) |
| `make logs` | follow the logs |
| `make build-local` | build `:local` from the `Dockerfile` and run it |
| `make check` / `make reload` | `nginx -t` / `nginx -s reload` in the running proxy |
| `make test` | build, `nginx -t` with dummy certificates, ACME end-to-end test against Pebble |
| `make help` | list the commands |

## Documentation

[docs/](docs/README.md): [architecture](docs/architecture.md) · [deployment](docs/deployment.md) ·
[security](docs/security.md)

```
nginx/ templates and snippets · scripts/ entrypoint and certbot loop · tests/ nginx -t and Pebble test
```

[Changelog](CHANGELOG.md) · [Security](SECURITY.md) · [MIT License](LICENSE)
