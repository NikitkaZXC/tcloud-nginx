# tcloud-nginx

Public TLS edge for tcloud. One Docker Compose project runs Nginx and Certbot: Nginx terminates HTTPS on ports 80/443 and proxies to the `tcloud-frontend` container, whose own Nginx serves the web app and proxies `/api` to the backend. Certbot issues and renews the Let's Encrypt certificate inside a container; nothing is installed on the host.

```text
client ──443──▶ tcloud-nginx ──tcloud-edge──▶ tcloud-frontend ──tcloud_default──▶ app:8000
                certbot (webroot, renew every 12 h)
```

## Quick start

```bash
cd tcloud-backend && make up      # 1. API, workers, database
cd tcloud-frontend && make up     # 2. web app, creates the tcloud-edge network
cd tcloud-nginx && cp .env.example .env && nano .env && make up   # 3. TLS edge
```

Every step pulls published images, nothing is built on the server; GHCR packages must be public or `docker login ghcr.io` with a `read:packages` token. Backend `.env`: `FORWARDED_ALLOW_IPS=172.31.251.0/24,172.31.250.0/24` (fixed subnets, the default).

Commands: `make up`, `make update`, `make down`, `make logs`, `make check`, `make reload`.

Details, settings, client IP, rate limits and Flower: [docs/deployment.md](docs/deployment.md). Russian: [README.ru.md](README.ru.md).

Do not commit `.env`, certificates or private keys.
