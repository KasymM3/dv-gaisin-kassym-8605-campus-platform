#!/usr/bin/env bash
set -euo pipefail

commit=${1:?Usage: publish-image.sh COMMIT_SHA [RELEASE_TAG]}
release=${2:-}
[[ $commit =~ ^[0-9a-f]{40}$ ]]
[[ -z $release || $release =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]]
: "${AWS_REGION:?}" "${ECR_REPOSITORY:?}" "${GITHUB_ENV:?}"

account=$(aws sts get-caller-identity --query Account --output text)
registry="$account.dkr.ecr.$AWS_REGION.amazonaws.com"
image="$registry/$ECR_REPOSITORY"

find_digest() {
  aws ecr describe-images --repository-name "$ECR_REPOSITORY" --image-ids "imageTag=$1" \
    --query 'imageDetails[0].imageDigest' --output text
}

if result=$(find_digest "$commit" 2>&1); then
  digest=$result
elif [[ $result == *'ImageNotFoundException'* ]]; then
  aws ecr get-login-password | docker login --username AWS --password-stdin "$registry"
  trap 'docker logout "$registry" >&2' EXIT
  docker build --pull --label "org.opencontainers.image.revision=$commit" --tag "$image:$commit" .
  docker push "$image:$commit"
  digest=$(find_digest "$commit")
else
  printf '%s\n' "$result" >&2
  exit 1
fi
[[ $digest =~ ^sha256:[0-9a-f]{64}$ ]]

if [[ -n $release ]]; then
  manifest=$(aws ecr batch-get-image --repository-name "$ECR_REPOSITORY" \
    --image-ids "imageDigest=$digest" --query 'images[0].imageManifest' --output text)
  [[ -n $manifest && $manifest != None ]]
  if result=$(find_digest "$release" 2>&1); then
    [[ $result == "$digest" ]] || { printf 'Release tag %s already points to another image\n' "$release" >&2; exit 1; }
  elif [[ $result == *'ImageNotFoundException'* ]]; then
    aws ecr put-image --repository-name "$ECR_REPOSITORY" --image-tag "$release" \
      --image-digest "$digest" --image-manifest "$manifest" --query 'image.imageId' --output json
  else
    printf '%s\n' "$result" >&2
    exit 1
  fi
fi

printf 'Image: %s:%s@%s\n' "$image" "$commit" "$digest"
printf 'IMAGE_DIGEST=%s\n' "$digest" >> "$GITHUB_ENV"
