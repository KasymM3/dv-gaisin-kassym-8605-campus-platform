# Gym classes — CSS4003 DevOps 2

Gym classes is a service for scheduling classes such as yoga, boxing and fitness training. It is based on the [CSS4003 DevOps 2 course template](https://github.com/weeebdev-edu/css4003-final-project).

## What the app does

- Stores gym classes (title and description) in MySQL.
- Records class changes as analytics events in ClickHouse.
- Supports local attachments and exposes health checks, Prometheus metrics and JSON logs.

## Run locally

Install Docker with Compose, then copy the example configuration. In `.env`,
replace the example credentials and generate a unique `SECRET_KEY` using the command
in the file. MySQL and ClickHouse passwords are URL-encoded by the application.

```bash
cp .env.example .env
docker compose up -d --build --wait
curl -fsS http://localhost:8000/readyz
curl -fsS http://localhost:8000/info
curl -fsS -X POST http://localhost:8000/api/items \
  -H 'Content-Type: application/json' \
  -d '{"title":"Morning Yoga","description":"Monday at 09:00"}'
curl -fsS http://localhost:8000/api/items
```

The app binds to localhost. Interactive docs are at `http://localhost:8000/docs`.
Use `APP_PORT=8080 docker compose up -d --build --wait` if port 8000 is in use.
Add `--profile monitoring` to start local Prometheus and Grafana.

To inspect ClickHouse, run the query from inside its container:

```bash
docker compose exec -T clickhouse sh -c '
  clickhouse-client --user "$CLICKHOUSE_USER" --password "$CLICKHOUSE_PASSWORD" \
    --query "SELECT action, count() FROM campus.events GROUP BY action"
'
```

The application still supports PostgreSQL. To use it for local development, start
the additional service with `--profile postgres`, set `DB_URL` in `.env` to
`'postgresql+psycopg://app_rw:${DB_PASSWORD}@postgres:5432/campus'`, and start
PostgreSQL before switching the app over.

Run lint and unit tests with `make venv && make lint && make test`.

## Configuration (environment variables)

Every setting is an environment variable. **Any secret can instead be read from
a file**: set `NAME_FILE=/path/to/file` (this is how Kubernetes and Docker
secrets are mounted).

| Variable | Required | Example / default | Meaning |
|---|---|---|---|
| `SECRET_KEY` | **yes** | 48 random chars | App secret. The app refuses to start if it's missing or shorter than 32 characters. |
| `DB_URL` | **yes** | `mysql+pymysql://app_rw:${DB_PASSWORD}@mysql:3306/campus` | Database. Use `mysql+pymysql://...` for MySQL. |
| `DB_PASSWORD` | if `DB_URL` has `${DB_PASSWORD}` | from your secret manager | Filled into `DB_URL` and URL-encoded by the app. |
| `CLICKHOUSE_URL` | no | `clickhouse://analytics:${CLICKHOUSE_PASSWORD}@clickhouse:8123/campus` | Enables the ClickHouse events table. |
| `CLICKHOUSE_PASSWORD` | if `CLICKHOUSE_URL` has `${CLICKHOUSE_PASSWORD}` | from your secret manager | Filled into `CLICKHOUSE_URL` and URL-encoded. |
| `STORAGE_BACKEND` | no | `local` · `s3` · `gcs` | Where attachments go. |
| `BUCKET` | for s3/gcs | `ivanov-230103-files` | Bucket name (or a folder for `local`). |
| `APP_NAME` | no | `Gym classes` | Shown on the home page. |
| `APP_OWNER` | no | `Local developer` | Display name shown on `/` and `/info`. |
| `APP_VERSION`, `GIT_SHA` | no | set by your CI | Shown on `/info`; useful to prove which release is running. |
| `LOG_LEVEL`, `LOG_FORMAT` | no | `INFO`, `json` | Logging. Keep JSON in production. |
| `PASSWORD_MIN_LENGTH` | no | `13` | Required minimum length for this deployment. A special character is also required. |

Cloud credentials are **not** configured here. boto3 (AWS) and
google-cloud-storage (GCP) use their default credential chains: an instance
role or service account in the cloud, `AWS_ENDPOINT_URL` for local emulators.
Never put access keys in the image, the repo or `.env` files you commit.

## Endpoints

| Method & path | What it does |
|---|---|
| `GET /` | HTML page with app name, owner, version and the host that served it |
| `GET /info` | JSON: version, git sha, hostname, db engine, storage backend |
| `GET /healthz` | Liveness: the process is up (no dependencies checked) |
| `GET /readyz` | Readiness: database and storage reachable, else **503** |
| `GET /metrics` | Prometheus: `http_requests_total`, `http_request_duration_seconds`, `items_total`, `db_up` |
| `GET/POST /api/items` | List (with `limit`, `offset`) / create items |
| `GET/PUT/DELETE /api/items/{id}` | Read / update / delete one item |
| `POST/GET /api/items/{id}/attachment` | Upload / download a file (multipart field `file`, max 10 MB) |
| `POST /api/admin/check-password` | `{"password": "..."}` → which policy rules pass |

Interactive API docs: `http://localhost:8000/docs`.

## What's in the repo

```
app/                 the service (FastAPI, SQLAlchemy, prometheus-client)
app/sql/             EXAMPLE least-privilege roles for PostgreSQL / MySQL, ClickHouse DDL
tests/               pytest suite (uses SQLite, no services needed)
Dockerfile           multi-stage, non-root, with HEALTHCHECK
compose.yaml         LOCAL development only
deploy/local/        Prometheus + Grafana config for the local monitoring profile
.github/workflows/   CI: lint, tests, builds and security gates
```


## Pull request checks

Open changes as pull requests against protected `main`. CI runs Ruff, Pytest,
the variant password policy tests, a container build with Trivy image scanning,
Gitleaks over the Git history, pip-audit and Trivy configuration scanning.
The required `merge-gate` reports success only when every job succeeds.
