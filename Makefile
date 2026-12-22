.DEFAULT_GOAL := help
.PHONY: help dev down lint test check ci build release publish
.PHONY: pg-check pg-test pg-build pg-push pg-render pg-publish pg-smoke
help:
	@echo 'make dev / down    Запустить или остановить локальный Compose'
	@echo 'make check / test  Проверить шаблоны без Docker / запустить тесты сервисов'
	@echo 'make ci / build    Все проверки / локальная сборка без отправки'
	@echo 'make release       Собрать и опубликовать релиз (docs/06-release.md)'
	@echo 'make publish       Повторить публикацию из dist/'
	@echo 'make pg-build / pg-push / pg-publish   Выпустить пример с PostgreSQL'
	@echo 'make pg-render / pg-check / pg-test   Собрать или проверить пакет примера, запустить тесты API'

dev:
	sh scripts/release.sh local

down:
	docker compose -p "stvor-$${STVOR_STACK:-demo}-local" --env-file "$${DIST:-dist}/local/stack.env" -f "$${DIST:-dist}/local/compose.yaml" down

lint:
	shellcheck scripts/*.sh stvor-stack-publish.sh

check: lint
	sh stvor-stack-publish.sh --self-test
	sh scripts/test-release.sh
	sh scripts/check-docs.sh

test:
	sh scripts/release.sh test

ci: check test

build:
	sh scripts/release.sh build

release:
	sh scripts/release.sh all

publish:
	sh scripts/release.sh publish

pg-check:
	sh scripts/test-postgres.sh

pg-test:
	docker buildx build --target test --no-cache-filter test --output type=cacheonly examples/postgres/api

pg-build:
	sh scripts/release-postgres.sh build

pg-push:
	sh scripts/release-postgres.sh push

pg-render:
	sh scripts/release-postgres.sh render "$$PG_DIGESTS"

pg-publish:
	sh scripts/release-postgres.sh publish

pg-smoke:
	sh scripts/smoke-postgres.sh
