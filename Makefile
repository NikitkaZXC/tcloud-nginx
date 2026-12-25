-include .env

COMPOSE = docker compose -f docker-compose.prod.yml$(if $(FLOWER_DOMAIN), -f docker-compose.flower.yml)$(if $(filter 1,$(SHARED_EDGE)), -f docker-compose.shared.yml)

.PHONY: help pull start up update down logs build-local check reload test

help:
	@echo "up           pull the image and start proxy + certbot"
	@echo "pull, start  the two halves of up: pull the image / start what changed"
	@echo "update       same as up: pull and recreate what changed"
	@echo "down         stop and remove the containers"
	@echo "logs         follow proxy and certbot logs"
	@echo "build-local  build :local from the Dockerfile and run it"
	@echo "check        nginx -t in the running proxy"
	@echo "reload       reload nginx in the running proxy"
	@echo "test         build :local, nginx -t with dummy certs, ACME test against Pebble"

pull:
	$(COMPOSE) pull

start:
	$(COMPOSE) up -d

up: pull start

update: up

down:
	$(COMPOSE) down

logs:
	$(COMPOSE) logs -f

build-local:
	docker build -t ghcr.io/nikitkazxc/tcloud-nginx:local .
	NGINX_VERSION=local $(COMPOSE) up -d

check:
	$(COMPOSE) exec proxy nginx -t

reload:
	$(COMPOSE) exec proxy nginx -s reload

test:
	docker build -t ghcr.io/nikitkazxc/tcloud-nginx:local .
	sh tests/config.sh
	sh tests/acme.sh
	sh tests/shared.sh
