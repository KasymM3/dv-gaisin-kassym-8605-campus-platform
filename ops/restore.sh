#!/usr/bin/env bash
set -euo pipefail
umask 077

if [[ $# -ne 3 || ! -r $1 || ! $2 =~ ^s3://[a-z0-9][a-z0-9.-]{1,61}[a-z0-9]/.+\.sql\.gz$ || ! $3 =~ ^[a-zA-Z0-9_]+$ ]]; then
  printf 'Usage: %s MYSQL_CONFIG S3_OBJECT_URI TARGET_DATABASE\n' "$0" >&2
  exit 2
fi

source "$(dirname "${BASH_SOURCE[0]}")/mysql-client.sh"
archive="$(mktemp)"
trap 'rm -f "$archive"' EXIT
aws --no-cli-pager s3 cp "$2" "$archive" --only-show-errors
gzip -t "$archive"
gzip -dc "$archive" | mysql_client "$1" mysql --binary-mode "$3"
printf 'Restored %s from %s\n' "$3" "$2"
