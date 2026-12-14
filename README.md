# Gym classes — CSS4003 DevOps 2

Gym classes is a FastAPI service for scheduling yoga, boxing and other fitness classes. It stores classes in MySQL, records activity in ClickHouse and stores uploaded files locally or in S3. It starts from the [CSS4003 DevOps 2 template](https://github.com/weeebdev-edu/css4003-final-project).

## Architecture

```mermaid
flowchart LR
    Client[Browser or API client]
    GH[GitHub Actions]
    ECR[Amazon ECR]
    SSM[AWS Systems Manager]
    SM[AWS Secrets Manager]
    S3[Amazon S3: uploads and backups]
    subgraph VPC["AWS VPC · us-east-1"]
        subgraph Public["Public subnet · 10.60.1.0/24"]
            subgraph Node["Single k3s EC2"]
                Ingress[Traefik]
                App[Gym classes pods]
                CH[ClickHouse + PVC]
                Prom[Prometheus + Grafana]
                Alloy[Alloy → Loki]
            end
            NAT[EC2 NAT instance]
        end
        subgraph Private["Private subnet · 10.60.11.0/24"]
            MySQL[Self-hosted MySQL + EBS]
        end
    end
    Client --> Ingress --> App
    App --> MySQL
    App --> CH
    App --> S3
    MySQL -->|scheduled dumps| S3
    MySQL -->|outbound HTTPS| NAT
    GH -->|OIDC session and image push| ECR
    GH --> SSM --> Node
    ECR --> Node
    SM -->|secret sync| Node
    SM --> MySQL
    Prom --> App
    Prom -->|MySQL exporter| MySQL
    App --> Alloy
    Alloy --> Prom
```

Traefik is the public entry point. MySQL has no public IPv4 and accepts port 3306 only from the k3s security group. AWS Systems Manager provides host access. Grafana, Prometheus, Loki and ClickHouse are internal services.

## Variant settings

The workload uses self-hosted MySQL, ClickHouse analytics, one k3s node and Loki with Alloy. Application and database passwords require at least 13 characters and a symbol. The CPU scaling target is 60%. Prometheus alerts when 5xx responses exceed 3% or p95 latency exceeds 600 ms. MySQL backups run at 01:00 UTC daily and expire after seven days.

## Technologies

FastAPI and SQLAlchemy, Docker Compose, MySQL 8.4, ClickHouse, AWS EC2 and VPC, Systems Manager, Secrets Manager, S3, ECR, Terraform, k3s and Traefik, Prometheus and Grafana, Loki and Alloy, GitHub Actions.

## Local development

Install Docker and Compose. Copy the environment example, generate a unique `SECRET_KEY` and replace the example passwords.

```bash
cp .env.example .env
docker compose up -d --build --wait
curl -fsS http://localhost:8000/readyz
curl -fsS http://localhost:8000/info
curl -fsS -X POST http://localhost:8000/api/items \
  -H 'Content-Type: application/json' \
  -d '{"title":"Morning Yoga","description":"Monday at 09:00"}'
curl -fsS http://localhost:8000/api/items
make venv && make lint && make test
```

Visit [the local API documentation](http://localhost:8000/docs). Set `APP_PORT=8080` if port 8000 is in use. Add `--profile monitoring` for the Compose monitoring stack. On the default profile the application uses MySQL and ClickHouse.

```bash
docker compose exec -T clickhouse sh -c '
  clickhouse-client --user "$CLICKHOUSE_USER" --password "$CLICKHOUSE_PASSWORD" \
    --query "SELECT action, count() FROM campus.events GROUP BY action"
'
```

PostgreSQL remains available for local development. Start `postgres` with `--profile postgres` and set `DB_URL=postgresql+psycopg://app_rw:${DB_PASSWORD}@postgres:5432/campus` in `.env` before restarting the application. Compose binds the application to localhost.

### Application configuration

| Variable | Purpose |
|---|---|
| `SECRET_KEY` | Required app secret of at least 32 characters. |
| `DB_URL`, `DB_PASSWORD` | Default engine is MySQL. The app URL-encodes the password when expanding the URL. |
| `CLICKHOUSE_URL`, `CLICKHOUSE_PASSWORD` | Enable analytics and supply its credential. |
| `DB_AUTO_CREATE_SCHEMA` | Enable for local development. AWS initializes the schema with the DB administrator. |
| `APP_NAME`, `APP_OWNER`, `APP_VERSION`, `GIT_SHA` | Display and deployment metadata. |
| `STORAGE_BACKEND`, `BUCKET` | Select local, S3 or GCS storage and give its target path or bucket. |
| `LOG_LEVEL`, `LOG_FORMAT`, `PASSWORD_MIN_LENGTH` | Runtime logging and password checking. |

Secrets can also come from a mounted file using the corresponding `*_FILE` environment variable. Health probes are `GET /healthz` and `GET /readyz`. `GET /info` identifies the deployed version, `GET /metrics` exposes Prometheus metrics, and `POST /api/admin/check-password` checks the password policy.

## AWS infrastructure

Terraform provisions the VPC, public and private subnets, three EC2 instances, the NAT route, the S3 gateway endpoint, ECR, S3 and Secrets Manager placeholders. The cloud arrangement uses an 8 GiB `m7i-flex.large` for k3s, a `t3.small` for private MySQL and a `t3.micro` NAT instance. The MySQL data disk is a separate encrypted gp3 volume. The deployment uses EC2 instance profiles, and CI uses short-lived AWS sessions.

## Deployment from scratch

1. Use an AWS operator profile with access to the resources described in [the Terraform guide](terraform/README.md). In `terraform/`, copy `terraform.tfvars.example` to `terraform.tfvars`, run `terraform init`, `terraform validate` and `terraform plan -out=aws.tfplan`. Review the plan before `terraform apply aws.tfplan`.
2. From the repository root, seed AWS Secrets Manager and initialize the schema, users and backup schedule. Run the following after the instances register with SSM.

   ```bash
   region=us-east-1
   prefix=dv-gaisin-kassym-8605
   python3 ops/seed_secrets.py "$region" "$prefix"
   python3 ops/aws-database.py "$region" "$prefix" database
   python3 ops/aws-database.py "$region" "$prefix" network
   ```

3. Build an amd64 app image from a recorded Git SHA and push it to the ECR repository obtained from `terraform output -raw ecr_repository_url`. Deploy its digest using [the k3s runbook](k8s/README.md). Validate `/readyz` and `/info` against `terraform output -raw application_url`.
4. To install or verify backup scheduling and deploy Helm-based observability, follow [the operations runbook](ops/README.md). Check available memory on the node before installing the observability stack.
5. Configure GitHub OIDC, repository variables and the protected `prod` environment using [the CI/CD Terraform guide](https://github.com/KasymM3/dv-gaisin-kassym-8605-campus-platform/tree/main/terraform/cicd). That stack needs the existing ECR repository and tagged k3s instance.

## Database roles

| Identity | Grants | Use |
|---|---|---|
| `admin` | Schema DDL and SELECT | Applies schema changes locally on the MySQL server. |
| `app_rw` | SELECT, INSERT, UPDATE and DELETE on `campus.items` | FastAPI application. |
| `app_ro` | SELECT on `campus.*` | Backups and the MySQL exporter. |

In the AWS test, `app_ro` was denied INSERT and `app_rw` was denied DROP on a disposable table. MySQL rejected a 12-character password and a longer password without a symbol. See [role definitions](app/sql/mysql_roles.sql).

## Secret management

Terraform creates named Secrets Manager entries. Seed or rotate values outside Terraform. A privileged host process reads the required entries through its EC2 role and applies namespaced Kubernetes Secrets. k3s encrypts its Secret data at rest. The application reads the database and analytics credentials from its Kubernetes configuration. Its S3 access uses a separate S3-only role and periodically refreshed temporary credentials. The backup/read-only credential is separate from `app_rw`. Follow [the rotation procedure](terraform/README.md#mysql-roles-and-secret-delivery) when changing a deployed database credential.

## Backup and restore

`ops/install-backups.sh` configures the DB VM to run daily at `0 1 * * *` UTC. `ops/backup.sh` takes a consistent MySQL dump, validates the compressed archive and uploads it to private S3. The backup bucket lifecycle expires objects after seven days. Run the restore drill against a disposable schema and verify the rows before and after. See [backup and restore commands](ops/README.md).

## CI/CD pipeline

Pull requests must pass the `merge-gate` on protected `main`. CI runs lint, tests, container build, Trivy image vulnerability, image secret and IaC scans, Gitleaks, pip-audit and password-policy tests. A merge to `main` publishes an image tagged with its Git SHA, and SSM deploys the image digest to k3s while five workers check public requests for at least 120 seconds. A `v*` tag starts the semver pipeline behind manual approval in `prod`.

[Blocked password-policy run](https://github.com/KasymM3/dv-gaisin-kassym-8605-campus-platform/actions/runs/48979495955) · [CD after the infrastructure merge](https://github.com/KasymM3/dv-gaisin-kassym-8605-campus-platform/actions/runs/49307384207) · [Approved v0.1.0 deploy](https://github.com/KasymM3/dv-gaisin-kassym-8605-campus-platform/actions/runs/49112164001/attempts/3)

## Monitoring and logging

Prometheus scrapes the app, node and MySQL exporter. Grafana provisions the [dashboard](k8s/monitoring/dashboard.json), and Prometheus loads the [three alert rules](k8s/monitoring/prometheusrules.yaml). Alloy sends pod logs to Loki, which retains logs on disk for seven days. On the k3s host, forward the internal Grafana service as shown in [the operations runbook](ops/README.md#backups-and-observability) to view the dashboard or query Loki.

```logql
{namespace="dv-gaisin-kassym-8605"} | json | request_id="gym-demo-001"
```

## Rollback

```bash
gh workflow run rollback.yml --ref main
```

The workflow checks that the previous ECR digest is available, restores the previous Kubernetes revision and checks the live SHA. Keep the relevant ECR images until the rollback window closes. [Verified rollback run](https://github.com/KasymM3/dv-gaisin-kassym-8605-campus-platform/actions/runs/49110589885)

## Troubleshooting

| Command | When to use it |
|---|---|
| `sudo kubectl get pods -A` | Find unready Pods, restarts or Pending scheduling. |
| `sudo kubectl describe pod POD_NAME -n NAMESPACE` | Check probe failures, scheduling events and image pulls. |
| `sudo kubectl logs POD_NAME -n NAMESPACE` | Inspect app and container errors. Add `--previous` after a restart. |
| `sudo journalctl -u k3s --since '15 minutes ago'` | Investigate k3s startup, API or node pressure issues on the host. |
| `sudo ss -tulpn` | Check listeners and port conflicts on a host. |
| `curl -fsS "$APP_URL/readyz"` | Check public routing and app readiness, including MySQL and storage. |

## Cost estimate

The AWS configuration is estimated at **$109.44 per 730-hour month** before credits and taxes after the k3s resize, using the assumptions in [the cost breakdown](docs/aws-cost-estimate.md). The account-wide AWS Budget is **$120/month** before credits, with email alerts at 80% and 100%. The private subnet uses a NAT instance. Before teardown, preserve the needed data and evidence outside the stack. Remove the CI/CD Terraform stack before the foundation stack.

## Demo video

[Gym classes AWS walkthrough (MP4)](https://github.com/KasymM3/dv-gaisin-kassym-8605-campus-platform/releases/download/v1.0.0/gym-classes-demo.mp4)

## Architecture decisions

- [0001 · One-node k3s](docs/adr/0001-k3s.md)
- [0002 · Loki and Alloy](docs/adr/0002-logging.md)
- [0003 · Secrets Manager and Kubernetes Secret sync](docs/adr/0003-secrets.md)
- [0004 · MySQL dumps to S3](docs/adr/0004-backups.md)
