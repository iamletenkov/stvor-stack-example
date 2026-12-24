#!/bin/sh
set -eu

case ${PROFILE:-postgres} in
    postgres) exec sh "$(dirname -- "$0")/release-postgres.sh" "workflow-$1" ;;
    *) printf 'PROFILE: в этом репозитории доступен postgres\n' >&2; exit 2 ;;
esac
