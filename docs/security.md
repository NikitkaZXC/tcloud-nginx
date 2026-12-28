# Security

## TLS

- TLS 1.2 and 1.3 only, ECDHE with AES-GCM or ChaCha20-Poly1305 (`nginx/snippets/http.conf`), server cipher preference
  off (clients pick, all offered suites are strong), shared session cache 10 MB for 1 day, session tickets off.
- HTTP/2 on 443. A catch-all default server on 443 rejects the TLS handshake (`ssl_reject_handshake on`) for any
  SNI other than `DOMAIN`/`FLOWER_DOMAIN` and for clients without SNI (`https://<IP>/`), so scanners never reach the
  site or Flower and the Flower vhost can never become the default.
- Port 80: ACME challenges (any name, so issuance works before the certificate exists), `/healthz`, a `301` to HTTPS
  only for `DOMAIN` and `FLOWER_DOMAIN`; any other `Host` is closed without a reply (`444`).
- Upstream names are resolved by Docker DNS only (`resolver 127.0.0.11`), `server_tokens off`.

## HSTS

`Strict-Transport-Security: max-age=31536000` on every HTTPS response (`always`), no `includeSubDomains`, no preload,
so other subdomains are not forced onto HTTPS. The edge owns HSTS: the frontend's own header is hidden
(`proxy_hide_header`) so it is sent once. Every other security header (CSP, Permissions-Policy, COOP, nosniff) comes
from the frontend Nginx. The edge's own `429` (`@too_many_requests`, which never reaches the frontend) repeats HSTS and
adds `X-Content-Type-Options: nosniff` and `Content-Security-Policy: default-src 'none'; frame-ancestors 'none'`.

## Share tokens in logs

Public share links carry their secret in the path (`/s/<token>`, `/api/public/shares/<token>/...`). The access log keeps
the stock `main` format, but the `Dockerfile` swaps `$request` and `$http_referer` in it for `$loggable_request` and
`$loggable_referer` (two `map`s in `nginx/snippets/http.conf`) that replace that path segment with `***`, as the backend
does in its own logs: `"GET /s/***?path=a HTTP/1.1"`, `"GET /api/public/shares/***/files/x/download HTTP/1.1"`. Every
server (port 80 redirects included) and every other path or field is logged unchanged. `$remote_user` is replaced by
`-` too, so a Basic auth login (WebDAV clients) never reaches the log; `Authorization` is not a log field. `tests/config.sh`
checks both.
The frontend `/s/*` pages send `Referrer-Policy: no-referrer`, so the token does not travel in `Referer` either.

Nginx cannot redact the error log, and lines at `error` level (frontend unreachable, upstream timeout, `limit_conn`)
include `request:`, `upstream:` and `referrer:` in full. So the share paths have their own locations with
`error_log … crit`: `location /s/` and `location /api/public/shares/` on 443 (same `proxy_pass` as `/`) and
`location ~ ^/(s|api/public/shares)/` in the `${DOMAIN}` server on 80 (the redirect). Location matching uses the
normalized URI, so `//s/…` and `/%73/…` land there too. Errors on every other path stay at the stock `notice` level; the
frontend nginx does the same for its share locations. `tests/config.sh` checks that an upstream failure is logged for a
plain path and not for share paths. Left: errors that happen before a location is chosen (malformed request line,
header timeout) still print the request line, so keep treating stderr as sensitive. In the access log percent-encoded
paths (`/%73/<token>`) are not matched by the redaction `map` and are logged as sent.

## Rate limits: edge vs backend

The backend limits by IP and by user in Redis with JSON `429 rate_limited` and `Retry-After`
([tcloud-backend security.md](https://github.com/NikitkaZXC/tcloud-backend/blob/main/docs/security.md#rate-limiting)):
sign-in per IP and per login plus account lockout, refresh per IP, uploads, archives, file reads and every other
signed-in endpoint per user. The frontend Nginx caps JSON bodies at 1 MB except the streaming endpoints. So the edge
does not repeat path-specific rules and does not need to know file, upload or download paths.

| Layer | What it limits |
|---|---|
| edge | per IP: 400 concurrent requests on 443, 20 on 80 (`limit_conn`, one shared zone; over HTTP/2 every open request counts, not the TCP connection, and one browser connection carries up to 128 of them, so a folder full of thumbnails needs far more than a few; WebDAV clients and the web UI share the 443 bucket); slow clients: `client_header_timeout 10s` (also bounds the TLS handshake), `keepalive_timeout 15s`, `client_body_timeout 60s`, `send_timeout 60s` (between reads/writes, so moving transfers are not cut); no body limit, no buffering, 1 h proxy timeouts for every path |
| edge | capacity: `worker_connections 8192` per worker (`worker_rlimit_nofile 16384`, set in the `Dockerfile`); a proxied request uses two (client + upstream), over HTTP/2 only the upstream one plus the shared client connection, so one address can take at most 800 with its 400 requests. Connections not yet in a request are capped only by the host firewall (deployment.md, "Host firewall") |
| edge | `POST /api/auth/signin` and `/api/auth/refresh` (exact locations): 30/min per IP, burst 20, so brute force stays bounded even when the backend fails open (Redis down) |
| frontend nginx | `client_max_body_size 1m` on `/api/` except uploads, sessions and storage photos; `/dav` unlimited (streaming) |
| backend | everything else: `SIGNIN_IP`, `SIGNIN_LOGIN`, `REFRESH_IP`, `UPLOAD_USER`, `FILE_READ_USER`, `API_USER`, ... and the body limit middleware |

The edge auth limit is looser than the backend's (`SIGNIN_IP` 20/min, `REFRESH_IP` 60/min, the edge burst covers the
difference) so normal clients see the backend's `429`. When the edge answers itself, it uses the backend format: `429`,
`Retry-After: 60`, `{"error":{"code":"rate_limited","message":"Too many requests","retry_after":60}}`, which the
frontend handles like any other rate limit.

## Client IP

The edge replaces `X-Forwarded-For` with the TCP peer address (`$remote_addr`), never appends, so a client cannot
inject an address. The frontend Nginx appends the edge address (in `172.31.250.0/24`), the API sees the frontend as the
peer (in `172.31.251.0/24`). uvicorn walks the header from the right, skipping trusted hops, so the backend `.env` must
trust both fixed subnets:

```text
FORWARDED_ALLOW_IPS=172.31.251.0/24,172.31.250.0/24
```

`172.31.251.0/24` is `tcloud_default` (backend compose), `172.31.250.0/24` is `tcloud-edge` (frontend compose). This is
the backend default. Never `*`: any client could then pick its IP and dodge the IP limits. Without it every client
shares one IP in the backend limits.

With `SHARED_EDGE=1` ([deployment.md](deployment.md#shared-entrance)) the TCP peer is the shared entrance. Port 8444 takes the
client address from the PROXY protocol, port 8080 from `X-Real-IP`, both only from the subnet of the network `server-edge`,
`172.31.239.0/24`; for any other peer the address of the connection stays. `$remote_addr` is then the client everywhere:
limits, logs, `X-Forwarded-For`. Containers of `server-edge` could name any address, so only entrances and proxies belong
there. Port 8443 never reads the PROXY protocol. `tests/shared.sh` checks all of this.

## Containers, keys, files

- Both containers run as `nginx` (uid 101), not root: Nginx listens on 8080/8443 (published as 80/443), Certbot uses
  its default directories owned by that user. Root filesystems are read-only, writable paths are tmpfs; all
  capabilities are dropped and `no-new-privileges` is set.
- With Flower the proxy joins only the dedicated network `tcloud-flower`, never the backend's `tcloud_default`: an RCE
  in the edge does not get a network path to Postgres, Redis, RabbitMQ or ClamAV.
- The base image is pinned by digest and updated by hand.
- The proxy mounts the certificate and webroot volumes read-only; only certbot writes them.
- Certbot writes private keys with mode `600` owned by uid 101 (checked by the Pebble test); no other user in either
  container can read them. Keys never leave the `tcloud-nginx_certs` volume; `.env`, `*.pem` and `*.key` are
  git-ignored.
- Certbot has no published ports and only the default network; it cannot reach the frontend or the backend.

## Flower allowlist

Flower is served only when `FLOWER_DOMAIN` is set. `FLOWER_ALLOW` (comma-separated IPs/CIDRs) becomes `allow ...;`
lines followed by `deny all;`. Matching uses the TCP peer address, not headers. `scripts/env-check.sh` refuses to start
the proxy when the list is empty, contains anything but IPs/CIDRs (`all`, `*`, `;`) or a `/0` prefix (`0.0.0.0/0`,
`::/0`). Flower's own basic auth (`FLOWER_USER`/`FLOWER_PASSWORD`) stays on top. The Flower vhost sends
`X-Frame-Options: DENY` and `Content-Security-Policy: frame-ancestors 'none'`, so it cannot be framed for clickjacking
of its control buttons.
