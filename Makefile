-include .env

COMPOSE = docker compose -f docker-compose.prod.yml$(if $(FLOWER_DOMAIN), -f docker-compose.flower.yml)

.PHONY: up update down logs check reload

up:
	$(COMPOSE) pull
	$(COMPOSE) up -d

update:
	$(COMPOSE) pull
	$(COMPOSE) up -d --force-recreate

down:
	$(COMPOSE) down

logs:
	$(COMPOSE) logs -f --tail=100

check:
	$(COMPOSE) exec proxy nginx -t

reload:
	$(COMPOSE) exec proxy nginx -s reload
