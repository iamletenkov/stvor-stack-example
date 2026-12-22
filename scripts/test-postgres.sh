#!/bin/sh
set -eu

root=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)
cd "$root"

# Все ресурсы принадлежат одному временно́му проекту Compose.
run=$(mktemp -d)
output=$run/out/0.1.0-test/amd64
cleanup() {
  rm -f "$run/digests.json" "$output/compose.yaml" "$output/release.json" "$output/parameters.yaml" \
    "$output/CHANGELOG.md" "$output/SHA256SUMS"
  rmdir "$output" "$run/out/0.1.0-test" "$run/out" "$run" 2>/dev/null || true
}
trap cleanup EXIT

git_commit=$(git rev-parse HEAD)
export SOURCE_COMMIT="$git_commit"
export VERSION=0.1.0-test RELEASE_COUNTER=1 STVOR_STACK=pg-test
export DIST="$run/out"

! sh scripts/release-postgres.sh render /nonexistent || exit 1
test ! -e "$output"

digest=sha256:0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef
jq -n --arg d "$digest" '{api: $d, web: $d, db: $d}' >"$run/digests.json"
false_revision=1111111111111111111111111111111111111111
! SOURCE_COMMIT="$false_revision" sh scripts/release-postgres.sh render "$run/digests.json" || exit 1
test ! -e "$output"
sh scripts/release-postgres.sh render "$run/digests.json"
jq -e --arg d "$digest" '
  .variant == "postgres-amd64" and
  ([.components[].name] | sort == ["api", "db", "web"]) and
  ([.images[] | endswith("@" + $d)] | all)
' "$output/release.json" >/dev/null
(cd "$output" && sha256sum --check SHA256SUMS)
! sh scripts/release-postgres.sh render "$run/digests.json" || exit 1
