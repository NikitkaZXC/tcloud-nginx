# tcloud-nginx

Внешний TLS-прокси для tcloud. Один Docker Compose-проект запускает Nginx и Certbot: Nginx принимает HTTPS на портах 80/443 и проксирует запросы в контейнер `tcloud-frontend`, чей встроенный Nginx отдаёт веб-приложение и проксирует `/api` в бэкенд. Certbot выпускает и продлевает сертификат Let's Encrypt в контейнере; на хост ничего не ставится.

```text
client ──443──▶ tcloud-nginx ──tcloud-edge──▶ tcloud-frontend ──tcloud_default──▶ app:8000
                certbot (webroot, продление каждые 12 ч)
```

## Быстрый старт

```bash
cd tcloud-backend && make up      # 1. API, воркеры, база
cd tcloud-frontend && make up     # 2. веб-приложение, создаёт сеть tcloud-edge
cd tcloud-nginx && cp .env.example .env && nano .env && make up   # 3. TLS-прокси
```

Каждый шаг скачивает готовые образы, на сервере ничего не собирается; пакеты GHCR должны быть публичными, иначе `docker login ghcr.io` с токеном `read:packages`. `.env` бэкенда: `FORWARDED_ALLOW_IPS=172.31.251.0/24,172.31.250.0/24` (фиксированные подсети, значение по умолчанию).

Команды: `make up`, `make update`, `make down`, `make logs`, `make check`, `make reload`.

Подробности, настройки, IP клиента, лимиты запросов и Flower: [docs/deployment.ru.md](docs/deployment.ru.md). English: [README.md](README.md).

Не добавляй в Git `.env`, сертификаты и приватные ключи.
