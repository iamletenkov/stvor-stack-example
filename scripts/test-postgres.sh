#!/bin/sh
set -eu

root=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)
cd "$root"

# Все ресурсы принадлежат одному временно́му проекту Compose.
run=$(mktemp -d)
output=$run/out/0.1.0-test/amd64
metadata_version=1.2.3-00rc.2+build.007
max_version=$(printf '1.2.3-a%057d' 0)
cleanup() {
  for tag in 0.1.0-test "$metadata_version" "$max_version"; do
    directory=$run/out/$tag/amd64
    rm -f "$directory/compose.yaml" "$directory/release.json" "$directory/parameters.yaml" \
      "$directory/CHANGELOG.md" "$directory/SHA256SUMS"
    rmdir "$directory" "$run/out/$tag" 2>/dev/null || true
  done
  rm -f "$run/digests.json" "$run/bin/docker"
  rmdir "$run/bin" "$run/out" "$run" 2>/dev/null || true
}
trap cleanup EXIT

git_commit=$(git rev-parse HEAD)
export SOURCE_COMMIT="$git_commit"
export VERSION=0.1.0-test RELEASE_COUNTER=1 STVOR_STACK=pg-test
export DIST="$run/out"

mkdir "$run/bin"
printf '#!/bin/sh\necho "Docker был вызван при проверке версии" >&2\nexit 1\n' >"$run/bin/docker"
chmod 0755 "$run/bin/docker"
for invalid in v1.2.3 01.2.3 1.02.3 1.2.03 1.2.3- 1.2.3-01 1.2.3-rc.01 1.2.3-rc..2 1.2.3-rc. \
    1.2.3+ 1.2.3+build..7 1.2.3+build. "${max_version}z"; do
  if message=$(PATH="$run/bin:$PATH" VERSION="$invalid" sh scripts/release-postgres.sh build 2>&1); then
    printf 'Принята неверная версия %s\n' "$invalid" >&2
    exit 1
  fi
  case "$message" in
    *"VERSION"*) ;;
    *) printf 'Поздний отказ на версии %s: %s\n' "$invalid" "$message" >&2; exit 1 ;;
  esac
done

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
summary=$(STVOR_STACK_KEY=must-not-appear PATH="$run/bin:$PATH" sh scripts/release-postgres.sh inspect)
for expected in pg-test 0.1.0-test postgres-amd64 "$git_commit" "$digest" DEMO_ROBOT_LABEL DEMO_HTTP_PORT pg_password; do
  printf '%s\n' "$summary" | grep -Fq "$expected"
done
case "$summary" in *must-not-appear*) exit 1 ;; esac
! STVOR_STACK=other sh scripts/release-postgres.sh inspect || exit 1
! RELEASE_COUNTER=5 sh scripts/release-postgres.sh inspect || exit 1
printf '\n' >>"$output/CHANGELOG.md"
! sh scripts/release-postgres.sh inspect || exit 1
if message=$(STVOR_URL=https://stvor.invalid sh scripts/release-postgres.sh publish 2>&1); then exit 1; fi
case "$message" in *SHA256SUMS*) ;; *) echo "Пакет должен проверяться до регистрации" >&2; exit 1 ;; esac
! sh scripts/release-postgres.sh render "$run/digests.json" || exit 1

VERSION="$metadata_version" sh scripts/release-postgres.sh render "$run/digests.json"
jq -e --arg v "$metadata_version" '
  .version == $v and all(.images[]; contains(":1.2.3-00rc.2_build.007-pg-amd64@"))
' "$DIST/$metadata_version/amd64/release.json" >/dev/null
VERSION="$max_version" sh scripts/release-postgres.sh render "$run/digests.json"
