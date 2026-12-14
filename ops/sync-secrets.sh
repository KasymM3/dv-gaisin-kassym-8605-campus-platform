#!/usr/bin/env bash
set -euo pipefail
umask 077

if [[ $# -ne 2 || ! $1 =~ ^[a-z0-9-]+$ || ! $2 =~ ^[a-z0-9][a-z0-9-]{1,40}[a-z0-9]$ ]]; then
  printf 'Usage: %s AWS_REGION RESOURCE_PREFIX\n' "$0" >&2
  exit 2
fi
region=$1
prefix=$2
workspace="$(mktemp -d)"
trap 'rm -rf "$workspace"' EXIT

read_secret() {
  local name=$1
  if ! aws --no-cli-pager --region "$region" secretsmanager get-secret-value \
      --secret-id "$prefix/$name" --version-stage AWSCURRENT --query SecretString --output json |
    python3 -c 'import json,sys; value=json.load(sys.stdin); assert isinstance(value,str) and value and value.isprintable(); sys.stdout.write(value)' \
      >"$workspace/$name"; then
    printf 'Could not read %s/%s\n' "$prefix" "$name" >&2
    exit 1
  fi
}

sync_secret() {
  local namespace=$1 name=$2
  shift 2
  # Keep the serialized Secret inside the pipe, including on API errors.
  if ! kubectl -n "$namespace" create secret generic "$name" "$@" --dry-run=client -o json 2>/dev/null |
    kubectl -n "$namespace" apply --server-side --field-manager=gym-secrets-sync -f - 2>/dev/null; then
    printf 'Could not sync secret %s/%s\n' "$namespace" "$name" >&2
    exit 1
  fi
}

for name in db-app-rw app-secret-key clickhouse db-app-ro grafana; do
  read_secret "$name"
done

for namespace in "$prefix" "$prefix-monitoring"; do
  if ! kubectl get namespace "$namespace" >/dev/null 2>&1; then
    kubectl create namespace "$namespace"
  fi
done

sync_secret "$prefix" "$prefix-app-secrets" \
  --from-file="DB_PASSWORD=$workspace/db-app-rw" \
  --from-file="SECRET_KEY=$workspace/app-secret-key" \
  --from-file="CLICKHOUSE_PASSWORD=$workspace/clickhouse"
sync_secret "$prefix" "$prefix-clickhouse-secrets" \
  --from-file="CLICKHOUSE_PASSWORD=$workspace/clickhouse"
sync_secret "$prefix-monitoring" "$prefix-db-readonly" \
  --from-file="DB_PASSWORD=$workspace/db-app-ro"
printf '%s' admin >"$workspace/grafana-user"
sync_secret "$prefix-monitoring" "$prefix-grafana-secrets" \
  --from-file="admin-user=$workspace/grafana-user" --from-file="admin-password=$workspace/grafana"
