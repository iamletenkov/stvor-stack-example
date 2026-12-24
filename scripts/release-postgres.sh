#!/bin/sh
# Три ручных шага для примера PostgreSQL. Вход в реестр выполняется локальным Docker.
set -eu

root=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)
files=$root/examples/postgres
version=${VERSION:-}
arch=${PG_ARCH:-amd64}
stack=${STVOR_STACK:-}
url=${STVOR_URL:-}
dist=${DIST:-$root/dist/pg}
services="api web db"

die() { printf 'release-postgres: %s\n' "$*" >&2; exit 2; }

matches() {
  case $1 in *'
'*) return 1 ;; esac
  printf '%s\n' "$1" | grep -Eq -- "$2"
}

need_version() {
  # SemVer 2.0 и ограничение поля version в контракте Створа.
  number='(0|[1-9][0-9]*)'
  prerelease="($number|[0-9]*[A-Za-z-][0-9A-Za-z-]*)"
  metadata='[0-9A-Za-z-]+'
  if [ "${#version}" -gt 64 ] \
    || ! LC_ALL=C matches "$version" "^$number\.$number\.$number(-$prerelease(\.$prerelease)*)?(\+$metadata(\.$metadata)*)?$"; then
    die "VERSION: SemVer без префикса v, до 64 символов"
  fi
  case "$arch" in amd64 | arm64) ;; *) die "PG_ARCH: amd64 или arm64";; esac
}

need_target() {
  matches "$stack" '^[a-z0-9][a-z0-9-]{1,39}$' || die "укажите STVOR_STACK, слаг проекта"
  matches "$url" '^https://[a-z0-9]([a-z0-9-]*[a-z0-9])?(\.[a-z0-9]([a-z0-9-]*[a-z0-9])?)*(:[0-9]{1,5})?/?$' \
    || die "укажите STVOR_URL, HTTPS-адрес портала без пути"
  host=${url#https://}
  registry=registry.${host%/}
}

local_tag() { printf 'stvor-pg-example/%s:%s-%s' "$1" "$tag_version" "$arch"; }

verify_source() {
  commit=$(git -C "$root" rev-parse HEAD)
  [ "${SOURCE_COMMIT:-$commit}" = "$commit" ] || die "SOURCE_COMMIT должен совпадать с HEAD"
}

require_clean() {
  [ -z "$(git -C "$root" status --porcelain --untracked-files=normal)" ] \
    || die "для выпуска зафиксируйте изменения в Git"
}

image_id() { docker image inspect "$1" --format '{{.Id}}'; }

build() {
  verify_source
  require_clean
  mkdir -p "$dist/build"
  temp=$(mktemp -d "$dist/build/.record.XXXXXX")
  trap 'rm -f "$temp/metadata.json" "$temp/record.json"; rmdir "$temp"' EXIT
  images='{}'
  for service in $services; do
    case "$service" in
      api) context=$files/api; set -- --target runtime --build-arg "DEMO_VERSION=$version" ;;
      web) context=$root/web; set -- --target runtime --build-arg "DEMO_VERSION=$version" ;;
      db) context=$files/db; set -- ;;
    esac
    ref=$(local_tag "$service")
    docker buildx build --platform "linux/$arch" --provenance=false --sbom=false --load \
      --metadata-file "$temp/metadata.json" "$@" -t "$ref" "$context"
    config=$(jq -er '."containerimage.config.digest"' "$temp/metadata.json")
    matches "$config" '^sha256:[0-9a-f]{64}$' || die "в метаданных нет digest конфигурации $service"
    id=$(image_id "$ref")
    images=$(printf '%s\n' "$images" | jq -c --arg service "$service" --arg id "$id" --arg config "$config" \
      '.[$service] = {id: $id, config: $config}')
  done
  [ "$commit" = "$(git -C "$root" rev-parse HEAD)" ] || die "HEAD изменился во время сборки"
  require_clean
  jq -n --arg commit "$commit" --argjson images "$images" '{commit: $commit, images: $images}' >"$temp/record.json"
  mv -T -- "$temp/record.json" "$lock"
}

verify_metadata() {
  verify_source
  counter=${RELEASE_COUNTER:-}
  repo=${SOURCE_REPO:-https://github.com/iamletenkov/stvor-stack-example}
  timestamp=$(git -C "$root" log -1 --format=%ct "$commit") || die "нет коммита SOURCE_COMMIT"
  created=${CREATED_AT:-$(date -u -d "@$timestamp" +%Y-%m-%dT%H:%M:%SZ)}
  matches "$stack" '^[a-z0-9][a-z0-9-]{1,39}$' || die "укажите STVOR_STACK, слаг проекта"
  matches "$repo" '^https://[A-Za-z0-9.:-]+/[a-zA-Z0-9._/-]+$' || die "укажите SOURCE_REPO без учётных данных"
  matches "$commit" '^[0-9a-f]{40,64}$' || die "укажите полную ревизию SOURCE_COMMIT"
  matches "$created" '^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$' || die "нужно время выпуска в UTC"
  matches "$counter" '^[1-9][0-9]{0,14}$' || die "укажите положительный RELEASE_COUNTER"
}

render() {
  verify_metadata
  ! package_exists || die "каталог выпуска существует: $output"
  digests=$(jq -ces '
    if length == 1 and (.[0] | type == "object" and keys == ["api", "db", "web"] and
      all(.[]; type == "string" and length == 71 and test("^sha256:[0-9a-f]{64}$")))
    then .[0] else error("нужны platform digest для api, db и web") end
  ' "$1") || die "проверьте файл digest"

  mkdir -p "$dist/$version"
  umask 077
  stage=$(mktemp -d "$dist/$version/.stage.XXXXXX")
  trap 'rm -f "$stage/compose.yaml" "$stage/release.json" "$stage/parameters.yaml" "$stage/CHANGELOG.md" "$stage/SHA256SUMS"; rmdir "$stage"' EXIT

  set -- -e "s|__STACK__|$stack|g" -e "s|__TAG__|$tag|g"
  for service in $services; do
    digest=$(printf '%s\n' "$digests" | jq -r --arg svc "$service" '.[$svc]')
    marker=$(printf '%s' "$service" | tr '[:lower:]' '[:upper:]')
    set -- "$@" -e "s|__${marker}_DIGEST__|$digest|g"
  done
  sed "$@" "$files/compose.release.yaml" >"$stage/compose.yaml"
  STACK_REGISTRY=registry.invalid STACK_SECRETS_DIR=/nonexistent DEMO_ROBOT_LABEL=check DEMO_HTTP_PORT=18080 \
    docker compose --env-file /dev/null -f "$stage/compose.yaml" config -q
  cp "$files/parameters.yaml" "$stage/parameters.yaml"
  printf '# %s\n\nУчебный выпуск web, API и PostgreSQL.\n' "$version" >"$stage/CHANGELOG.md"
  compose_hash=$(sha256sum "$stage/compose.yaml" | cut -d ' ' -f1)
  parameters_hash=$(sha256sum "$stage/parameters.yaml" | cut -d ' ' -f1)
  jq -n --arg stack "$stack" --arg version "$version" --arg tag "$tag" --arg arch "$arch" \
    --arg created "$created" --arg repo "$repo" --arg commit "$commit" --argjson counter "$counter" \
    --arg csum "$compose_hash" --arg psum "$parameters_hash" --argjson digests "$digests" '
      def ref($service): "projects/\($stack)/\($service):\($tag)@\($digests[$service])";
      ["api", "db", "web"] as $services |
      {schema: 2, stack: $stack, version: $version, variant: "postgres-\($arch)",
       release_counter: $counter, created_at: $created,
       source: {repo: $repo, commit: $commit, pipeline: null},
       components: ($services | map({name: ., image: ref(.), repo: $repo, commit: $commit, version: $version})),
       images: ($services | map(ref(.))),
       compose: {file: "compose.yaml", digest: "sha256:\($csum)"},
       parameters: {file: "parameters.yaml", digest: "sha256:\($psum)"},
       compat: {arch: $arch, l4t: null, os: null, min_agent: "5.13.0"},
       data: {schema_version: 1, migrations: [], requires_from: null, rollback_floor: null},
       flags: {security: false, lte_allowed: false}, health: {window_seconds: 120}}
    ' >"$stage/release.json"
  (cd "$stage" && sha256sum release.json compose.yaml parameters.yaml CHANGELOG.md > SHA256SUMS)
  [ "$commit" = "$(git -C "$root" rev-parse HEAD)" ] || die "HEAD изменился во время подготовки пакета"
  mv -T -- "$stage" "$output"
  trap - EXIT
  printf '%s\n' "$output"
}

verify_build() {
  [ -f "$lock" ] || die "нет записи о сборке: выполните pg-build с тем же DIST"
  jq -e --arg commit "$commit" '.commit == $commit' "$lock" >/dev/null \
    || die "HEAD изменился после pg-build"
  image_ids='{}'
  # Проверка всех локальных платформ до первого push.
  for service in $services; do
    platform=$(docker image inspect "$(local_tag "$service")" --format '{{.Os}}/{{.Architecture}}')
    [ "$platform" = "linux/$arch" ] || die "не та платформа у $service, повторите pg-build"
    id=$(image_id "$(local_tag "$service")")
    matches "$id" '^sha256:[0-9a-f]{64}$' || die "неверный ID $service в записи о сборке"
    jq -e --arg service "$service" --arg id "$id" '
      .images[$service] | (.id == $id or .config == $id) and (.config | test("^sha256:[a-f0-9]{64}$"))
    ' "$lock" >/dev/null || die "локальный тег $service изменился после pg-build"
    image_ids=$(printf '%s\n' "$image_ids" | jq -c --arg service "$service" --arg id "$id" '.[$service] = $id')
  done
}

package_exists() { [ -e "$output" ] || [ -L "$output" ]; }

push_and_render() {
  need_target
  verify_metadata
  ! package_exists || die "каталог выпуска существует: $output"
  require_clean
  verify_build
  temp=$(mktemp -d)
  trap 'rm -f "$temp/push" "$temp/digests.json" "$temp/manifest" "$temp/platform"; rmdir "$temp"' EXIT
  digests='{}'
  for service in $services; do
    remote=$registry/projects/$stack/$service:$tag
    id=$(printf '%s\n' "$image_ids" | jq -er --arg svc "$service" '.[$svc]')
    matches "$id" '^sha256:[0-9a-f]{64}$' || die "неверный ID $service в записи о сборке"
    docker tag "$id" "$remote"
    [ "$(image_id "$remote")" = "$id" ] || die "тег $service изменился перед push"
    if ! docker push "$remote" >"$temp/push"; then cat "$temp/push" >&2; die "push $service"; fi
    cat "$temp/push"
    pushed=$(sed -n 's/.*digest: \(sha256:[0-9a-f]\{64\}\) size:.*/\1/p' "$temp/push")
    matches "$pushed" '^sha256:[0-9a-f]{64}$' || die "Docker не вернул digest $service"
    [ "$(image_id "$remote")" = "$id" ] || die "тег $service изменился во время push"
    docker buildx imagetools inspect --raw "$remote" >"$temp/manifest"
    target=sha256:$(sha256sum "$temp/manifest" | cut -d ' ' -f1)
    [ "$target" = "$pushed" ] || die "тег $service в реестре указывает на другой digest"
    digest=$(jq -er --arg arch "$arch" --arg pushed "$pushed" '
      if has("manifests") then
        [.manifests[] | select(.platform.os == "linux" and .platform.architecture == $arch)] |
        if length == 1 then .[0].digest else error("ожидается один platform manifest") end
      elif has("config") and has("layers") then $pushed
      else error("неизвестный тип манифеста") end
    ' "$temp/manifest") || die "digest $service"
    matches "$digest" '^sha256:[0-9a-f]{64}$' || die "некорректный digest манифеста $service"
    docker buildx imagetools inspect --raw "${remote%:*}@$digest" >"$temp/platform"
    [ "sha256:$(sha256sum "$temp/platform" | cut -d ' ' -f1)" = "$digest" ] \
      || die "содержимое манифеста $service не совпало с digest"
    config=$(jq -er '.config.digest' "$temp/platform")
    expected=$(jq -er --arg svc "$service" '.images[$svc].config' "$lock")
    [ "$config" = "$expected" ] || die "конфигурация $service в реестре отличается от сборки"
    digests=$(printf '%s\n' "$digests" | jq -c --arg service "$service" --arg digest "$digest" '.[$service] = $digest')
  done
  printf '%s\n' "$digests" >"$temp/digests.json"
  require_clean
  # Подпроцесс render обеспечивает собственную уборку временного каталога.
  SOURCE_COMMIT="$commit" sh "$0" render "$temp/digests.json"
}

inspect_package() (
  [ ! -L "$output" ] || die "нужен обычный каталог пакета"
  cd "$output" || die "сначала подготовьте пакет через pg-push или pg-render"
  for file in release.json compose.yaml parameters.yaml CHANGELOG.md SHA256SUMS; do
    [ -f "$file" ] && [ ! -L "$file" ] || die "нужен обычный файл $file"
  done
  [ ! -e changes.json ] && [ ! -L changes.json ] || die "в примере нет changes.json"
  # Проверяем фиксированный перечень, включая описание, до запуска сетевого скрипта.
  sums=$(sha256sum release.json compose.yaml parameters.yaml CHANGELOG.md)
  [ "$sums" = "$(cat SHA256SUMS)" ] || die "содержимое пакета не совпадает с SHA256SUMS"
  jq -er --arg stack "$stack" --arg version "$version" --arg arch "$arch" \
    --arg counter "${RELEASE_COUNTER:-}" --arg tag "$tag" --arg commit "${SOURCE_COMMIT:-}" \
    --arg compose "$(sha256sum <compose.yaml | cut -d ' ' -f1)" \
    --arg params "$(sha256sum <parameters.yaml | cut -d ' ' -f1)" '
      select(.schema == 2 and .version == $version and .stack == $stack
        and .variant == ("postgres-" + $arch) and .compat.arch == $arch
        and ($counter == "" or (.release_counter | tostring) == $counter)
        and .compose.digest == ("sha256:" + $compose) and .parameters.digest == ("sha256:" + $params)
        and (.source.commit | test("^[a-f0-9]{40,64}$"))
        and ($commit == "" or .source.commit == $commit)
        and [.components[].name] == ["api", "db", "web"]
        and [.components[].image] == .images
        and all(.components[]; .name as $svc | .image |
          startswith("projects/\($stack)/\($svc):\($tag)@sha256:") and test("@sha256:[0-9a-f]{64}$")))
      | "Проект  \(.stack)   Выпуск  \(.version)   №\(.release_counter)   Вариант  \(.variant)",
        "Коммит  \(.source.commit)", (.components[] | "  \(.name)  \(.image)")
    ' release.json || die "проверьте проект, версию, счётчик, архитектуру и состав пакета"
  awk '/^parameters:/ {label="Параметр"} /^secrets:/ {label="Секрет"}
       /^  - name: [A-Za-z0-9_]+$/ {print label, $3}' parameters.yaml
)

check_release() {
  verify_metadata
  need_target
  require_clean
  for service in "$files/api" "$files/db" "$root/web"; do
    [ -f "$service/Dockerfile" ] || die "нет $service/Dockerfile"
  done
  command -v curl >/dev/null || die "установите curl"
  docker info --format '{{.ServerVersion}}' >/dev/null
  docker buildx version >/dev/null
  docker compose version >/dev/null
  STACK_REGISTRY=registry.invalid STACK_SECRETS_DIR=/nonexistent DEMO_ROBOT_LABEL=check DEMO_HTTP_PORT=18080 \
    docker compose --env-file /dev/null -f "$files/compose.release.yaml" config -q
  printf 'Проверен %s @ %s, linux/%s, %s/projects/%s\n' "$version" "$commit" "$arch" "$registry" "$stack"
}

inspect_ready() {
  verify_source
  SOURCE_COMMIT="$commit" inspect_package
}

inspect_release() {
  if package_exists; then
    inspect_ready
    return
  fi
  verify_source
  verify_build
  printf 'Локальная сборка %s · linux/%s · %s\n' "$version" "$arch" "$commit"
  jq -r '.images | to_entries[] | "  \(.key)  ID \(.value.id)  Конфигурация \(.value.config)"' "$lock"
}

push_release() {
  if ! package_exists; then
    push_and_render
    return
  fi
  need_target
  inspect_ready
  refs=$(jq -er '.images[]' "$output/release.json")
  manifest=$(mktemp)
  trap 'rm -f "$manifest"' EXIT
  # Проверка существующих digest. Готовый комплект при повторе остаётся прежним.
  for ref in $refs; do
    repository=${ref%%:*}
    digest=${ref##*@}
    docker buildx imagetools inspect --raw "$registry/$repository@$digest" >"$manifest"
    [ "sha256:$(sha256sum <"$manifest" | cut -d ' ' -f1)" = "$digest" ] \
      || die "содержимое манифеста $repository не совпало с digest"
  done
}

register_package() {
  sh "$root/stvor-stack-publish.sh" --url "$url" --stack "$stack" --version "$version" \
    --variant "postgres-$arch" --dir "$output"
}

need_version
# В Docker-теге нельзя использовать «+», а в SemVer не бывает «_».
tag_version=$(printf '%s' "$version" | tr '+' '_')
tag=$tag_version-pg-$arch
output=$dist/$version/$arch
lock=$dist/build/$version-$arch.json
case ${1:-} in
  build) build ;;
  push) push_and_render ;;
  inspect) inspect_package ;;
  render) [ "$#" -eq 2 ] || die "render ожидает файл JSON с platform digest"; render "$2" ;;
  publish)
    need_target
    inspect_package
    register_package ;;
  workflow-check) check_release ;;
  workflow-build) build ;;
  workflow-inspect) inspect_release ;;
  workflow-push) push_release ;;
  workflow-register)
    need_target
    inspect_ready
    register_package ;;
  workflow-publish)
    need_target
    matches "${STVOR_STACK_KEY:-}" '^sck_[a-zA-Z0-9_-]{16,128}={0,2}$' \
      || die "укажите ключ проекта в STVOR_STACK_KEY"
    if ! package_exists; then push_and_render; fi
    inspect_ready
    register_package ;;
  *) die "действия: build, push, render, inspect, publish" ;;
esac
