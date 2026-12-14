# Backups and observability

Run the commands from the repository root with an AWS operator profile capable of using SSM on the project's DB and k3s instances. Terraform outputs identify the hosts, MySQL address and backup bucket. The AWS CLI on the instances uses the attached instance roles.

```bash
python3 ops/aws-database.py us-east-1 dv-gaisin-kassym-8605 backups
python3 ops/aws-database.py us-east-1 dv-gaisin-kassym-8605 check-backups
python3 ops/aws-database.py us-east-1 dv-gaisin-kassym-8605 observability
```

The `database` provisioning action installs the backup schedule after MySQL schema and role verification. Run `backups` to install or update the schedule on an existing DB instance. It installs a cron job that runs every day at **01:00 UTC**. The job reads the `app_ro` secret, dumps the InnoDB tables with a consistent snapshot, validates the compressed archive and uploads it to the backed-up database's prefix in S3. Terraform manages the **seven-day** S3 lifecycle. Check the DB instance's `/var/log/gym-mysql-backup.log` for scheduled job output. The `check-backups` action runs the scheduled command immediately and tests a separate restore with three demo items in a temporary schema.

For a manual restore, create the target database first. Use a protected MySQL client configuration and explicitly name the target. A dump replaces tables in the target schema, so verify the target and suspend application writes before restoring into `campus`.

```bash
ops/restore.sh /path/to/mysql-client.cnf s3://BACKUP_BUCKET/mysql/campus/TIMESTAMP.sql.gz TARGET_DB
ops/healthcheck.sh http://APPLICATION_ADDRESS
```

Observability uses the existing Grafana and MySQL reader Secrets created by `ops/sync-secrets.sh`. The exporter connects as `app_ro`, which is also used for backups. The application connects as `app_rw`. The workload exposes Grafana, Prometheus and Loki through internal services. On the k3s instance, forward Grafana if you need an interactive view.

```bash
kubectl -n dv-gaisin-kassym-8605-monitoring port-forward svc/dv-gaisin-kassym-8605-grafana 3000:80
```

The provisioned **Gym classes — Monitoring** dashboard covers RED metrics, pods and restarts, node CPU and memory, and MySQL. Prometheus holds the three alert rules in `k8s/monitoring/prometheusrules.yaml`. Loki retains pod logs for seven days on its persistent volume. Alloy collects pod logs via the Kubernetes API. In Grafana Explore, select the Loki data source and filter by the request ID returned by the app.

```logql
{namespace="dv-gaisin-kassym-8605"} | json | request_id="gym-demo-001"
```
