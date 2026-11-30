# CLAUDE.md

Public TLS edge for tcloud: Nginx + Certbot in one Compose project, in front of the `tcloud-frontend` container. Start order: backend, frontend, this repo.

## Structure

- `docker-compose.prod.yml`: `proxy` (nginx, container `tcloud-nginx`) and `certbot` (container `tcloud-certbot`); named volumes `letsencrypt`, `acme`; external network `tcloud-edge` (172.31.250.0/24, created by the frontend compose).
- `docker-compose.flower.yml`: added by the Makefile when `FLOWER_DOMAIN` is set; joins the backend network and mounts the Flower server.
- `nginx/`: `default.conf.template` (HTTP, ACME, redirect), `https.conf.template` (site), `flower.conf.template`, `snippets/` (http-level limits/TLS, server-level TLS + HSTS).
- `scripts/certbot.sh`: issue/renew loop; `scripts/nginx-tls.sh`: disables HTTPS servers until the cert exists and reloads nginx when it changes; `scripts/flower-allow.sh`: renders `FLOWER_ALLOW`.
- `docs/deployment.md` and `docs/deployment.ru.md`: deployment steps.

## Rules

- Never commit `.env`, certificates or private keys.
- Contract with the frontend: container `tcloud-frontend` on port 80, network `tcloud-edge` with subnet 172.31.250.0/24. Change it in both repos together.
- The edge overwrites `X-Forwarded-For` with the client address (never appends), owns HSTS (hides the upstream one), and leaves other security headers to the frontend.
- Uploads, downloads, archives and thumbnails stay unbuffered, unlimited in body size, with 1 h proxy timeouts and no `limit_req`; keep the regex location in `https.conf.template` in sync with `tcloud-frontend/docker/nginx.conf.template`.
- Backend `FORWARDED_ALLOW_IPS` = `172.31.251.0/24` (fixed `tcloud_default`) + `172.31.250.0/24`; never `*`.
- Keep the English and Russian docs aligned. One-line English commit messages with a conventional prefix. Never push.
