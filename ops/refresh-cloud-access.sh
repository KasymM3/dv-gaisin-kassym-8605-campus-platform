#!/usr/bin/env bash
set -euo pipefail
umask 077

if [[ $# -ne 4 ]]; then
  printf 'Usage: %s REGION NAMESPACE ECR_REGISTRY APP_STORAGE_ROLE_ARN\n' "$0" >&2
  exit 2
fi

region=$1
namespace=$2
registry=$3
storage_role=$4
work_dir="$(mktemp -d)"
trap 'rm -rf "$work_dir"' EXIT

aws --no-cli-pager --region "$region" ecr get-authorization-token \
  --query 'authorizationData[0].authorizationToken' --output text |
  python3 -c '
import json, sys
auth = sys.stdin.read().strip()
if not auth or auth == "None":
    sys.exit("ECR returned no authorization token")
json.dump({"auths": {sys.argv[1]: {"auth": auth}}}, sys.stdout)
' "$registry" >"$work_dir/docker.json"

aws --no-cli-pager --region "$region" sts assume-role \
  --role-arn "$storage_role" --role-session-name gym-classes-pods \
  --duration-seconds 3600 --query Credentials --output json |
  python3 -c '
import json, sys
credentials = json.load(sys.stdin)
credentials["Version"] = 1
json.dump(credentials, sys.stdout)
' >"$work_dir/credentials.json"

kubectl -n "$namespace" create secret generic "$namespace-ecr" \
  --type=kubernetes.io/dockerconfigjson \
  --from-file=".dockerconfigjson=$work_dir/docker.json" --dry-run=client -o json |
  kubectl -n "$namespace" apply --server-side --field-manager=gym-cloud-access -f -

kubectl -n "$namespace" create secret generic "$namespace-s3-credentials" \
  --from-file="credentials.json=$work_dir/credentials.json" --dry-run=client -o json |
  kubectl -n "$namespace" apply --server-side --field-manager=gym-cloud-access -f -
