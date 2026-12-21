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
export STVOR_STACK=demo STVOR_URL=https://portal.example
STVOR_STACK_KEY="sck_$(printf 'testkey%.0s' 1 2 3 4)"
export STVOR_STACK_KEY
export SOURCE_REPO=https://github.com/example/demo SOURCE_COMMIT=0000000000000000000000000000000000000001
export STVOR_COUNTER_OFFSET=0 RELEASE_COUNTER=7 CREATED_AT=2026-11-30T03:00:00.780+03:00 PLATFORMS=linux/amd64,linux/arm64
AMD="sha256:$(printf '%064d' 1)"
ARM="sha256:$(printf '%064d' 2)"
cat >"$TEST_OCI_INDEX" <<EOF
{"manifests":[
 {"digest":"$AMD","platform":{"os":"linux","architecture":"amd64"}},
 {"digest":"$ARM","platform":{"os":"linux","architecture":"arm64"}}]}
EOF
N=$(jq '.components | length' "$ROOT/release/release.template.json")
VERSION=$(awk '/^## [0-9]+\./ {print $2; exit}' "$ROOT/CHANGELOG.md")
export VERSION
sh "$ROOT/scripts/release.sh" images
test "$(grep -c -- '-t registry.portal.example/projects/demo/' "$TEST_DOCKER_LOG")" = "$N"
test "$(grep -c -- 'imagetools inspect --raw registry.portal.example/projects/demo/' "$TEST_DOCKER_LOG")" = "$N"
if grep -q 'stacks/' "$TEST_DOCKER_LOG"; then echo "FAIL: старый раздел в Docker-команде"; exit 1; fi
sh "$ROOT/scripts/release.sh" render
for ARCH in amd64 arm64; do
  DIGEST=$AMD
  if [ "$ARCH" = arm64 ]; then DIGEST=$ARM; fi
  jq -e --arg arch "$ARCH" --arg digest "$DIGEST" '
    .compat.arch == $arch and .release_counter == 7 and .created_at == "2026-11-30T00:00:00Z"
    and (.compat.min_agent | split(".") | map(tonumber)) >= [5,13,0]
    and all(.images[]; startswith("projects/demo/") and endswith("@" + $digest))
    and ([.components[].image] | sort) == (.images | sort)
  ' "$DIST/$ARCH/release.template.json" >/dev/null
  test "$(grep -c "/projects/demo/.*@$DIGEST" "$DIST/$ARCH/compose.yaml")" = "$N"
done
sh "$ROOT/scripts/release.sh" local
test "$(grep -c 'image: stvor-stack-example-.*:local' "$DIST/local/compose.yaml")" = "$N"
if grep -Eq '^[[:space:]]*image:.*__' "$DIST/local/compose.yaml"; then echo "FAIL: маркер образа в локальном compose"; exit 1; fi
if grep -Fq "$STVOR_STACK_KEY" "$TEST_DOCKER_LOG"; then echo "FAIL: ключ в аргументах Docker"; exit 1; fi
# Вторая CI. Один компонент без демо-портов, секретов и параметров.
root="$TMP/solo"
mkdir -p "$root/scripts" "$root/release" "$root/my-app"
cp "$ROOT/scripts/release.sh" "$root/scripts/"
touch "$root/my-app/Dockerfile" "$root/release/parameters.yaml"
echo '## 1.0.0' >"$root/CHANGELOG.md"
cat >"$root/release/compose.release.yaml" <<'EOF'
services:
  my-app:
    image: ${STACK_REGISTRY:?}/projects/__STACK__/my-app:__VERSION__@__MY_APP_DIGEST__
EOF
cat >"$root/release/release.template.json" <<'EOF'
{"components":[{"name":"my-app","image":"projects/__STACK__/my-app:__VERSION__@__MY_APP_DIGEST__"}]}
EOF
export VERSION=1.0.0 STVOR_COUNTER_OFFSET=100 DIST="$TMP/single"
: >"$TEST_DOCKER_LOG"
for action in test images render local; do sh "$root/scripts/release.sh" "$action"; done
grep -q 'registry.portal.example/projects/demo/my-app:1.0.0' "$TEST_DOCKER_LOG"
jq -e --arg d "$AMD" '.release_counter == 107 and (.components[0].image | endswith($d))' "$DIST/amd64/release.template.json" >/dev/null
test ! -e "$DIST/local/secrets/api_token"
if grep -q DEMO_ "$DIST/local/stack.env"; then exit 1; fi
: >"$TEST_DOCKER_LOG"
for invalid in '[]' '[{"name":"/foo"}]' '[{"name":"my-app"},{"name":"my-app"}]'; do
  printf '{"components":%s}\n' "$invalid" >"$root/release/release.template.json"
  if sh "$root/scripts/release.sh" test 2>/dev/null; then exit 1; fi
done
test ! -s "$TEST_DOCKER_LOG"
echo 'release test: ok (amd64, arm64, my-app, offset)'
