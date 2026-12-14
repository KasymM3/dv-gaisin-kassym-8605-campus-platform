#!/usr/bin/env bash
set -euo pipefail
umask 077

prefix=dv-gaisin-kassym-8605
if [[ $# -ne 7 || ! $1 =~ ^[a-z]{2}-[a-z]+-[0-9]+$ ||
      ! $2 =~ ^10\.60\.[0-9]{1,3}\.[0-9]{1,3}$ ||
      ! $3 =~ ^[a-z0-9][a-z0-9-]{1,61}[a-z0-9]$ ||
      ! $4 =~ ^[0-9]{12}\.dkr\.ecr\.$1\.amazonaws\.com/$prefix-app$ ||
      ! $5 =~ ^[0-9a-f]{40}$ ||
      ! $6 =~ ^sha256:[0-9a-f]{64}$ ||
      ! $7 =~ ^arn:aws:iam::[0-9]{12}:role/$prefix-app-storage$ ]]; then
  printf 'Usage: %s REGION MYSQL_IP STORAGE_BUCKET ECR_REPOSITORY GIT_SHA IMAGE_DIGEST APP_STORAGE_ROLE_ARN\n' "$0" >&2
  exit 2
fi

region=$1
mysql_ip=$2
bucket=$3
repository=$4
git_sha=$5
digest=$6
storage_role=$7
repo_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
work_dir="$(mktemp -d)"
trap 'rm -rf "$work_dir"' EXIT

kubectl apply --server-side --field-manager=gym-deploy -f "$repo_dir/k8s/namespace.yaml"
kubectl apply --server-side --field-manager=gym-deploy -f "$repo_dir/k8s/hpa.yaml"
"$repo_dir/ops/sync-secrets.sh" "$region" "$prefix"

install -D -m 0750 "$repo_dir/ops/refresh-cloud-access.sh" /opt/gym/ops/refresh-cloud-access.sh

cat >/etc/systemd/system/gym-cloud-access.service <<UNIT
[Unit]
Description=Refresh Gym classes ECR and S3 credentials
After=network-online.target k3s.service
Wants=network-online.target
Requires=k3s.service

[Service]
Type=oneshot
ExecStart=/opt/gym/ops/refresh-cloud-access.sh $region $prefix ${repository%%/*} $storage_role
UNIT

cat >/etc/systemd/system/gym-cloud-access.timer <<'UNIT'
[Unit]
Description=Refresh Gym classes AWS credentials every 20 minutes

[Timer]
OnBootSec=2min
OnUnitActiveSec=20min
AccuracySec=30s

[Install]
WantedBy=timers.target
UNIT

systemctl daemon-reload
for attempt in {1..6}; do
  if systemctl start gym-cloud-access.service; then
    break
  fi
  if (( attempt == 6 )); then
    journalctl -u gym-cloud-access.service -n 30 --no-pager >&2
    exit 1
  fi
  sleep 10
done
systemctl enable --now gym-cloud-access.timer

sed -e "s|DEPLOY_AWS_REGION|$region|g" \
    -e "s|DEPLOY_STORAGE_BUCKET|$bucket|g" \
    -e "s|DEPLOY_MYSQL_IP|$mysql_ip|g" \
    "$repo_dir/k8s/configmap.yaml" >"$work_dir/configmap.yaml"

sed -e "s|registry.invalid/gym-classes:git-sha|$repository:$git_sha@$digest|g" \
    -e "s|DEPLOY_APP_VERSION|git-${git_sha:0:12}|g" \
    -e "s|DEPLOY_GIT_SHA|\"$git_sha\"|g" \
    "$repo_dir/k8s/deployment.yaml" >"$work_dir/deployment.yaml"

kubectl apply --server-side --field-manager=gym-deploy \
  -f "$work_dir/configmap.yaml" -f "$repo_dir/k8s/clickhouse"
kubectl -n "$prefix" rollout status "statefulset/$prefix-clickhouse" --timeout=220s

kubectl apply --server-side --field-manager=gym-deploy \
  -f "$work_dir/deployment.yaml" \
  -f "$repo_dir/k8s/service.yaml" -f "$repo_dir/k8s/ingress.yaml"
kubectl -n "$prefix" rollout status "deployment/$prefix-app" --timeout=220s

for attempt in {1..30}; do
  ready="$(kubectl -n "$prefix" get deployment "$prefix-app" -o jsonpath='{.status.availableReplicas}')"
  if (( ${ready:-0} >= 2 )); then
    kubectl -n "$prefix" get deployment,pods,service,ingress,hpa,pvc -o wide
    systemctl list-timers --all gym-cloud-access.timer --no-pager
    exit 0
  fi
  sleep 3
done
printf 'Fewer than two app replicas are available\n' >&2
exit 1
