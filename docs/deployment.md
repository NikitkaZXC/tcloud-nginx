# Deployment

Everything runs in Docker; the host needs Docker with the Compose plugin (Engine 25+ for `start_interval`) and `make`.
Nothing is built on the server: `make up` pulls `ghcr.io/nikitkazxc/tcloud-nginx:${NGINX_VERSION:-latest}`.

## Server checklist

1. DNS: an `A` record for `DOMAIN` (and `FLOWER_DOMAIN` if used) pointing to the server. IPv4 only: do not add an
   `AAAA` record, see "IPv4 only" below.
2. Firewall: TCP `80` and `443` open; nothing else on the host listens on them. Add the per-IP connection cap from
   "Host firewall" below.
3. `tcloud-backend` is up (`make up`), its `.env` keeps `FORWARDED_ALLOW_IPS=172.31.251.0/24,172.31.250.0/24`
   (security.md, "Client IP").
4. `tcloud-frontend` is up (`make up`): it creates the `tcloud-edge` network this compose joins.
5. The GHCR packages are public, or the server ran `docker login ghcr.io` with a token that has `read:packages`.
6. In a directory of its own (for example `/opt/tcloud/tcloud-nginx`) the server has `docker-compose.prod.yml`,
   `docker-compose.flower.yml`, `docker-compose.shared.yml`, `Makefile` and `.env` (from `.env.example`). A clone of the repository works too.

```bash
cp .env.example .env && nano .env
make up
make logs    # "Successfully received certificate", then the proxy reloads within 2 s
```

On the first start there is no certificate: the proxy serves HTTP only (ACME challenges and the redirect), certbot
obtains the certificate through the shared webroot, and HTTPS is switched on about 2 s later. A failed attempt is
retried after 1 hour (why: [architecture.md](architecture.md)). To retry at once: after fixing DNS or the firewall run
`docker restart tcloud-certbot`; after changing `.env` run `make up`, because a restart keeps the old values.

## `.env`

| Variable | Default | Meaning |
|---|---|---|
| `DOMAIN` | required | public site hostname (lowercase `a-z`, `0-9`, `.`, `-`) |
| `ACME_EMAIL` | required | ACME account email (expiry notices) |
| `CERTBOT_STAGING` | `0` | `1` = Let's Encrypt staging CA (untrusted certificate, generous rate limits) |
| `ACME_SERVER` | Let's Encrypt production | another ACME directory URL (other CA, Pebble in tests); ignored when `CERTBOT_STAGING=1` |
| `NGINX_VERSION` | `latest` | image tag: `X.Y.Z`, `X.Y`, `latest`, `local` (`make build-local`) |
| `FLOWER_DOMAIN` | empty | Flower hostname (same characters as `DOMAIN`); empty disables Flower and drops the name from the certificate |
| `SHARED_EDGE` | empty | `1` = behind a shared entrance of the server, without own ports ("Shared entrance") |
| `FLOWER_ALLOW` | empty | comma-separated IPs/CIDRs allowed to open Flower; required with `FLOWER_DOMAIN`; `all`, `*` and `/0` are refused |

The proxy checks `DOMAIN`, `FLOWER_DOMAIN` and `FLOWER_ALLOW` before Nginx starts (`scripts/env-check.sh`) and exits
with a message naming the bad value, so a typo cannot inject config or open Flower to everyone.

`BACKEND_NETWORK` is gone: with Flower the proxy joins the backend's dedicated network `tcloud-flower` (only `flower` is
on it) instead of the whole `tcloud_default`. On an existing server remove `BACKEND_NETWORK` from `.env` and update
together with `tcloud-frontend`, whose container now listens on 8080 (step-by-step guide: backend
`docs/deployment.md`, "Upgrading an existing server to the hardened compose"): `cd tcloud-frontend && make up && cd ../tcloud-nginx && make up`.

## Versions and updates

- `make up` / `make update`: `make pull` + `make start` (`up -d`); Compose recreates only the containers whose image or environment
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

## Shared entrance

When several projects live on one server, only one container can hold ports 80 and 443. With `SHARED_EDGE=1` in `.env` the
Makefile adds `docker-compose.shared.yml`: the proxy publishes no ports and joins the network `server-edge` under the name
`tcloud-nginx`. The entrance in front of it must:

- be in the network `server-edge` with the subnet `172.31.239.0/24`, and create it before `make up` here
  (`docker network create --subnet 172.31.239.0/24 server-edge`);
- pass port 443 for `DOMAIN` and `FLOWER_DOMAIN` through without decryption to `tcloud-nginx:8444`, with the PROXY protocol (v1 or v2), without
  a time limit for long transfers;
- send `/.well-known/acme-challenge/` on port 80 for the same names to `tcloud-nginx:8080`, with the client address in
  `X-Real-IP`, and redirect the rest to https.

Certificates, limits, logs and headers stay here and work with the address of the client ([security.md](security.md#client-ip)).
To go back, stop the entrance, remove `SHARED_EDGE` and run `make start`. `docker-compose.shared.yml` needs Compose 2.24.4 or newer.

## IPv4 only

Publish only `A` records. `tcloud-edge` (created by `tcloud-frontend`) is an IPv4-only bridge network, so Docker hands
IPv6 connections to the published ports through `docker-proxy` and Nginx sees every IPv6 client as the bridge gateway
`172.31.250.1`. All IPv6 users would then share one per-IP bucket at the edge (`limit_conn`, the auth `limit_req`) and in
the backend (that address is inside the trusted `FORWARDED_ALLOW_IPS`), so one IPv6 client could get all of them `429`
and brute force over IPv6 could not be told apart per IP. Real IPv6 needs `enable_ipv6` with its own subnet on
`tcloud-edge` (frontend compose, Docker `ip6tables`), changed in both repositories together.

## Host firewall

Nginx limits concurrent requests per IP (`limit_conn`: 400 on 443, 20 on 80), but connections that are still in the
TLS handshake, waiting for headers (`client_header_timeout 10s`) or idle in keep-alive (`15s`) are not counted. Each
worker holds 8192 connections, so a single host can still try to fill them. Cap TCP connections per source IP on the
host, before Docker. Docker DNATs published ports in `PREROUTING`, so the rule goes into the `DOCKER-USER` chain and
matches the original port with `conntrack`:

```bash
iptables -I DOCKER-USER -p tcp -m conntrack --ctorigdstport 443 --ctstate NEW \
  -m connlimit --connlimit-above 200 --connlimit-mask 32 -j REJECT --reject-with tcp-reset
iptables -I DOCKER-USER -p tcp -m conntrack --ctorigdstport 80 --ctstate NEW \
  -m connlimit --connlimit-above 50 --connlimit-mask 32 -j REJECT --reject-with tcp-reset
```

nftables equivalent (own table, runs before Docker's `filter` hooks at priority `-1`):

```text
table inet tcloud-edge {
    set conn443 { type ipv4_addr; flags dynamic; }
    set conn80 { type ipv4_addr; flags dynamic; }
    chain forward {
        type filter hook forward priority -1; policy accept;
        ct original proto-dst 443 ct state new add @conn443 { ip saddr ct count over 200 } reject with tcp reset
        ct original proto-dst 80 ct state new add @conn80 { ip saddr ct count over 50 } reject with tcp reset
    }
}
```

The caps count TCP connections, the Nginx limits count requests: a browser sends up to 128 requests at once over one
HTTP/2 connection, so 200 connections are far more than it opens, although Nginx allows 400 requests. Users behind one
NAT share a cap, so raise it if many of them use the site at once. Persist the rules with your distribution's
`iptables-persistent` / `nftables.service`.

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
| certbot: issuance for a name is paused (too many failed attempts in a row) | fix the cause first (DNS of every name, or remove an unused `FLOWER_DOMAIN` and `make up`); then open the Self-Service Portal link from the error in `make logs`, unpause the name and run `docker restart tcloud-certbot`. Fixing DNS alone does not lift the pause |
| HTTPS does not come up | `make logs`: certbot never succeeded (the proxy keeps HTTPS off without a certificate); `docker exec tcloud-nginx ls /etc/nginx/conf.d` shows `*.conf.off` until then |
| `502` on the site | `tcloud-frontend` is down or not on `tcloud-edge` (`docker network inspect tcloud-edge`) |
| `403` on Flower | your IP is not in `FLOWER_ALLOW` |
| proxy exits at start with `05-env-check.sh: ...` | fix the named `.env` value (`DOMAIN`, `FLOWER_DOMAIN`, `FLOWER_ALLOW`) |
| `https://<server IP>/` or another name fails the TLS handshake | expected: only `DOMAIN` and `FLOWER_DOMAIN` are served; port 80 closes unknown names without a reply (`444`) |
| every user shares one IP in backend limits | backend `FORWARDED_ALLOW_IPS` (security.md) |
| config change not applied | `make check` (`nginx -t`), `make reload`; image changes need `make update` |
| `certbot` unhealthy | no certificate after 15 min or it expires within 7 days: renewals fail, see `make logs`; fix the cause, then `docker restart tcloud-certbot` (after an `.env` change `make up`) |

Certificates and the ACME account key live in the `tcloud-nginx_certs` volume; back it up only if you want to avoid a
re-issue (it contains private keys). Let's Encrypt no longer runs OCSP, so stapling is not configured.
