# Deployment

Everything runs in Docker; the host needs Docker with the Compose plugin (Engine 25+ for `start_interval`) and `make`.
Nothing is built on the server: `make up` pulls `ghcr.io/nikitkazxc/tcloud-nginx:${NGINX_VERSION:-latest}`.

## Server checklist

1. DNS: an `A` record for `DOMAIN` (and `FLOWER_DOMAIN` if used) pointing to the server. Add `AAAA` only when IPv6
   works on the server.
2. Firewall: TCP `80` and `443` open; nothing else on the host listens on them.
3. `tcloud-backend` is up (`make up`), its `.env` keeps `FORWARDED_ALLOW_IPS=172.31.251.0/24,172.31.250.0/24`
   (security.md, "Client IP").
4. `tcloud-frontend` is up (`make up`): it creates the `tcloud-edge` network this compose joins.
5. The GHCR packages are public, or the server ran `docker login ghcr.io` with a token that has `read:packages`.
6. In a directory of its own (for example `/opt/tcloud/tcloud-nginx`) the server has `docker-compose.prod.yml`,
   `docker-compose.flower.yml`, `Makefile` and `.env` (from `.env.example`). A clone of the repository works too.

```bash
cp .env.example .env && nano .env
make up
make logs    # "Successfully received certificate", then the proxy reloads within 2 s
```

On the first start there is no certificate: the proxy serves HTTP only (ACME challenges and the redirect), certbot
obtains the certificate through the shared webroot, and HTTPS is switched on about 2 s later. A failed attempt is
retried every 10 minutes.

## `.env`

| Variable | Default | Meaning |
|---|---|---|
| `DOMAIN` | required | public site hostname |
| `ACME_EMAIL` | required | ACME account email (expiry notices) |
| `CERTBOT_STAGING` | `0` | `1` = Let's Encrypt staging CA (untrusted certificate, generous rate limits) |
| `ACME_SERVER` | Let's Encrypt production | another ACME directory URL (other CA, Pebble in tests); ignored when `CERTBOT_STAGING=1` |
| `NGINX_VERSION` | `latest` | image tag: `X.Y.Z`, `X.Y`, `latest`, `local` (`make build-local`) |
| `FLOWER_DOMAIN` | empty | Flower hostname; empty disables Flower and drops the name from the certificate |
| `FLOWER_ALLOW` | empty | comma-separated IPs/CIDRs allowed to open Flower; required with `FLOWER_DOMAIN` |
| `BACKEND_NETWORK` | `tcloud_default` | backend network the proxy joins for Flower |

## Versions and updates

- `make up` / `make update`: `pull` + `up -d`; Compose recreates only the containers whose image or environment
  changed. Certificates are in the `tcloud-nginx_certs` volume and survive any recreate.
- Pin a release with `NGINX_VERSION=X.Y.Z` (or `X.Y` for patches only) in `.env`; roll back the same way.
- `make build-local` builds `ghcr.io/nikitkazxc/tcloud-nginx:local` from the sources and runs it with
  `NGINX_VERSION=local`, for a server without registry access or to try a change.
- Releases come from release-please (docs/README.md, "Development"): each one is an image `X.Y.Z`, `X.Y`, `latest`.
- Backend and frontend versions are pinned in their own repositories (`TCLOUD_VERSION`, `FRONTEND_VERSION`).

## Staging first

Set `CERTBOT_STAGING=1`, `make up`, check `make logs` and `https://DOMAIN` (the browser warns: the staging CA is not
trusted). Then set `CERTBOT_STAGING=0` and `make up`: certbot sees that the lineage came from another CA and replaces
it at once; the proxy reloads by itself.

## Changing the domain or Flower

Edit `DOMAIN`, `FLOWER_DOMAIN` (or `FLOWER_ALLOW`) in `.env`, update DNS first, then `make up`. Both containers are
recreated with the new names; certbot reissues the `tcloud` lineage for exactly the configured names (adding or
dropping `FLOWER_DOMAIN` included) and the proxy switches to it within 2 s. The edge serves the previous certificate
until then, so the new name shows a certificate warning for those few seconds.

## Flower

Set `FLOWER_DOMAIN` and `FLOWER_ALLOW` and run `make up`. The Makefile adds `docker-compose.flower.yml`: the proxy
joins the backend network and serves `https://FLOWER_DOMAIN`, proxying to `flower:5555` with WebSocket headers.
Addresses outside `FLOWER_ALLOW` get `403`; the rest still need Flower's own login (`FLOWER_USER`/`FLOWER_PASSWORD` in
the backend). Plain `docker compose` commands need both `-f` files; the Makefile adds them.

## Upgrading from the bind-mount layout

The previous layout (`nginx:1.30.8-alpine` and `certbot/certbot` with mounted configs, volumes `letsencrypt`/`acme`,
lineage named after `DOMAIN`, root-owned files) is replaced. Copy the new compose files and Makefile, then `make up`:
the new volumes `certs` and `acme-challenge` start empty, so the certificate is issued again (one issuance, seconds).
Then remove the old volumes: `docker volume rm tcloud-nginx_letsencrypt tcloud-nginx_acme`.

## Troubleshooting

| Symptom | Check |
|---|---|
| `network tcloud-edge declared as external, but could not be found` | start `tcloud-frontend` first |
| certbot: `Timeout during connect` / `Connection refused` | DNS of every name points here, port 80 is open, nothing else holds port 80; `curl http://DOMAIN/healthz` from outside |
| certbot: `too many certificates` / rate limited | use `CERTBOT_STAGING=1` while testing; wait for the Let's Encrypt window |
| HTTPS does not come up | `make logs`: certbot never succeeded (the proxy keeps HTTPS off without a certificate); `docker exec tcloud-nginx ls /etc/nginx/conf.d` shows `*.conf.off` until then |
| `502` on the site | `tcloud-frontend` is down or not on `tcloud-edge` (`docker network inspect tcloud-edge`) |
| `403` on Flower | your IP is not in `FLOWER_ALLOW` |
| every user shares one IP in backend limits | backend `FORWARDED_ALLOW_IPS` (security.md) |
| config change not applied | `make check` (`nginx -t`), `make reload`; image changes need `make update` |
| `certbot` unhealthy | no certificate after 15 min or it expires within 7 days: renewals fail, see `make logs` |

Certificates and the ACME account key live in the `tcloud-nginx_certs` volume; back it up only if you want to avoid a
re-issue (it contains private keys). Let's Encrypt no longer runs OCSP, so stapling is not configured.
