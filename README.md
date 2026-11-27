# tcloud-nginx

Production deployment layer for the sibling `tcloud-backend` and `tcloud-frontend` repositories. It builds the frontend from `../tcloud-frontend` and runs an edge Nginx container for TLS in front of the frontend's own Nginx.

The edge proxy preserves the request host and forwarded client information, allows streaming uploads, and serves ACME HTTP-01 challenges. The backend API, database, broker, cache, and workers remain on the backend Docker network.

Start with [the deployment guide](docs/deployment.md). Russian instructions are in [README.ru.md](README.ru.md) and [docs/deployment.ru.md](docs/deployment.ru.md).

Do not commit `.env`, certificates, private keys, or application data.
