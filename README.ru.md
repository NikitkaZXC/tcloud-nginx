# tcloud-nginx

[![CI](https://github.com/NikitkaZXC/tcloud-nginx/actions/workflows/ci.yml/badge.svg)](https://github.com/NikitkaZXC/tcloud-nginx/actions/workflows/ci.yml)
[![Release](https://img.shields.io/github/v/release/NikitkaZXC/tcloud-nginx)](https://github.com/NikitkaZXC/tcloud-nginx/releases)
[![License: MIT](https://img.shields.io/badge/license-MIT-green.svg)](LICENSE)

[English](README.md) | **Русский**

Внешний TLS-прокси для [tcloud](https://github.com/NikitkaZXC/tcloud-backend), файлового хранилища поверх каналов
Telegram. Один образ, `ghcr.io/nikitkazxc/tcloud-nginx`, работает в двух контейнерах: `proxy` (Nginx, HTTPS на 80/443
перед [tcloud-frontend](https://github.com/NikitkaZXC/tcloud-frontend)) и `certbot` (выпускает и продлевает сертификат
Let's Encrypt). На хост ничего не ставится, на сервере ничего не собирается.

```mermaid
flowchart LR
    client["Браузер"] -- ":80 ACME, редирект<br/>:443 HTTPS" --> proxy["proxy<br/>tcloud-nginx"]
    proxy -- "tcloud-edge" --> frontend["tcloud-frontend:8080<br/>SPA, прокси /api"]
    frontend -- "tcloud_default" --> app["app:8000<br/>tcloud-backend"]
    proxy -. "FLOWER_DOMAIN, allowlist" .-> flower["flower:5555"]
    certbot["certbot<br/>каждые 12 ч"] -- "файлы http-01" --> acme[("acme-challenge")]
    acme --> proxy
    certbot -- "lineage tcloud" --> certs[("certs")]
    certs -- "проверка каждые 2 с:<br/>включить HTTPS, reload" --> proxy
    le["Let's Encrypt"] <--> certbot
```

## Быстрый старт

DNS-запись `A` для `DOMAIN` указывает на сервер (только IPv4, без `AAAA`: docs/deployment.md), порты 80 и 443 открыты. Запуск по порядку:

```bash
cd tcloud-backend && make up                                      # 1. API как `app` в tcloud_default
cd tcloud-frontend && make up                                     # 2. веб-приложение, создаёт tcloud-edge
cd tcloud-nginx && cp .env.example .env && nano .env && make up   # 3. DOMAIN, ACME_EMAIL; HTTPS через секунды
```

На сервере нужны только `docker-compose.prod.yml`, `docker-compose.flower.yml`, `docker-compose.shared.yml`, `Makefile` и
`.env`. Несколько проектов на одном сервере за общим входом: [`SHARED_EDGE=1`](docs/deployment.md#shared-entrance).

## Команды

| Команда | Что делает |
|---|---|
| `make up` | скачать образ и запустить `proxy` и `certbot` |
| `make update` | то же, что `up`: пересоздаёт контейнеры с новым образом |
| `make pull` / `make start` | две половины `make up`: только скачать / запустить изменившееся |
| `make down` | остановить и удалить контейнеры (сертификаты остаются в volume) |
| `make logs` | логи в реальном времени |
| `make build-local` | собрать `:local` из `Dockerfile` и запустить |
| `make check` / `make reload` | `nginx -t` / `nginx -s reload` в запущенном прокси |
| `make test` | сборка, `nginx -t` с тестовыми сертификатами, сквозной ACME-тест с Pebble |
| `make help` | список команд |

## Документация

[docs/](docs/README.md) (на английском): [архитектура](docs/architecture.md) · [развёртывание](docs/deployment.md) ·
[безопасность](docs/security.md)

```
nginx/ шаблоны и сниппеты · scripts/ entrypoint и цикл certbot · tests/ nginx -t и тест с Pebble
```

[Changelog](CHANGELOG.md) · [Security](SECURITY.md) · [MIT License](LICENSE)
