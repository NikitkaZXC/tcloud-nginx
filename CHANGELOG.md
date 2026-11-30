# Changelog

## Unreleased

- Run everything in containers: Certbot issues and renews the certificate (webroot, every 12 h, `CERTBOT_STAGING` toggle); Nginx starts on HTTP before the certificate exists and enables HTTPS and reloads on its own when the certificate appears or changes.
- Remove the frontend service: the edge proxies to the `tcloud-frontend` container on the external `tcloud-edge` network, started from the frontend repository.
- Harden TLS: HTTP/2, TLS 1.2/1.3 with modern ciphers, session cache, HSTS (one year, no preload) set only by the edge.
- Add rate limits on sign-in/refresh and `/api/`, a per-IP connection limit, JSON 429 responses and slow-client timeouts; uploads, downloads, archives and thumbnails are not rate-limited and keep streaming with 1 h timeouts.
- Overwrite a client-supplied `X-Forwarded-For` at the edge so the backend sees the real client IP.
- Add optional Flower on `FLOWER_DOMAIN` with an IP allowlist (`FLOWER_ALLOW`).
- Replace the host Certbot scripts and bootstrap template with `make up`/`update`/`down`/`logs`/`check`/`reload`.
