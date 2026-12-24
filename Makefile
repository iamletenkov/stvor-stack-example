.DEFAULT_GOAL := help
export PROFILE ?= postgres
RELEASE_TARGETS := release-check release-build release-inspect release-push release-register release-publish
.PHONY: $(RELEASE_TARGETS)
.PHONY: help dev down lint test check ci build release publish
.PHONY: pg-check pg-test pg-build pg-push pg-render pg-inspect pg-register pg-publish pg-smoke
help:
	@echo 'Ручной выпуск (PROFILE=postgres)'
	@echo 'make release-check     Проверить исходники, инструменты и настройки'
	@echo 'make release-build     Подготовить образы для выпуска'
	@echo 'make release-inspect   Показать версию, состав и образы'
	@echo 'make release-publish   Отправить образы и зарегистрировать пакет'
	@echo 'make release-push / release-register   Выполнить эти шаги отдельно'
	@echo 'make dev / down    Запустить или остановить локальный Compose'
	@echo 'make check / test  Проверить шаблоны без Docker / запустить тесты сервисов'
	@echo 'make ci / build    Все проверки / локальная сборка без отправки'
	@echo 'make release       Собрать и опубликовать релиз (docs/06-release.md)'
	@echo 'make publish       Повторить публикацию из dist/'
	@echo 'Пример с PostgreSQL (docs/11-postgres.md)'
	@echo 'make pg-build      Собрать три образа локально'
	@echo 'make pg-push       Загрузить образы в реестр и подготовить пакет'
	@echo 'make pg-inspect    Проверить готовый пакет и показать состав без сети'
	@echo 'make pg-register   Зарегистрировать пакет в Створе (синоним pg-publish)'
	@echo 'make pg-render     Подготовить пакет по готовым PG_DIGESTS без отправки'
	@echo 'make pg-check / pg-test / pg-smoke   Проверить пакет, API и локальный откат'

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

ci: check test pg-check

build:
	sh scripts/release.sh build

release:
	sh scripts/release.sh all

publish:
	sh scripts/release.sh publish

pg-check:
	sh scripts/test-postgres.sh
	sh scripts/test-release-profile.sh

pg-test:
	docker buildx build --target test --no-cache-filter test --output type=cacheonly examples/postgres/api

pg-build:
	sh scripts/release-postgres.sh build

pg-push:
	sh scripts/release-postgres.sh push

pg-render:
	sh scripts/release-postgres.sh render "$$PG_DIGESTS"

pg-inspect:
	sh scripts/release-postgres.sh inspect

pg-register pg-publish:
	sh scripts/release-postgres.sh publish

pg-smoke:
	sh scripts/smoke-postgres.sh
$(RELEASE_TARGETS):
	sh scripts/release-profile.sh "$(@:release-%=%)"
