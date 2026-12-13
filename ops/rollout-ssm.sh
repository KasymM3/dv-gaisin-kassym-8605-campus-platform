#!/usr/bin/env bash
set -euo pipefail

mode=${1:?Usage: rollout-ssm.sh deploy DIGEST COMMIT VERSION | rollback}
digest=${2:-}
commit=${3:-}
version=${4:-}
: "${SSM_DOCUMENT:?}" "${K3S_INSTANCE_ID:?}" "${APP_URL:?}"

if [[ $mode == deploy ]]; then
  params=$(jq -cn --arg digest "$digest" --arg commit "$commit" --arg version "$version" \
    '{Mode:["deploy"],Digest:[$digest],Commit:[$commit],Version:[$version]}')
elif [[ $mode == rollback ]]; then
  params='{"Mode":["rollback"]}'
else
  exit 2
fi

command_id=$(aws ssm send-command --document-name "$SSM_DOCUMENT" --instance-ids "$K3S_INSTANCE_ID" \
  --parameters "$params" --timeout-seconds 360 --query 'Command.CommandId' --output text)
printf 'SSM command: %s\n' "$command_id"

for attempt in {1..80}; do
  if output=$(aws ssm get-command-invocation --command-id "$command_id" --instance-id "$K3S_INSTANCE_ID" --output json 2>&1); then
    status=$(jq -r '.Status' <<< "$output")
    case "$status" in
      Success|Failed|Cancelled|TimedOut)
        jq -r '.StandardOutputContent, .StandardErrorContent | select(length > 0)' <<< "$output"
        [[ $status == Success ]] || exit 1
        break
        ;;
      Pending|InProgress|Delayed|Cancelling) ;;
      *) printf 'Unexpected SSM status: %s\n' "$status" >&2; exit 1 ;;
    esac
  elif [[ $output != *'InvocationDoesNotExist'* ]]; then
    printf '%s\n' "$output" >&2
    exit 1
  fi
  sleep 5
done
[[ ${status:-} == Success ]] || { printf 'Timed out waiting for SSM command\n' >&2; exit 1; }

if [[ $mode == rollback ]]; then
  snapshot=$(jq -r '.StandardOutputContent | split("\n")[] | select(startswith("After: ")) | ltrimstr("After: ")' <<< "$output")
  IFS=$'\t' read -r image commit version <<< "$snapshot"
  digest=${image##*@}
  [[ $digest =~ ^sha256:[0-9a-f]{64}$ ]]
  aws ecr describe-images --repository-name "$ECR_REPOSITORY" --image-ids "imageDigest=$digest" \
    --query 'imageDetails[0].{digest:imageDigest,tags:imageTags}' --output json
fi
[[ $commit =~ ^[0-9a-f]{40}$ && -n $version ]]

bash ops/healthcheck.sh "$APP_URL"
curl --fail --silent --show-error --connect-timeout 5 --max-time 15 "$APP_URL/info" |
  jq -e --arg commit "$commit" --arg version "$version" \
    'select(.git_sha == $commit and .version == $version) | {app,version,git_sha}'
