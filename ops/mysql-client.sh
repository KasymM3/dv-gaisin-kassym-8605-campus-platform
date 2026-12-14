#!/usr/bin/env bash
# Run the matching 8.4 client in the DB container when the host has no MySQL CLI.
mysql_client() (
  local config=$1 client=$2 work
  shift 2

  if [[ -z ${GYM_MYSQL_CONTAINER:-} ]]; then
    "$client" "--defaults-extra-file=$config" "$@"
    return
  fi

  work="$(docker exec "$GYM_MYSQL_CONTAINER" mktemp -d /tmp/gym-client.XXXXXX)"
  trap 'docker exec "$GYM_MYSQL_CONTAINER" rm -rf -- "$work"' EXIT
  docker exec -i "$GYM_MYSQL_CONTAINER" sh -c 'umask 077; cat >"$1"' sh "$work/client.cnf" <"$config"
  docker exec -i "$GYM_MYSQL_CONTAINER" "$client" "--defaults-extra-file=$work/client.cnf" "$@"
)

read_mysql_secret() {
  aws --no-cli-pager --region "$1" secretsmanager get-secret-value --secret-id "$2" \
    --query SecretString --output json |
    python3 -c '
import json, re, sys
value = json.load(sys.stdin)
if not isinstance(value, str) or not re.fullmatch(r"[a-zA-Z0-9!@%_+=-]{13,128}", value):
    sys.exit("Unexpected MySQL secret format")
print("[client]\nuser=" + sys.argv[1] + "\npassword=" + value)
' "$3"
}
