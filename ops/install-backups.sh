#!/usr/bin/env bash
set -euo pipefail
umask 077

if [[ $# -ne 3 || ! $1 =~ ^[a-z0-9-]+$ || ! $2 =~ ^[a-z0-9-]+$ || ! $3 =~ ^[a-z0-9][a-z0-9.-]{1,61}[a-z0-9]$ ]]; then
  printf 'Usage: %s AWS_REGION RESOURCE_PREFIX S3_BUCKET\n' "$0" >&2
  exit 2
fi

source_dir="$(dirname "${BASH_SOURCE[0]}")"
install -d -m 0750 /opt/gym/ops
for name in backup.sh backup-from-aws.sh restore.sh verify-restore.sh; do
  install -m 0750 "$source_dir/$name" "/opt/gym/ops/$name"
done
install -m 0640 "$source_dir/mysql-client.sh" /opt/gym/ops/mysql-client.sh

config="$(mktemp)"
trap 'rm -f "$config"' EXIT
cat >"$config" <<CRON
SHELL=/bin/bash
PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
CRON_TZ=UTC
0 1 * * * root /usr/bin/flock -n /run/gym-mysql-backup.lock /opt/gym/ops/backup-from-aws.sh $1 $2 $3 >> /var/log/gym-mysql-backup.log 2>&1
CRON
install -m 0644 "$config" "/etc/cron.d/$2-backup"
if [[ ! -e /var/log/gym-mysql-backup.log ]]; then
  install -m 0600 /dev/null /var/log/gym-mysql-backup.log
fi
systemctl enable --now crond
printf 'Installed /etc/cron.d/%s-backup\n' "$2"
