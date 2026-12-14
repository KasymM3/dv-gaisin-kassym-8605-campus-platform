#!/usr/bin/env bash
set -euo pipefail

if [[ $# -ne 1 || ! $1 =~ ^[a-zA-Z0-9.-]+:3306$ ]]; then
  printf 'Usage: %s MYSQL_HOST:3306\n' "$0" >&2
  exit 2
fi

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
prefix=dv-gaisin-kassym-8605
namespace="$prefix-monitoring"

if [[ -z ${KUBECONFIG:-} && -r /etc/rancher/k3s/k3s.yaml ]]; then
  export KUBECONFIG=/etc/rancher/k3s/k3s.yaml
fi

for suffix in grafana-secrets db-readonly; do
  kubectl -n "$namespace" get secret "$prefix-$suffix" >/dev/null
done

helm upgrade --install "$prefix-monitoring" kube-prometheus-stack \
  --repo https://prometheus-community.github.io/helm-charts --version 96.2.1 \
  --namespace "$namespace" -f "$root/k8s/monitoring/values.yaml" --wait --timeout 7m
previous_address="$(kubectl -n "$namespace" get configmap "$prefix-monitoring-targets" \
  --ignore-not-found -o 'jsonpath={.data.mysql-address}')"
kubectl -n "$namespace" create configmap "$prefix-monitoring-targets" \
  --from-literal="mysql-address=$1" --dry-run=client -o yaml | kubectl apply -f -
kubectl -n "$namespace" create configmap "$prefix-gym-dashboard" \
  --from-file="gym-classes.json=$root/k8s/monitoring/dashboard.json" --dry-run=client -o yaml |
  kubectl label --local -f - grafana_dashboard=1 -o yaml | kubectl apply -f -
kubectl apply -f "$root/k8s/monitoring/podmonitor.yaml" \
  -f "$root/k8s/monitoring/mysql-exporter.yaml" -f "$root/k8s/monitoring/prometheusrules.yaml"
if [[ -n $previous_address && $previous_address != "$1" ]]; then
  kubectl -n "$namespace" rollout restart "deployment/$prefix-mysql-exporter"
fi

helm upgrade --install "$prefix-loki" loki \
  --repo https://grafana-community.github.io/helm-charts --version 22.0.1 \
  --namespace "$namespace" -f "$root/k8s/logging/loki-values.yaml" --wait --timeout 5m
helm upgrade --install "$prefix-alloy" alloy \
  --repo https://grafana.github.io/helm-charts --version 1.16.0 \
  --namespace "$namespace" -f "$root/k8s/logging/alloy-values.yaml" \
  --set-file "alloy.configMap.content=$root/k8s/logging/config.alloy" --wait --timeout 5m
kubectl -n "$namespace" rollout status "deployment/$prefix-mysql-exporter" --timeout=120s
