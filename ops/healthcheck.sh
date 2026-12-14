#!/usr/bin/env bash
set -euo pipefail

if [[ $# -ne 1 || ! $1 =~ ^https?://[^[:space:]]+$ ]]; then
  printf 'Usage: %s BASE_URL\n' "$0" >&2
  exit 2
fi

base=${1%/}
for endpoint in healthz readyz; do
  curl --fail --silent --show-error --connect-timeout 5 --max-time 15 "$base/$endpoint"
  printf '\n'
done
printf 'Health check passed\n'
