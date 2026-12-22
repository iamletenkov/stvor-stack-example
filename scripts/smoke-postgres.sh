#!/bin/sh
set -eu

root=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)
cd "$root"
run=$(mktemp -d)
project=demo-pg-local-$$
arch=${PG_ARCH:-amd64}
export DEMO_ROBOT_LABEL=compose-smoke DEMO_HTTP_PORT=0 STACK_SECRETS_DIR="$run"

compose() {
  docker compose --env-file /dev/null -p "$project" -f "$run/compose.yaml" "$@"
}

cleanup() {
  if [ -f "$run/compose.yaml" ]; then compose down --volumes >/dev/null 2>&1 || true; fi
  rm -f "$run/compose.yaml" "$run/pg_password"
  rmdir "$run"
}
trap cleanup EXIT

prepare() {
  version=$1
  sed -E 's|\$\{STACK_REGISTRY:\?\}/projects/__STACK__/([a-z]+):__TAG__@__[A-Z]+_DIGEST__|stvor-pg-example/\1:'"$version-$arch"'|' \
    examples/postgres/compose.release.yaml >"$run/compose.yaml"
  compose config -q
}

start() {
  prepare "$1"
  compose up -d --wait --wait-timeout 60 --pull never --no-build
  addr=$(compose port web 8080)
  for _ in 1 2 3 4 5; do
    status=$(curl --fail --silent --max-time 5 "http://$addr/status") && break
    sleep 1
  done
  printf '%s\n' "$status" | jq -e --arg version "$1" '
    .name == "compose-smoke" and .version == $version and (.database_id | type == "string")
  ' >/dev/null
  starts=$(printf '%s\n' "$status" | jq -r '.starts')
  database_id=$(printf '%s\n' "$status" | jq -r '.database_id')
}

# Временный пароль для тестового проекта доступен контейнерам по bind mount.
od -An -tx1 -N16 /dev/urandom | tr -d ' \n' >"$run/pg_password"
chmod 0444 "$run/pg_password"
start 0.1.0-pilot.1
initial_id=$database_id
initial_starts=$starts
test "$initial_starts" -eq 1
start 0.1.0-pilot.2
test "$database_id" = "$initial_id"
test "$starts" -gt "$initial_starts"
updated_starts=$starts
start 0.1.0-pilot.1
test "$database_id" = "$initial_id"
test "$starts" -gt "$updated_starts"

# На работающем API bind mount указывает на тот же inode. Временный файл
# получает неправильный пароль, PostgreSQL продолжает использовать прежний.
chmod u+w "$run/pg_password"
printf 'synthetic-incorrect-password\n' >"$run/pg_password"
test "$(curl --silent --max-time 8 -o /dev/null -w '%{http_code}' "http://$addr/health")" = 503
printf 'OK: PostgreSQL сохранил запись после обновления и отката. Неверный пароль дал HTTP 503.\n'
