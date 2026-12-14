#!/usr/bin/env bash
set -euo pipefail
umask 077

if [[ $# -ne 2 ]]; then
  printf 'Usage: %s ADMIN_CONFIG S3_BUCKET\n' "$0" >&2
  exit 2
fi

directory="$(dirname "${BASH_SOURCE[0]}")"
source "$directory/mysql-client.sh"
admin=$1
bucket=$2
fixture="gym_restore_$(python3 -c 'import uuid; print(uuid.uuid4().hex[:12])')"
mysql_client "$admin" mysql -e "CREATE DATABASE $fixture;"
trap 'mysql_client "$admin" mysql -e "DROP DATABASE IF EXISTS $fixture;"' EXIT

mysql_client "$admin" mysql "$fixture" -e "
  CREATE TABLE items (id INT PRIMARY KEY, title VARCHAR(100)) ENGINE=InnoDB;
  INSERT INTO items VALUES (1, 'Morning Yoga'), (2, 'Boxing'), (3, 'Fitness Training');"

items() {
  mysql_client "$admin" mysql --batch --skip-column-names "$fixture" -e 'SELECT id, title FROM items ORDER BY id;'
}

before="$(items)"
printf 'Before deletion in isolated schema %s\n%s\n' "$fixture" "$before"
uri="$("$directory/backup.sh" "$admin" "$bucket" "$fixture")"
printf 'Verified backup uploaded: %s\n' "$uri"
mysql_client "$admin" mysql "$fixture" -e 'DELETE FROM items;'
[[ -z "$(items)" ]]
printf 'After deletion: 0 rows\n'
"$directory/restore.sh" "$admin" "$uri" "$fixture"
after="$(items)"
[[ $after == "$before" ]]
printf 'After restore\n%s\n' "$after"
