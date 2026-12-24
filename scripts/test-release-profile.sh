#!/bin/sh
set -eu

work=$(mktemp -d)
trap 'rm -r "$work"' EXIT
mkdir -p "$work/repo/scripts" "$work/repo/examples" "$work/bin"
cp Makefile stvor-stack-publish.sh "$work/repo/"
cp -R examples/postgres "$work/repo/examples/"
mkdir -p "$work/repo/web"
cp web/Dockerfile "$work/repo/web/"
cp scripts/release-postgres.sh "$work/repo/scripts/"
if [ -f scripts/release-profile.sh ]; then cp scripts/release-profile.sh "$work/repo/scripts/"; fi
cd "$work/repo"
git init -q
git add Makefile stvor-stack-publish.sh scripts examples/postgres web/Dockerfile
git -c user.name=Tester -c user.email=tester@example.invalid commit -qm fixture

export VERSION=1.2.3 RELEASE_COUNTER=7 STVOR_STACK=pg-test
export STVOR_URL=https://stvor.example.invalid PG_ARCH=amd64 DIST="$work/out"
export PATH="$work/bin:$PATH" CALLS="$work/calls" FIXTURE_MANIFEST="$work/manifest"
STVOR_STACK_KEY=$(printf 'sck_%032d' 0)
export STVOR_STACK_KEY
config=$(printf 'sha256:%064d' 1)
export FIXTURE_CONFIG="$config"
jq -cn --arg c "$config" '{config:{digest:$c},layers:[]}' >"$FIXTURE_MANIFEST"
manifest=$(sha256sum <"$FIXTURE_MANIFEST")
export FIXTURE_DIGEST="sha256:${manifest%% *}"

cat >"$work/bin/docker" <<'STUB'
#!/bin/sh
set -eu
case "$1/$2" in
    info/* | compose/* | buildx/version) ;;
    buildx/build)
        while [ "$1" != --metadata-file ]; do shift; done
        jq -n --arg d "$FIXTURE_CONFIG" '{"containerimage.config.digest":$d}' >"$2"
        ;;
    image/inspect)
        case "$*" in *'{{.Os}}/{{.Architecture}}'*) echo linux/amd64 ;; *) echo "$FIXTURE_CONFIG" ;; esac
        ;;
    tag/*) ;;
    push/*)
        if [ "${MOVE_HEAD:-0}" = 1 ]; then
            git -c user.name=Tester -c user.email=tester@example.invalid commit -qm moved --allow-empty
        fi
        echo "push" >>"$CALLS"
        echo "tag: digest: $FIXTURE_DIGEST size: 123"
        ;;
    buildx/imagetools) echo "manifest" >>"$CALLS"; cat "$FIXTURE_MANIFEST" ;;
    *) exit 91 ;;
esac
STUB
cat >"$work/bin/curl" <<'STUB'
#!/bin/sh
set -eu
case "$*" in *"$STVOR_STACK_KEY"*) exit 92 ;; esac
cat >/dev/null
kind=post
out=
while [ "$#" -gt 0 ]; do
    case $1 in
        --head) kind=head ;;
        -o) out=$2; shift ;;
    esac
    shift
done
echo "curl $kind" >>"$CALLS"
printf '{}\n' >"$out"
if [ "$kind" = post ] && [ "${FAIL_REGISTER:-0}" = 1 ]; then exit 7; fi
printf 200
STUB
chmod +x "$work/bin/docker" "$work/bin/curl"

: >"$CALLS"
make --no-print-directory -s >"$work/help"
grep -q 'make release-inspect' "$work/help"
if make --no-print-directory -s release-check PROFILE=unknown >"$work/error" 2>&1; then exit 1; fi
grep -q 'PROFILE' "$work/error"
if make --no-print-directory -s release-register >"$work/error" 2>&1; then exit 1; fi
test ! -s "$CALLS"
make --no-print-directory -s release-check release-build release-inspect >"$work/inspect"
grep -q "$(git rev-parse HEAD)" "$work/inspect"
grep -q "$config" "$work/inspect"
test ! -s "$CALLS"

prepared_commit=$(git rev-parse HEAD)
if MOVE_HEAD=1 make --no-print-directory -s release-publish >"$work/error" 2>&1; then
    echo 'FAIL: пакет опубликован от имени другой ревизии' >&2
    exit 1
fi
grep -q SOURCE_COMMIT "$work/error"
test ! -e "$DIST/$VERSION/amd64/release.json"
if grep -q '^curl' "$CALLS"; then exit 1; fi
git switch -q --detach "$prepared_commit"

: >"$CALLS"
if FAIL_REGISTER=1 make --no-print-directory -s release-publish >"$work/error" 2>&1; then exit 1; fi
test "$(grep -c '^push$' "$CALLS")" -eq 3
test "$(grep -c '^curl post$' "$CALLS")" -eq 1
cp "$DIST/$VERSION/amd64/SHA256SUMS" "$work/sums"

: >"$CALLS"
make --no-print-directory -s release-inspect >"$work/inspect"
grep -q "$FIXTURE_DIGEST" "$work/inspect"
test ! -s "$CALLS"
make --no-print-directory -s release-push release-publish release-register
test "$(grep -c '^manifest$' "$CALLS")" -eq 3
test "$(grep -c '^curl post$' "$CALLS")" -eq 2
if grep -q '^push$' "$CALLS"; then exit 1; fi
cmp "$work/sums" "$DIST/$VERSION/amd64/SHA256SUMS"

: >"$CALLS"
printf '\n' >>"$DIST/$VERSION/amd64/CHANGELOG.md"
if make --no-print-directory -s release-publish >"$work/error" 2>&1; then exit 1; fi
grep -q SHA256SUMS "$work/error"
test ! -s "$CALLS"
echo 'PostgreSQL release profile: OK'
