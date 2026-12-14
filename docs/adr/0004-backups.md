# 0004 - Schedule MySQL logical backups to S3

**Status** Accepted

## Context

MySQL runs on a private host with a separate EBS data disk. The variant requires a daily backup at 01:00 UTC and seven days of retention. A useful restore drill must verify application rows.

## Decision

Use the MySQL read-only identity to take a consistent `mysqldump`, compress it, verify the archive and upload it to a dedicated private S3 bucket. Schedule the command on the DB VM and apply a seven-day bucket lifecycle through Terraform. Restore to an explicitly selected schema with administrator credentials.

## Alternatives

EBS snapshots capture the volume and can complement logical backups. They do not provide the same table-level restore procedure. A Kubernetes CronJob could take the same dump but would make scheduling depend on the app cluster.

## Consequences

The scheduled job runs independently of k3s. The backup schedule implies up to roughly one day of data loss between successful jobs. The saved local drill restored three rows after deletion using an S3-compatible service. Keep the AWS drill evidence separate from the local result.

[Operations runbook](../../ops/README.md) · [S3 lifecycle definition](../../terraform/modules/storage/main.tf)
