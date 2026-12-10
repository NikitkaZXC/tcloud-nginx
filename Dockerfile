FROM nginx:1.31.0-alpine@sha256:2f07d83bf561b506400dc183b1b2003803e39efbd22451f848adaba14d28c7c7

LABEL org.opencontainers.image.source="https://github.com/NikitkaZXC/tcloud-nginx" \
      org.opencontainers.image.licenses="MIT"

RUN apk add --no-cache certbot openssl && \
    rm /etc/nginx/conf.d/default.conf && \
    sed -i -e '/^user /d' -e 's,^pid .*,pid /tmp/nginx.pid;,' -e 's,"$request","$loggable_request",' -e 's,"$http_referer","$loggable_referer",' -e 's,$remote_user,-,' \
        -e 's,worker_connections .*,worker_connections 8192;,' -e '/^worker_processes /a worker_rlimit_nofile 16384;' \
        -e 's,keepalive_timeout .*,keepalive_timeout 15s;,' /etc/nginx/nginx.conf && \
    grep -q '"$loggable_request"' /etc/nginx/nginx.conf && grep -q '"$loggable_referer"' /etc/nginx/nginx.conf && ! grep -q remote_user /etc/nginx/nginx.conf && \
    grep -q 'worker_connections 8192;' /etc/nginx/nginx.conf && grep -q '^worker_rlimit_nofile 16384;' /etc/nginx/nginx.conf && \
    grep -q 'keepalive_timeout 15s;' /etc/nginx/nginx.conf && \
    mkdir -p /etc/letsencrypt /var/lib/letsencrypt /var/log/letsencrypt /var/www/certbot && \
    chown -R nginx:nginx /etc/nginx/conf.d /var/cache/nginx /etc/letsencrypt /var/lib/letsencrypt /var/log/letsencrypt /var/www/certbot

COPY nginx/default.conf.template nginx/https.conf.template /etc/nginx/templates/
COPY nginx/flower.conf.template /etc/nginx/flower.conf.template
COPY nginx/snippets /etc/nginx/snippets
COPY --chmod=755 scripts/env-check.sh /docker-entrypoint.d/05-env-check.sh
COPY --chmod=755 scripts/flower.sh /docker-entrypoint.d/25-flower.sh
COPY --chmod=755 scripts/nginx-tls.sh /docker-entrypoint.d/40-nginx-tls.sh
COPY --chmod=755 scripts/certbot.sh /usr/local/bin/certbot-loop

USER nginx

EXPOSE 8080 8443
