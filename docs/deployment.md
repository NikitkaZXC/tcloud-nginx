# Production deployment

This project adds an HTTPS edge proxy in front of the frontend container. The frontend keeps its own Nginx configuration, which serves the React app and proxies `/api` to the backend.

## Layout and prerequisites

Keep the three repositories as siblings:

```text
/opt/tcloud/
├── tcloud-backend/
├── tcloud-frontend/
└── tcloud-nginx/
```

The backend must be running first. Its Compose project is named `tcloud`, so the network is normally `tcloud_default`. The frontend service joins that network and reaches the API at `http://app:8000`.

Before starting:

1. Point an `A` record for the site domain to the VPS IPv4 address. Add an `AAAA` record only when IPv6 is configured on the VPS.
2. Allow inbound TCP ports `80` and `443` in the VPS provider firewall. Keep SSH access on port `22`.
3. Make sure no other service already owns ports `80` and `443`.
4. Install Certbot on the Ubuntu host if it is not installed: `sudo snap install --classic certbot`.

## Configure and start the HTTP bootstrap

From this repository, create the local settings file:

```bash
cp .env.example .env
nano .env
mkdir -p acme-webroot
```

Set `DOMAIN` to the public site hostname, `ACME_EMAIL` to an email you control, and `NGINX_TEMPLATE=bootstrap.conf.template`. Do not put application credentials in this file.

The backend must trust the frontend container as its reverse proxy. On the VPS, inspect the backend network:

```bash
sudo docker network inspect tcloud_default
```

In `/opt/tcloud/tcloud-backend/.env`, set `FORWARDED_ALLOW_IPS` to the `Subnet` shown under `IPAM` for that network. Never set it to `*`. Recreate the API service after changing the value:

```bash
cd /opt/tcloud/tcloud-backend
sudo docker compose -f docker-compose.prod.yml up -d app
```

Return to `tcloud-nginx` and build/start the frontend and HTTP proxy:

```bash
cd /opt/tcloud/tcloud-nginx
make up
```

The HTTP proxy serves the ACME challenge path and forwards other requests to the frontend. Verify that `http://DOMAIN` reaches the site before requesting a certificate.

## Issue the certificate and enable HTTPS

Issue a Let's Encrypt certificate using the mounted webroot:

```bash
make issue-cert
```

After Certbot succeeds, edit `.env` and set:

```text
NGINX_TEMPLATE=production.conf.template
```

Recreate only the proxy so it mounts the TLS configuration:

```bash
sudo docker compose -f docker-compose.prod.yml up -d --force-recreate proxy
make proxy-check
```

Open `https://DOMAIN`. The TLS proxy redirects regular HTTP requests to HTTPS and continues serving the ACME challenge on port 80.

## Automatic certificate renewal

Install the deploy hook that reloads Nginx after a successful certificate renewal:

```bash
make install-renew-hook
make renew-check
```

Certbot's system timer handles future renewal attempts. Keep the host's `/etc/letsencrypt` directory backed up securely; it contains the TLS private key.

## Operations

```bash
make logs
make proxy-check
make proxy-reload
make down
```

The edge proxy preserves `Host`, forwards `X-Forwarded-For` and `X-Forwarded-Proto`, disables response compression and proxy buffering, allows large bodies, and uses long timeouts. Keep the frontend's own Nginx configuration intact; it has the API-specific upload and download handling.

Back up the backend PostgreSQL database, its `.env` encryption keys, `certs/`, and Telegram session volume. The backend's [backup and restore guide](https://github.com/NikitkaZXC/tcloud-backend/blob/main/docs/deployment.md#backups-and-restore) explains which files and keys are essential.
