COMPOSE = docker compose -f docker-compose.prod.yml

.PHONY: up down logs proxy-check proxy-reload issue-cert install-renew-hook renew-check

up:
	$(COMPOSE) up -d --build

down:
	$(COMPOSE) down

logs:
	$(COMPOSE) logs -f --tail=100

proxy-check:
	$(COMPOSE) exec proxy nginx -t

proxy-reload:
	$(COMPOSE) exec proxy nginx -s reload

issue-cert:
	./scripts/issue-certificate.sh

install-renew-hook:
	sudo install -d -m 0755 /etc/letsencrypt/renewal-hooks/deploy
	sudo install -m 0755 scripts/reload-nginx.sh /etc/letsencrypt/renewal-hooks/deploy/10-reload-tcloud-nginx

renew-check:
	sudo certbot renew --dry-run
