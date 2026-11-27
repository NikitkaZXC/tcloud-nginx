# CLAUDE.md

Deployment repository for the sibling `tcloud-backend` and `tcloud-frontend` projects.

## Structure

- `docker-compose.prod.yml`: frontend build plus public TLS edge proxy.
- `nginx/`: HTTP bootstrap and production TLS templates.
- `scripts/`: Certbot issuance and renewal-hook helpers.
- `docs/deployment.md` and `docs/deployment.ru.md`: deployment steps.

## Rules

- Never commit `.env`, TLS certificates/private keys, backend secrets, Telegram sessions, or application data.
- Preserve the frontend's built-in Nginx API proxy. The edge proxy must preserve `Host`, forward client IP/protocol, allow streaming uploads, disable proxy buffering and gzip, and use long timeouts.
- Set backend `FORWARDED_ALLOW_IPS` to the frontend's subnet on the backend Docker network; never use `*`.
- Keep the English and Russian deployment guides aligned when changing startup or certificate-renewal steps.
- Use one-line English commit messages with a conventional prefix. Never push.
