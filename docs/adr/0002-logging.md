# 0002 - Collect Kubernetes logs with Loki and Alloy

**Status** Accepted

## Context

The variant specifies Loki and Alloy. FastAPI emits structured JSON on stdout with a `request_id`. The platform needs to trace a single request across its pods using Grafana.

## Decision

Run Loki as a single binary with a persistent volume and seven-day log retention. Run Alloy in k3s with discovery and access to pod logs, attach namespace and pod labels, and send streams to Loki. Filter the JSON field `request_id` at query time to keep it outside the index.

## Alternatives

CloudWatch with Fluent Bit would move collection and storage to AWS and change the assigned stack. Distributed Loki introduces extra components and resource overhead for a single-node workload.

## Consequences

Operators can look up an ID in Grafana without visiting each pod. Disk and memory use still need monitoring. The single Loki volume shares the node's failure domain. The saved trace and dashboard evidence came from a reproducible local k3s run.

[Logging configuration](../../k8s/logging/)
