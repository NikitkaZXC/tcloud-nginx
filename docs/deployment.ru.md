# Развёртывание на проде

Этот проект ставит внешний Nginx с HTTPS перед контейнером фронтенда. Встроенный Nginx фронтенда продолжает отдавать React-приложение и проксировать `/api` в бэкенд.

## Структура и требования

На VPS держи репозитории рядом:

```text
/opt/tcloud/
├── tcloud-backend/
├── tcloud-frontend/
└── tcloud-nginx/
```

Сначала запусти бэкенд. Его Compose-проект называется `tcloud`, поэтому сеть обычно называется `tcloud_default`. Фронтенд подключится к ней и будет обращаться к API по адресу `http://app:8000`.

Перед запуском:

1. Создай DNS-запись `A` для домена сайта на IPv4-адрес VPS. Запись `AAAA` добавляй только при настроенном IPv6.
2. В firewall провайдера разреши входящие TCP-порты `80` и `443`. SSH оставь на порту `22`.
3. Убедись, что порты `80` и `443` не заняты другими сервисами.
4. Если Certbot ещё не установлен на Ubuntu, установи его: `sudo snap install --classic certbot`.

## Настройка и запуск HTTP для получения сертификата

Из папки этого репозитория создай локальный файл настроек:

```bash
cp .env.example .env
nano .env
mkdir -p acme-webroot
```

Укажи в `DOMAIN` домен сайта, в `ACME_EMAIL` — рабочую почту, а `NGINX_TEMPLATE` оставь равным `bootstrap.conf.template`. Не помещай сюда пароли приложения.

Бэкенд должен доверять фронтенду как reverse proxy. На VPS посмотри подсеть сети бэкенда:

```bash
sudo docker network inspect tcloud_default
```

В `/opt/tcloud/tcloud-backend/.env` установи `FORWARDED_ALLOW_IPS` в значение `Subnet` из раздела `IPAM`. Не используй `*`. После изменения пересоздай сервис API:

```bash
cd /opt/tcloud/tcloud-backend
sudo docker compose -f docker-compose.prod.yml up -d app
```

Вернись в `tcloud-nginx` и собери/запусти фронтенд и HTTP-прокси:

```bash
cd /opt/tcloud/tcloud-nginx
make up
```

HTTP-прокси отдаёт ACME challenge, остальные запросы направляет на фронтенд. Перед выпуском сертификата проверь, что `http://DOMAIN` открывает сайт.

## Выпуск сертификата и включение HTTPS

Выпусти сертификат Let's Encrypt через общий webroot:

```bash
make issue-cert
```

После успешного выпуска открой `.env` и замени значение:

```text
NGINX_TEMPLATE=production.conf.template
```

Пересоздай только proxy, чтобы подключилась TLS-конфигурация:

```bash
sudo docker compose -f docker-compose.prod.yml up -d --force-recreate proxy
make proxy-check
```

Открой `https://DOMAIN`. Обычные HTTP-запросы перенаправляются на HTTPS, ACME challenge остаётся доступным на порту 80.

## Автоматическое продление сертификата

Установи deploy-hook, который перечитывает сертификат после успешного продления:

```bash
make install-renew-hook
make renew-check
```

Дальше продлением занимается системный таймер Certbot. Надёжно сохраняй резервную копию `/etc/letsencrypt`: там лежит приватный TLS-ключ.

## Управление

```bash
make logs
make proxy-check
make proxy-reload
make down
```

Внешний прокси сохраняет `Host`, передаёт `X-Forwarded-For` и `X-Forwarded-Proto`, отключает сжатие ответов и буферизацию прокси, разрешает большие тела запросов и использует длинные таймауты. Не заменяй Nginx фронтенда общим шаблоном: там настроена обработка загрузок и скачиваний API.

Резервируй базу PostgreSQL бэкенда, его ключи шифрования из `.env`, каталог `certs/` и volume Telegram-сессий. В [инструкции бэкенда по резервным копиям](https://github.com/NikitkaZXC/tcloud-backend/blob/main/docs/deployment.md#backups-and-restore) описано, что необходимо сохранить.
