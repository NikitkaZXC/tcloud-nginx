# CLAUDE.md

This file provides guidance to Claude Code when working with code in this repository.

## Project

Public TLS edge for tcloud (`../tcloud-backend` API, `../tcloud-frontend` web UI): Nginx + Certbot in one image,
`ghcr.io/nikitkazxc/tcloud-nginx` (`Dockerfile`: `nginx:1.31.0-alpine` + Alpine `certbot`, `openssl`), run by
`docker-compose.prod.yml` as two containers, `proxy` (`tcloud-nginx`) and `certbot` (`tcloud-certbot`). Start order on a
server: backend, frontend, this repo. Overview in `README.md` (English) with a Russian copy `README.ru.md`; how it works in
`docs/` (English only): `architecture.md`, `deployment.md`, `security.md`, index and development/CI/release notes in
`docs/README.md`. MIT license (`LICENSE`), security policy `SECURITY.md`.

## Navigation

- `graphify-out/` is a local, uncommitted code graph (gitignored). Before writing any code: if
  `graphify-out/graph.json` is missing, build it first (`graphify extract . --code-only && graphify cluster-only .
  --no-label`), only then orient via `graphify-out/GRAPH_REPORT.md`, `graphify query "<question>"`,
  `graphify explain "<Node>"`, `graphify path "A" "B"` (run in the repo root), then grep/Read.
- After code changes refresh it locally with `graphify update .` (`--force` after deletions). Never commit `graphify-out/`.

## Commands

```bash
make up            # pull ghcr.io/nikitkazxc/tcloud-nginx:${NGINX_VERSION:-latest} + up -d (adds docker-compose.flower.yml when FLOWER_DOMAIN is set); never builds
make update        # same as up (recreates containers whose image or env changed)
make pull / start  # the two halves of up; SHARED_EDGE=1 adds docker-compose.shared.yml (no ports, network server-edge)
make down          # stop; certificates stay in the tcloud-nginx_certs volume
make logs          # follow proxy + certbot
make build-local   # docker build -t ghcr.io/nikitkazxc/tcloud-nginx:local . and run it with NGINX_VERSION=local
make check         # nginx -t in the running proxy
make reload        # nginx -s reload in the running proxy
make test          # build :local, tests/config.sh (nginx -t on rendered templates, dummy cert), tests/acme.sh (Pebble e2e, ~40 s)
make help          # list the commands
docker run --rm -v "$PWD:/mnt" -w /mnt koalaman/shellcheck:stable scripts/*.sh tests/*.sh
docker run --rm -v "$PWD:/repo" -w /repo rhysd/actionlint
```

Server needs only `docker-compose.prod.yml`, `docker-compose.flower.yml`, `docker-compose.shared.yml`, `Makefile`, `.env` (from `.env.example`:
`DOMAIN`, `ACME_EMAIL`, `CERTBOT_STAGING`, `ACME_SERVER`, `NGINX_VERSION`, `FLOWER_DOMAIN`, `FLOWER_ALLOW`,
table in `docs/deployment.md`).

CI: `.github/workflows/ci.yml` (push to `main` + PRs, concurrency cancels older runs, read-only token): `lint`
(shellcheck, `docker compose config` with and without the Flower file) and `test` (image build, `tests/config.sh`,
`tests/acme.sh`). Every action is pinned by full commit SHA with a `# vX.Y.Z` comment; get SHAs with
`git ls-remote https://github.com/<owner>/<repo> refs/tags/<tag>`, never invent them.
`Dockerfile` base pinned by digest (`nginx:X.Y.Z-alpine@sha256:…`);
tag and digest are changed together by hand.
Release: release-please (`.github/workflows/release-please.yml`, `release-please-config.json`,
`.release-please-manifest.json`, `release-type: simple`, bumps `version.txt` + `CHANGELOG.md`; version parts are one digit, 1.0.9 → 1.1.0, 1.9.9 → 2.0.0:
the `bump` step picks `release-please-config{,.minor,.major}.json`, change all three together); merging the release PR
tags `vX.Y.Z` and calls `release.yml` (`workflow_call`; also on a manual `v*.*.*` tag) →
`ghcr.io/nikitkazxc/tcloud-nginx:{X.Y.Z,X.Y,latest}`.

## Architecture

- `nginx/default.conf.template`: port 8080, default server (ACME webroot `/var/www/certbot`, `/healthz`, `444`) and a
  `${DOMAIN}` server (ACME, 301 to HTTPS), both `limit_conn perip 20`.
  `nginx/https.conf.template`: 8443 `default_server` with `ssl_reject_handshake on`, then the site for `${DOMAIN}`, one
  `location /` to `tcloud-frontend:8080` (unbuffered, no body limit, `client_body_buffer_size 2m` because it is the HTTP/2 upload window, 1 h timeouts, `limit_conn perip 400`) plus exact
  `= /api/auth/signin` and `= /api/auth/refresh` with `limit_req zone=auth`, and `/s/` + `/api/public/shares/` with
  `error_log … crit` (share tokens never reach the error log; the port-80 `${DOMAIN}` server has the same as a regex); 429 body in the backend format with HSTS,
  nosniff and CSP repeated (a location `add_header` drops the inherited ones). `nginx/flower.conf.template`: rendered by
  `scripts/flower.sh` only when `FLOWER_DOMAIN` is set (lives outside `templates/` so the official envsubst skips it),
  with `conf.d/flower-allow.inc` from `FLOWER_ALLOW`, a port-80 ACME + redirect server, `X-Frame-Options DENY` and CSP
  `frame-ancestors 'none'`. `scripts/env-check.sh` (`/docker-entrypoint.d/05-…`) refuses to start on a bad `DOMAIN`,
  `FLOWER_DOMAIN` (`[a-z0-9.-]`) or `FLOWER_ALLOW` (only IPs/CIDRs, non-empty, no `/0`). `nginx/snippets/http.conf` (zones, TLS protocols/ciphers,
  resolver 127.0.0.11, slow-client timeouts (`client_header_timeout 10s` also bounds the TLS handshake), `$loggable_request`/`$loggable_referer` maps that log share tokens as `***`;
  the `Dockerfile` puts them into the stock `main` log format, replaces `$remote_user` there with `-` (no Basic auth logins in the log) and also sets `worker_connections 8192`,
  `worker_rlimit_nofile 16384`, `keepalive_timeout 15s` in the stock `nginx.conf`), `snippets/tls.conf` (`listen 8443 ssl`, `http2`, certificate paths, HSTS).
- One lineage, `tcloud`: every server uses `/etc/letsencrypt/live/tcloud/`. `scripts/certbot.sh` (`certbot-loop`):
  deletes other lineages, repairs a `tcloud` lineage whose renewal conf lacks `[renewalparams]` (interrupted issuance: partial
  files are removed, a working certificate gets a minimal conf and a forced renewal), forces renewal when the CA in `renewal/tcloud.conf` differs from the wanted one
  (`CERTBOT_STAGING`/`ACME_SERVER`), runs `certbot certonly --webroot --cert-name tcloud --domains DOMAIN[,FLOWER_DOMAIN]
  --keep-until-expiring` (Certbot reissues by itself when the names differ, both ways); every 12 h, 1 h after an error
  (more often and Let's Encrypt pauses the name after 1,152 failures in a row; to retry at once: `docker restart
  tcloud-certbot`, after an `.env` change `make up`).
- `scripts/nginx-tls.sh` (`/docker-entrypoint.d/40-…`): records the certificate state first, then no or empty certificate → `https.conf`/`flower.conf` renamed to
  `*.conf.off`; a background watcher stats `fullchain.pem`/`privkey.pem` every 2 s and on change re-enables them and
  `nginx -s reload`.
- Image runs as `nginx` (uid 101): `user` directive removed, pid in `/tmp`, ports 8080/8443 published as 80/443.
  Compose: both containers `cap_drop: [ALL]`, `no-new-privileges`, `read_only` with tmpfs (`uid=101`) for written paths, volumes `certs` (ro in proxy) and
  `acme-challenge` (ro in proxy), healthchecks (`/healthz`; certbot `openssl x509 -checkend 604800`), `certbot` waits
  for a healthy `proxy`, `restart: unless-stopped`, json-file logs 50 MB × 5.
- Tests: `tests/config.sh` (read-only container, all templates incl. Flower, `nginx -t`, the Flower allowlist answers 403 / lets in, the
  edge's own 429, bad env values refuse to start), `tests/acme.sh` +
  `tests/docker-compose.acme.yml` + `tests/pebble-config.json` (project `tcloud-nginx-test`, network
  `tcloud-nginx-test`, Pebble `ghcr.io/letsencrypt/pebble`, stub frontend; checks first issuance, recovery from an interrupted one, HTTPS switch-on,
  redirect, unknown SNI / no SNI rejected on 443, unknown Host not redirected on 80, key mode `600 nginx`, renewal reload, stale lineage removal, domain change and Flower name add/remove;
  cleans up on exit).

- Shared entrance (`SHARED_EDGE=1`): every server on 8443 also listens on 8444 `ssl proxy_protocol`; client address only from
  `172.31.239.0/24` (network `server-edge`), on 8080 from `X-Real-IP`. A new server needs both listeners and the real-IP lines;
  8443 stays without the PROXY protocol. Test: `tests/shared.sh`. The entrance itself is not part of this repo; keep its
  description neutral, name no other project.

## Cross-repo contract

- `tcloud-frontend` creates network `tcloud-edge` (`172.31.250.0/24`) and runs container `tcloud-frontend` on port 8080 (unprivileged nginx);
  this repo joins `tcloud-edge` as external. Change both repos together.
- WebDAV (`/dav/<storage>/`, Basic auth) needs nothing path-specific here: `location /` filters no methods, forwards all
  headers, streams both ways with no body limit; never add `limit_except` or a method allowlist.
- The backend creates network `tcloud-flower` with only `flower` on it; the Flower overlay joins it as external
  (Flower as `flower:5555`). The edge never joins `tcloud_default` (`172.31.251.0/24`).
- Backend `FORWARDED_ALLOW_IPS=172.31.251.0/24,172.31.250.0/24`, never `*`. The edge overwrites `X-Forwarded-For` with
  `$remote_addr` (never appends), keeps `Host` (backend Origin check), owns HSTS (hides the upstream one) and leaves other
  security headers to the frontend.
- Public DNS is IPv4 only (no `AAAA`): `tcloud-edge` is IPv4-only, so IPv6 clients would all appear as the bridge
  gateway and share one rate-limit bucket (docs/deployment.md).
- Path-specific limits belong to the backend (`RateLimitRule`s) and the frontend nginx (1 MB `/api/` body except
  streaming routes). The edge must not learn upload/download/file paths; only the two stable auth paths (plus the share prefixes `/s/` and `/api/public/shares/` for log redaction only).

## Rules

- Plan first; important decisions go to the owner as multiple-choice questions.
- No code comments except a one-line why; explanations go to `docs/`. README stays short (overview, diagram, quick
  start, commands, links); details in `docs/` (English). Keep `README.md` and `README.ru.md` in sync, and `docs/` and this
  file current; update a doc diagram in the same commit as the flow it shows.
- Never commit `.env`, certificates or private keys (`*.pem`, `*.key` are ignored; `tests/pebble.minica.pem` is fetched
  at test time).
- Verify a change with `make test`, shellcheck and actionlint (commands above); clean up any containers, volumes and
  networks you create, never touch other projects' containers.
- Bump the base image in `Dockerfile` and the test images deliberately; Certbot/OpenSSL versions follow the Alpine base.
- Commits: one-line English Conventional Commits (`feat:`, `fix:`, `docs:`, `ci:`, `!` for breaking); they drive
  release-please, so never bump `version.txt` or edit released `CHANGELOG.md` entries by hand. Add files by path;
  **never push**.
