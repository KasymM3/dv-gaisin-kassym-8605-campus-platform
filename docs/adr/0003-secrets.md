# 0003 - Synchronize AWS Secrets Manager values into k3s

**Status** Accepted

## Context

The database, application, ClickHouse and Grafana need separate credentials. Terraform needs enough metadata to create and reference secret entries. Workloads must start and rotate credentials without plaintext values in Git or CI output.

## Decision

Create placeholders in Terraform and seed values separately. Use the k3s host IAM profile to fetch scoped entries, apply namespaced Kubernetes Secrets and enable k3s encryption at rest. During MySQL rotation, stage the new credential, accept both passwords during the transition, promote the new version, restart consumers and verify them before retiring the old password.

## Alternatives

External Secrets Operator offers continuous reconciliation but adds a controller to the one-node cluster. Manual kubectl Secret creation would require copying values and would make rotation harder to repeat.

## Consequences

The deployment and rotation path must run the sync step when values change. Pods using environment variables must restart to read updated values. The rotation test confirmed HTTP 200 after restart and verified rejection of the old MySQL password with error 1045.

[Sync script](../../ops/sync-secrets.sh) · [Rotation runbook](../../terraform/README.md#mysql-roles-and-secret-delivery)
