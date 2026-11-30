# Развёртывание на проде

Всё работает в Docker; на хосте нужны только Docker с плагином Compose и `make`. Держи три репозитория рядом, например в `/opt/tcloud/`.

## Перед началом

1. DNS: запись `A` для `DOMAIN` (и для `FLOWER_DOMAIN`, если используется) на адрес сервера. `AAAA` добавляй только если на сервере работает IPv6.
2. Firewall: открой TCP `80` и `443`; другие сервисы на хосте не должны их занимать.
3. `.env` бэкенда (`tcloud-backend/.env`, из `make env`): оставь `FORWARDED_ALLOW_IPS=172.31.251.0/24,172.31.250.0/24` (см. [IP клиента](#ip-клиента)).
4. Образы: `make up` бэкенда и фронтенда скачивают их из GHCR и ничего не собирают на сервере. Пакеты GHCR должны быть публичными, иначе один раз выполни `docker login ghcr.io` с токеном GitHub с правом `read:packages`.

## Запуск в три шага

```bash
cd /opt/tcloud/tcloud-backend && make up
cd /opt/tcloud/tcloud-frontend && make up
cd /opt/tcloud/tcloud-nginx
cp .env.example .env
nano .env
make up
```

`.env`:

| Переменная | Значение |
|---|---|
| `DOMAIN` | Публичный домен сайта. |
| `ACME_EMAIL` | Почта аккаунта Let's Encrypt. |
| `CERTBOT_STAGING` | `1` — тестовый CA Let's Encrypt (недоверенный сертификат, для проверки); `0` — боевой. |
| `FLOWER_DOMAIN` | Необязательный домен Flower; пусто — Flower выключен. |
| `FLOWER_ALLOW` | IP/CIDR через запятую, которым разрешён Flower, например `203.0.113.10/32,198.51.100.0/24`. |
| `BACKEND_NETWORK` | Docker-сеть бэкенда для Flower, по умолчанию `tcloud_default`. |

При первом запуске сертификата ещё нет: Nginx работает по HTTP (ACME challenge и редирект на HTTPS), HTTPS выключен. Контейнер `certbot` через несколько секунд получает сертификат через общий webroot; в течение минуты Nginx сам включает HTTPS и перезагружается. Следи через `make logs`. Неудачная попытка повторяется каждые 10 минут.

Для проверки сначала поставь `CERTBOT_STAGING=1`. Чтобы потом получить настоящий сертификат, удали тестовый: `make down`, `docker volume rm tcloud-nginx_letsencrypt`, `CERTBOT_STAGING=0`, `make up`.

## Продление

`certbot` каждые 12 часов запускает `certbot certonly --keep-until-expiring`, который продлевает сертификат, когда до истечения меньше 30 дней. Nginx раз в минуту проверяет сертификат и перезагружается, если он изменился. Сертификаты лежат в volume `tcloud-nginx_letsencrypt`; сохраняй его резервную копию, если не хочешь перевыпускать, там приватный ключ. Let's Encrypt больше не поддерживает OCSP, поэтому OCSP stapling не настроен.

## Команды

```bash
make up       # скачать образы и запустить
make update   # скачать образы и пересоздать контейнеры (применяет и изменения конфигов)
make down
make logs
make check    # nginx -t
make reload   # nginx -s reload
```

Версии релизов: версия фронтенда задаётся в репозитории `tcloud-frontend`, версия бэкенда — `TCLOUD_VERSION=X.Y.Z` в `tcloud-backend/.env` (по умолчанию `latest`). Здесь закреплены `nginx:1.30.8-alpine` и `certbot/certbot:v5.10.0`.

## Что делает внешний прокси

- TLS 1.2/1.3 с современными шифрами ECDHE AEAD, HTTP/2, общий кеш сессий, без session tickets.
- `Strict-Transport-Security: max-age=31536000` (без `includeSubDomains` и preload). Прокси скрывает HSTS фронтенда, чтобы заголовок был один; остальные заголовки безопасности ставит Nginx фронтенда.
- Лимиты запросов на IP клиента, ответ `429 {"detail":"Too many requests"}`:
  - `POST /api/auth/signin` и `/api/auth/refresh`: 10 в минуту, burst 10;
  - остальные `/api/`: 20 в секунду, burst 200;
  - загрузки (`/api/uploads`, `/api/uploads/sessions/{id}`), скачивания и превью (`/api/files/{id}/download|thumb`), архивы (`/api/tasks/{id}/archive`) и фото хранилищ: без лимита частоты;
  - не больше 100 одновременных соединений/потоков на IP.
- Без ограничения размера тела, без буферизации запросов и ответов, таймауты прокси 1 ч. Медленных клиентов отсекают `client_header_timeout 15s`, `client_body_timeout 60s` и `send_timeout 60s`; последние два считаются между чтениями/записями, поэтому длинные передачи с движением данных не обрываются.
- `Host` и `X-Forwarded-Proto` передаются; `X-Forwarded-For` заменяется адресом клиента, поэтому клиент не может подставить чужой IP.

## IP клиента

Цепочка: внешний Nginx → Nginx `tcloud-frontend` → `app`. Внешний прокси отправляет `X-Forwarded-For: <клиент>`, фронтенд добавляет адрес прокси (из `172.31.250.0/24`, сеть `tcloud-edge`), а app видит фронтенд как отправителя в сети бэкенда. uvicorn читает `X-Forwarded-For` справа и пропускает доверенные адреса, поэтому доверять нужно обеим сетям. В `tcloud-backend/.env`:

```text
FORWARDED_ALLOW_IPS=172.31.251.0/24,172.31.250.0/24
```

Обе подсети фиксированы: `172.31.251.0/24` — сеть бэкенда `tcloud_default`, `172.31.250.0/24` — `tcloud-edge`. Это значение по умолчанию в `.env.exemple` и compose бэкенда. Никогда не используй `*`.

## Flower

Задай `FLOWER_DOMAIN` и `FLOWER_ALLOW` в `.env` и выполни `make update`. Makefile добавит `docker-compose.flower.yml`: прокси подключится к сети бэкенда и будет отдавать `https://FLOWER_DOMAIN`, проксируя на `flower:5555` с заголовками WebSocket; адреса вне `FLOWER_ALLOW` получают 403, остальным всё равно нужен вход Flower (`FLOWER_USER`/`FLOWER_PASSWORD` бэкенда). Certbot добавит `FLOWER_DOMAIN` в тот же сертификат. Обычные команды `docker compose` запускай с обоими `-f` или используй Makefile.
