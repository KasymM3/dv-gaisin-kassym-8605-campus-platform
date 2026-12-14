#!/usr/bin/env bash
set -euo pipefail
umask 077

if [[ $# -ne 3 ]]; then
  printf 'Usage: %s AWS_REGION RESOURCE_PREFIX S3_BUCKET\n' "$0" >&2
  exit 2
fi

directory="$(dirname "${BASH_SOURCE[0]}")"
source "$directory/mysql-client.sh"
config="$(mktemp)"
trap 'rm -f "$config"' EXIT
read_mysql_secret "$1" "$2/db-app-ro" app_ro >"$config"
export AWS_DEFAULT_REGION="$1"
export GYM_MYSQL_CONTAINER=gym-mysql
"$directory/backup.sh" "$config" "$3"
