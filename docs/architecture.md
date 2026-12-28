# Architecture

## Image

`Dockerfile`: `nginx:1.31.0-alpine` + Alpine `certbot` and `openssl`. One image for both containers, so Nginx and
Certbot always come from one tested release. Baked in, no config bind mounts on the server:

| Path in the image | Source | Role |
|---|---|---|
| `/etc/nginx/templates/default.conf.template` | `nginx/default.conf.template` | HTTP on 8080: default server (ACME webroot, `/healthz`, `444`) and `${DOMAIN}` (ACME, redirect to HTTPS) |
| `/etc/nginx/templates/https.conf.template` | `nginx/https.conf.template` | 8443 default server rejecting unknown SNI, the site (`server_name ${DOMAIN}`) |
| `/etc/nginx/flower.conf.template` | `nginx/flower.conf.template` | Flower site (and its port-80 redirect), rendered only when `FLOWER_DOMAIN` is set |
| `/etc/nginx/snippets/http.conf`, `tls.conf` | `nginx/snippets/` | http-level limits, TLS, timeouts; server-level listen, certificate, HSTS |
| `/docker-entrypoint.d/05-env-check.sh` | `scripts/env-check.sh` | refuses to start on a bad `DOMAIN`, `FLOWER_DOMAIN` or `FLOWER_ALLOW` |
| `/docker-entrypoint.d/25-flower.sh` | `scripts/flower.sh` | renders `flower.conf` and the `FLOWER_ALLOW` allowlist |
| `/docker-entrypoint.d/40-nginx-tls.sh` | `scripts/nginx-tls.sh` | keeps HTTPS off until the certificate exists, starts the certificate watcher |
| `/usr/local/bin/certbot-loop` | `scripts/certbot.sh` | issue/renew loop |

The image runs as `nginx` (uid 101). The `Dockerfile` edits the stock `nginx.conf`: no `user` directive, pid in `/tmp`,
`worker_connections 8192` (stock 1024), `worker_rlimit_nofile 16384`, `keepalive_timeout 15s` (stock 65), and the
redacted log variables. Nginx listens on 8080/8443, Compose publishes them as 80/443; 8444 is
for a shared entrance and is never published.

## Containers and networks

`docker-compose.prod.yml` (project `tcloud-nginx`):

| Service | Container | Command | Volumes | Network |
|---|---|---|---|---|
| `proxy` | `tcloud-nginx` | the image default (official entrypoint, then `nginx`) | `certs` ro, `acme-challenge` ro | `tcloud-edge` |
| `certbot` | `tcloud-certbot` | `certbot-loop` | `certs`, `acme-challenge` | default (internet only) |

Both are `read_only` with tmpfs for the paths they write (`/tmp`, `/etc/nginx/conf.d`, `/var/cache/nginx` for the
proxy; `/tmp`, `/var/lib/letsencrypt`, `/var/log/letsencrypt` for certbot), `restart: unless-stopped`, json-file logs
50 MB × 5 like the backend, `cap_drop: [ALL]` and `no-new-privileges` (the image runs as uid 101 on unprivileged ports,
so it needs no capabilities). `certbot` starts after `proxy` is healthy.

- `tcloud-edge` (`172.31.250.0/24`) is external: `tcloud-frontend` creates it. The proxy reaches `tcloud-frontend:8080` (the frontend runs the unprivileged nginx image).
- `docker-compose.flower.yml` (added by the Makefile when `FLOWER_DOMAIN` is set) passes `FLOWER_DOMAIN` and
  `FLOWER_ALLOW` to the proxy and joins it to the external network `tcloud-flower` (created by the backend compose,
  only `flower` is on it) to reach `flower:5555`; the edge is never on `tcloud_default`, so the datastores are not
  reachable from it.
- `docker-compose.shared.yml` (added by the Makefile when `SHARED_EDGE=1`) removes the published ports and joins the
  external network `server-edge` as `tcloud-nginx`: a shared entrance of the server passes connections to port 8444, which
  has the same servers as 8443 but reads the client address from the PROXY protocol (deployment.md, "Shared entrance").
- Upstreams are variables resolved through Docker DNS (`resolver 127.0.0.11 valid=10s`), so the proxy starts even
  when the frontend or Flower is down and follows their restarts.

## Request path

```mermaid
sequenceDiagram
    participant B as Browser
    participant E as proxy (tcloud-nginx)
    participant F as tcloud-frontend nginx
    participant A as app (FastAPI)
    B->>E: :80 any path
    E-->>B: 301 https://DOMAIN/path (ACME files from the webroot, unknown Host: 444)
    B->>E: :443 TLS, HTTP/2 (unknown SNI: handshake rejected)
    E->>F: HTTP/1.1, Host kept, X-Forwarded-For = client, X-Forwarded-Proto = https
    F->>A: /api/* (X-Forwarded-For + edge address)
    A-->>F: response (streamed)
    F-->>E: + security headers
    E-->>B: + HSTS, unbuffered
```

The edge knows only two paths, `/api/auth/signin` and `/api/auth/refresh` (an IP rate limit, security.md). Everything
else, uploads and downloads included, goes through one `location /` with no request or response buffering, no body
size limit and 1 h proxy timeouts; per-path body limits live in the frontend Nginx and the backend. That includes the
backend's WebDAV drives (`/dav/<storage>/`, Basic auth): no `limit_except` or method filter anywhere, so `PROPFIND`,
`PROPPATCH`, `MKCOL`, `MOVE`, `COPY`, `LOCK`, `UNLOCK` pass like `GET`/`PUT`, and every request header (`Authorization`,
`Depth`, `Destination`, `Overwrite`, `Lock-Token`, `If`, `Timeout`, `Range`) is forwarded unchanged; large `PUT`s stream
(no request buffering) and `Range` downloads come back unbuffered. `/dav/` gets no location of its own: the shared
`limit_conn perip 400` already covers a WebDAV client's parallel connections (Finder, Explorer, rclone use a handful)
next to the web UI, and brute force over Basic auth is the backend's per-IP/per-login limit (security.md).

`client_body_buffer_size 2m` sets the upload speed: without request buffering Nginx offers an HTTP/2 client only this
much window per stream, so one upload sends at most one buffer per round trip. A 64 MiB `PUT` at 50 ms went from
1.1 MB/s with the default buffer to 24-28 MB/s. The buffer is allocated per request with a body, not per connection, and is never larger than a
declared `Content-Length`: requests without a body get none and small JSON bodies stay small. The worst case is 2 MiB
for each of the 400 parallel requests `limit_conn` allows one IP. Nothing is written to disk, so the tmpfs mounts do not
grow.

## Certificate lifecycle

There is exactly one lineage, `tcloud`: `/etc/letsencrypt/live/tcloud/{fullchain,privkey}.pem`, whatever the domain.
Nginx always points at it, so a domain change can never leave Nginx on an old lineage.

```mermaid
flowchart TD
    start["certbot-loop starts<br/>(proxy healthy)"] --> clean["delete every lineage except tcloud"]
    clean --> conf{"renewal/tcloud.conf<br/>complete?"}
    conf -- "yes" --> server
    conf -- "no, certificate works" --> rebuild["write a minimal conf"] --> force
    conf -- "no certificate or partial files" --> wipe["remove the tcloud files"] --> run
    server{"renewal conf server<br/>= wanted CA?"}
    server -- "no (staging ↔ prod, ACME_SERVER)" --> force["--force-renewal"]
    server -- "yes / first run" --> run
    force --> run["certbot certonly --webroot --cert-name tcloud<br/>-d DOMAIN[,FLOWER_DOMAIN] --keep-until-expiring"]
    run -- "ok" --> sleep12["sleep 12 h"]
    run -- "error" --> sleep1["sleep 1 h"]
    sleep12 --> clean
    sleep1 --> clean
```

- Names: `--cert-name tcloud` with `--domains` makes Certbot reissue whenever the configured names differ from the
  lineage, in both directions (a new `DOMAIN`, `FLOWER_DOMAIN` added or removed); otherwise `--keep-until-expiring`
  renews only within 30 days of expiry.
- CA: `ACME_SERVER` (default Let's Encrypt production), or the Let's Encrypt staging directory with
  `CERTBOT_STAGING=1`. When the CA differs from the one in `renewal/tcloud.conf`, the next run forces a new
  certificate, so switching staging off needs no manual step.
- Retry: 1 h after an error, because Let's Encrypt [limits failures](https://letsencrypt.org/docs/rate-limits/) per
  name and account: 5 failed authorizations an hour, and after 1,152 consecutive ones (one is forgiven per day) the name
  is paused until someone unpauses it. Hourly attempts reach the pause in about 50 days, longer than the 30-day renewal
  window; every 10 minutes would take about 10. All names share one certificate, so one broken name (such as a
  `FLOWER_DOMAIN` without DNS) stops the renewal of all of them.
- Stale lineages (left by older layouts or a manual `certbot` run) are deleted at every run.
  When `certbot delete` cannot read a broken one, its files are removed directly.
- Interrupted first issuance: Certbot creates an empty `renewal/tcloud.conf` first and fills it last, so a full disk or
  a kill in between leaves a lineage it considers broken; it would then issue into `live/tcloud-0001`, which Nginx never
  reads. Before each run the loop checks that the conf has its last section, `[renewalparams]`. If not, partial files are removed and
  the certificate is issued again; a complete, unexpired certificate is never removed: the loop writes a conf that
  points at it and forces a renewal in place, so it is served until the new one is saved.
- `DOMAIN`, `FLOWER_DOMAIN`, `CERTBOT_STAGING`, `ACME_SERVER` changes in `.env` take effect on `make up` (Compose
  recreates the containers whose environment changed; the loop runs at start).

## HTTPS switch-on and reload

`40-nginx-tls.sh` runs in the entrypoint before Nginx starts:

1. no `live/tcloud/fullchain.pem` yet, or an empty one: `https.conf` and `flower.conf` are renamed to `*.conf.off`, Nginx starts with
   HTTP only (ACME and the redirect work);
2. a background watcher checks the inode and mtime of `fullchain.pem` and `privkey.pem` every 2 s; on any change it
   re-enables the `*.conf.off` files and runs `nginx -s reload` (graceful, no dropped connections).

So HTTPS comes up about 2 s after the first issuance, and every renewal or reissue is picked up the same way. Polling
two `stat` calls is used instead of inotify: it works on any volume driver and needs no extra package. If a reload
fails (Nginx keeps the old config), the watcher retries on the next change.

## Health

- `proxy`: `wget http://127.0.0.1:8080/healthz` (200, no access log), every 30 s.
- `certbot`: `openssl x509 -checkend 604800` on the served certificate: unhealthy when there is no certificate after
  the 15 min start period or it expires within 7 days, which means renewals are failing (`make logs`).
