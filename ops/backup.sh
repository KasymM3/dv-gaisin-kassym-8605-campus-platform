#!/usr/bin/env bash
set -euo pipefail
umask 077

if [[ $# -lt 2 || $# -gt 3 || ! -r $1 || ! $2 =~ ^[a-z0-9][a-z0-9.-]{1,61}[a-z0-9]$ || ! ${3:-campus} =~ ^[a-zA-Z0-9_]+$ ]]; then
  printf 'Usage: %s MYSQL_CONFIG S3_BUCKET [DATABASE]\n' "$0" >&2
  exit 2
fi

source "$(dirname "${BASH_SOURCE[0]}")/mysql-client.sh"
config=$1
bucket=$2
database=${3:-campus}
archive="$(mktemp)"
trap 'rm -f "$archive"' EXIT
# Include subsecond precision so a scheduled and a manual backup cannot overwrite each other.
timestamp="$(date -u +%Y-%m-%dT%H-%M-%S-%NZ)"
uri="s3://$bucket/mysql/$database/$timestamp.sql.gz"

# Campus uses InnoDB base tables and has no triggers. app_ro needs only SELECT.
mysql_client "$config" mysqldump --single-transaction --skip-lock-tables \
  --no-tablespaces --set-gtid-purged=OFF --skip-triggers "$database" | gzip >"$archive"
gzip -t "$archive"
aws --no-cli-pager s3 cp "$archive" "$uri" --only-show-errors
printf '%s\n' "$uri"
