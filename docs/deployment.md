# Production deployment

Everything runs in Docker; the host needs only Docker with the Compose plugin and `make`. Keep the three repositories side by side, for example in `/opt/tcloud/`.

## Before you start

1. DNS: an `A` record for `DOMAIN` (and for `FLOWER_DOMAIN` if used) pointing to the server. Add `AAAA` only when IPv6 works on the server.
2. Firewall: open TCP `80` and `443`; nothing else on the host may listen on them.
3. Backend `.env` (`tcloud-backend/.env`, from `make env`): keep `FORWARDED_ALLOW_IPS=172.31.251.0/24,172.31.250.0/24` (see [Client IP](#client-ip)).
4. Images: the backend and frontend `make up` pull from GHCR and never build on the server. The GHCR packages must be public, otherwise run `docker login ghcr.io` once with a GitHub token that has `read:packages`.

## Start in three steps

```bash
cd /opt/tcloud/tcloud-backend && make up
cd /opt/tcloud/tcloud-frontend && make up
cd /opt/tcloud/tcloud-nginx
cp .env.example .env
nano .env
make up
```

`.env`:

| Variable | Meaning |
|---|---|
| `DOMAIN` | Public site hostname. |
| `ACME_EMAIL` | Let's Encrypt account email. |
| `CERTBOT_STAGING` | `1` uses the Let's Encrypt staging CA (untrusted certificate, for testing); `0` for production. |
| `FLOWER_DOMAIN` | Optional Flower hostname; empty disables Flower. |
| `FLOWER_ALLOW` | Comma-separated IPs/CIDRs allowed to open Flower, e.g. `203.0.113.10/32,198.51.100.0/24`. |
| `BACKEND_NETWORK` | Backend Docker network for Flower, default `tcloud_default`. |

On the first start there is no certificate yet: Nginx serves HTTP (ACME challenges and a redirect to HTTPS) and keeps HTTPS off. The `certbot` container obtains the certificate through the shared webroot a few seconds later; within a minute Nginx enables HTTPS and reloads by itself. Watch it with `make logs`. A failed attempt is retried every 10 minutes.

To test first, set `CERTBOT_STAGING=1`. To switch to a real certificate afterwards, drop the staging one: `make down`, `docker volume rm tcloud-nginx_letsencrypt`, set `CERTBOT_STAGING=0`, `make up`.

## Renewal

`certbot` runs `certbot certonly --keep-until-expiring` every 12 hours, which renews the certificate when fewer than 30 days remain. Nginx checks the certificate every minute and reloads when it changes. Certificates live in the `tcloud-nginx_letsencrypt` volume; back it up if you want to avoid re-issuing, it contains the private key. Let's Encrypt no longer runs OCSP, so OCSP stapling is not configured.

## Commands

```bash
make up       # pull images and start
make update   # pull images and recreate containers (also applies config changes)
make down
make logs
make check    # nginx -t
make reload   # nginx -s reload
```

Release versions: the frontend version is set in the frontend repository (`tcloud-frontend`), the backend version with `TCLOUD_VERSION=X.Y.Z` in `tcloud-backend/.env` (default `latest`). This repository pins `nginx:1.30.8-alpine` and `certbot/certbot:v5.10.0`.

## What the edge does

- TLS 1.2/1.3 with modern ECDHE AEAD ciphers, HTTP/2, shared session cache, no session tickets.
- `Strict-Transport-Security: max-age=31536000` (no `includeSubDomains`, no preload). The edge hides the frontend's HSTS header so it is sent once; all other security headers come from the frontend's Nginx.
- Rate limits per client IP, answered with `429 {"detail":"Too many requests"}`:
  - `POST /api/auth/signin` and `/api/auth/refresh`: 10 per minute, burst 10;
  - other `/api/`: 20 per second, burst 200;
  - uploads (`/api/uploads`, `/api/uploads/sessions/{id}`), downloads and thumbnails (`/api/files/{id}/download|thumb`), archives (`/api/tasks/{id}/archive`) and storage photos: no request rate limit;
  - at most 100 concurrent connections/streams per IP.
- No body size limit, no request or response buffering, 1 h proxy timeouts. Slow clients are cut by `client_header_timeout 15s`, `client_body_timeout 60s` and `send_timeout 60s`; the last two apply between reads/writes, so long transfers that keep moving are not affected.
- `Host` and `X-Forwarded-Proto` are passed on; `X-Forwarded-For` is replaced with the client address, so a client cannot inject a fake IP.

## Client IP

The chain is edge Nginx → `tcloud-frontend` Nginx → `app`. The edge sends `X-Forwarded-For: <client>`, the frontend appends the edge address (in `172.31.250.0/24`, the `tcloud-edge` network), and the app sees the frontend as the peer on the backend network. uvicorn walks `X-Forwarded-For` from the right and skips trusted addresses, so it must trust both networks. In `tcloud-backend/.env`:

```text
FORWARDED_ALLOW_IPS=172.31.251.0/24,172.31.250.0/24
```

Both subnets are fixed: `172.31.251.0/24` is the backend network `tcloud_default`, `172.31.250.0/24` is `tcloud-edge`. This is the default in the backend `.env.exemple` and compose. Never use `*`.

## Flower

Set `FLOWER_DOMAIN` and `FLOWER_ALLOW` in `.env` and run `make update`. The Makefile then adds `docker-compose.flower.yml`: the proxy joins the backend network and serves `https://FLOWER_DOMAIN`, proxying to `flower:5555` with WebSocket headers; requests from addresses outside `FLOWER_ALLOW` get 403, the rest still need Flower's own login (`FLOWER_USER`/`FLOWER_PASSWORD` in the backend). Certbot adds `FLOWER_DOMAIN` to the same certificate. Run plain `docker compose` commands with both `-f` files, or use the Makefile.
