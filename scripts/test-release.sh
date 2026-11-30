#!/bin/sh
# Проверка путей публикации и шаблонов релиза на двух архитектурах без сети и настоящего Docker.
set -eu
ROOT=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
mkdir -p "$TMP/bin" "$TMP/dist"
export TEST_DOCKER_LOG="$TMP/docker.log" TEST_OCI_INDEX="$TMP/index.json"
cat >"$TMP/bin/docker" <<'EOF'
#!/bin/sh
printf '%s\n' "$*" >>"$TEST_DOCKER_LOG"
case "$*" in
  login*) cat >/dev/null ;;
  "buildx imagetools inspect --raw "*) cat "$TEST_OCI_INDEX" ;;
esac
EOF
chmod +x "$TMP/bin/docker"
printf '#!/bin/sh\nexit 0\n' >"$TMP/bin/curl"
chmod +x "$TMP/bin/curl"
export PATH="$TMP/bin:$PATH" DIST="$TMP/dist"
export VERSION=1.0.0 STVOR_STACK=demo STVOR_URL=https://portal.example
STVOR_STACK_KEY="sck_$(printf 'testkey%.0s' 1 2 3 4)"
export STVOR_STACK_KEY
export SOURCE_REPO=https://github.com/example/demo SOURCE_COMMIT=0000000000000000000000000000000000000001
export RELEASE_COUNTER=7 CREATED_AT=2026-11-30T00:00:00Z PLATFORMS=linux/amd64,linux/arm64
AMD="sha256:$(printf '%064d' 1)"
ARM="sha256:$(printf '%064d' 2)"
cat >"$TEST_OCI_INDEX" <<EOF
{"manifests":[
 {"digest":"$AMD","platform":{"os":"linux","architecture":"amd64"}},
 {"digest":"$ARM","platform":{"os":"linux","architecture":"arm64"}}]}
EOF
sh "$ROOT/scripts/release.sh" images
test "$(grep -c -- '-t registry.portal.example/projects/demo/' "$TEST_DOCKER_LOG")" = 2
test "$(grep -c -- 'imagetools inspect --raw registry.portal.example/projects/demo/' "$TEST_DOCKER_LOG")" = 2
if grep -q 'stacks/' "$TEST_DOCKER_LOG"; then echo "FAIL: старый раздел в Docker-команде"; exit 1; fi
sh "$ROOT/scripts/release.sh" render
for ARCH in amd64 arm64; do
  DIGEST=$AMD
  if [ "$ARCH" = arm64 ]; then DIGEST=$ARM; fi
  jq -e --arg arch "$ARCH" --arg digest "$DIGEST" '
    .compat.min_agent == "5.13.0" and .compat.arch == $arch and .release_counter == 7
    and .images == ["projects/demo/api:1.0.0@" + $digest, "projects/demo/web:1.0.0@" + $digest]
    and [.components[].image] == .images
  ' "$DIST/$ARCH/release.template.json" >/dev/null
  test "$(grep -c "/projects/demo/.*@$DIGEST" "$DIST/$ARCH/compose.yaml")" = 2
done
sh "$ROOT/scripts/release.sh" local
test "$(grep -c 'image: stvor-stack-example-.*:local' "$DIST/local/compose.yaml")" = 2
if grep -Eq '^[[:space:]]*image:.*__' "$DIST/local/compose.yaml"; then echo "FAIL: маркер образа в локальном compose"; exit 1; fi
if grep -Fq "$STVOR_STACK_KEY" "$TEST_DOCKER_LOG"; then echo "FAIL: ключ в аргументах Docker"; exit 1; fi
printf 'release test: ok (projects/, amd64 и arm64, min_agent 5.13.0)\n'
