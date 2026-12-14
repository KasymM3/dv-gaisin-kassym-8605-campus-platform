#!/usr/bin/env python3
# The ops commands execute local tools with explicit argument lists.
# ruff: noqa: S603, S607
"""Operate the project database and Kubernetes secrets through AWS Systems Manager."""

import argparse
import base64
import json
import shlex
import subprocess
import tempfile
import time
import uuid
from pathlib import Path

from seed_secrets import password

ROOT = Path(__file__).resolve().parent.parent


class Project:
    def __init__(self, args):
        self.region = args.region
        self.prefix = args.prefix
        result = subprocess.run(
            ["terraform", f"-chdir={ROOT / 'terraform'}", "output", "-json"], check=True, capture_output=True, text=True
        )
        outputs = {key: item["value"] for key, item in json.loads(result.stdout).items()}
        if outputs["secret_names"]["db-app-rw"] != f"{self.prefix}/db-app-rw":
            raise SystemExit("The Terraform state does not match the selected project prefix")
        self.instances = outputs["instance_ids"]
        self.backup_bucket = outputs["s3_buckets"]["backups"]
        self.database_ip = outputs["mysql_private_ip"]
        self.secret_id = outputs["secret_names"]["db-app-rw"]
        self.repository = outputs["ecr_repository_url"]
        self.scope = shlex.join([self.region, self.prefix])

    def aws(self, *command, allow_failure=False):
        result = subprocess.run(
            ["aws", "--no-cli-pager", "--region", self.region, *command, "--output", "json"],
            capture_output=True,
            text=True,
        )
        if result.returncode:
            if allow_failure and "InvocationDoesNotExist" in result.stderr:
                return None
            raise SystemExit(f"AWS {command[0]} {command[1]} failed: {result.stderr.strip()}")
        return json.loads(result.stdout) if result.stdout else None

    def run(self, host, commands, files=None, execution_timeout=600):
        instance = self.instances[host]
        script = ["#!/bin/bash", "set -euo pipefail", "umask 077"]
        if files:
            script.extend(['workspace="$(mktemp -d)"', "trap 'rm -rf \"$workspace\"' EXIT"])
            for path in files:
                encoded = base64.b64encode(path.read_bytes()).decode()
                # Only versioned source files are sent by Run Command.
                script.append(f'printf %s {shlex.quote(encoded)} | base64 -d >"$workspace/"{shlex.quote(path.name)}')
        script.extend(commands)
        parameters = json.dumps({"commands": ["\n".join(script)], "executionTimeout": [str(execution_timeout)]})
        sent = self.aws(
            "ssm",
            "send-command",
            "--instance-ids",
            instance,
            "--document-name",
            "AWS-RunShellScript",
            "--timeout-seconds",
            "120",
            "--parameters",
            parameters,
        )
        command_id = sent["Command"]["CommandId"]
        print(f"SSM {host} {instance} command {command_id}", flush=True)
        deadline = time.monotonic() + execution_timeout + 130
        while time.monotonic() < deadline:
            invocation = self.aws(
                "ssm",
                "get-command-invocation",
                "--instance-id",
                instance,
                "--command-id",
                command_id,
                allow_failure=True,
            )
            if invocation and invocation["Status"] not in {"Pending", "InProgress", "Delayed", "Cancelling"}:
                for key in ("StandardOutputContent", "StandardErrorContent"):
                    if invocation[key].strip():
                        print(invocation[key].strip(), flush=True)
                if invocation["Status"] == "Success":
                    return
                raise SystemExit(f"Run Command ended in {invocation['Status']}: {command_id}")
            time.sleep(3)
        raise SystemExit(f"Run Command exceeded the wait deadline: {command_id}")

    def database(self):
        files = [ROOT / "ops/mysql-accounts.py", ROOT / "app/sql/mysql_schema.sql", ROOT / "app/sql/mysql_roles.sql"]
        self.run(
            "db",
            [
                "cloud-init status --wait",
                "systemctl is-active gym-mysql",
                "findmnt --mountpoint /var/lib/gym-mysql/data --output TARGET,SOURCE,FSTYPE",
                'install -D -m 0750 "$workspace/mysql-accounts.py" /opt/gym/ops/mysql-accounts.py',
                'install -D -m 0644 "$workspace/mysql_schema.sql" /opt/gym/app/sql/mysql_schema.sql',
                'install -D -m 0644 "$workspace/mysql_roles.sql" /opt/gym/app/sql/mysql_roles.sql',
                "timeout 180 bash -c 'until docker exec gym-mysql mysqladmin --silent ping 2>/dev/null; "
                "do sleep 4; done'",
                f"python3 /opt/gym/ops/mysql-accounts.py initialize {self.scope}",
                f"python3 /opt/gym/ops/mysql-accounts.py verify {self.scope}",
            ],
            files,
        )
        self.backups()

    def backups(self):
        scripts = [
            "backup.sh",
            "backup-from-aws.sh",
            "install-backups.sh",
            "mysql-client.sh",
            "restore.sh",
            "verify-restore.sh",
        ]
        args = shlex.join([self.region, self.prefix, self.backup_bucket])
        self.run(
            "db",
            [
                f'bash "$workspace/install-backups.sh" {args}',
                f"cat /etc/cron.d/{self.prefix}-backup",
                "systemctl is-active crond",
            ],
            [ROOT / "ops" / name for name in scripts],
        )

    def check_backups(self):
        args = shlex.join([self.region, self.prefix, self.backup_bucket])
        self.run(
            "db",
            [
                f"test -s /etc/cron.d/{self.prefix}-backup",
                f"/usr/bin/flock -w 60 /run/gym-mysql-backup.lock /opt/gym/ops/backup-from-aws.sh {args} "
                "| tee -a /var/log/gym-mysql-backup.log",
                "export GYM_MYSQL_CONTAINER=gym-mysql",
                f"export AWS_DEFAULT_REGION={shlex.quote(self.region)}",
                "source /opt/gym/ops/mysql-client.sh",
                'config="$(mktemp)"',
                "trap 'rm -f \"$config\"' EXIT",
                f'read_mysql_secret {shlex.join([self.region, self.prefix + "/db-root", "root"])} >"$config"',
                f'/opt/gym/ops/verify-restore.sh "$config" {shlex.quote(self.backup_bucket)}',
            ],
        )
        lifecycle = self.aws("s3api", "get-bucket-lifecycle-configuration", "--bucket", self.backup_bucket)
        rule = next((item for item in lifecycle["Rules"] if item["ID"] == "expire-backups"), {})
        if rule.get("Status") != "Enabled" or rule.get("Expiration", {}).get("Days") != 7:
            raise SystemExit("Expected an active seven-day S3 backup expiry")
        print("S3 lifecycle expire-backups: enabled, 7 days")

    def observability(self):
        paths = [
            "ops/deploy-observability.sh",
            "k8s/monitoring/values.yaml",
            "k8s/monitoring/podmonitor.yaml",
            "k8s/monitoring/mysql-exporter.yaml",
            "k8s/monitoring/prometheusrules.yaml",
            "k8s/monitoring/dashboard.json",
            "k8s/logging/loki-values.yaml",
            "k8s/logging/alloy-values.yaml",
            "k8s/logging/config.alloy",
        ]
        self.run(
            "k3s",
            [
                'mkdir -p "$workspace/ops" "$workspace/k8s/monitoring" "$workspace/k8s/logging"',
                *[f'mv "$workspace/{Path(name).name}" "$workspace/{name}"' for name in paths],
                f'bash "$workspace/ops/deploy-observability.sh" {shlex.quote(self.database_ip + ":3306")}',
            ],
            [ROOT / name for name in paths],
            execution_timeout=1200,
        )

    def sync(self):
        self.run(
            "k3s",
            [
                "cloud-init status --wait",
                "systemctl is-active k3s",
                "k3s secrets-encrypt status",
                'install -D -m 0750 "$workspace/sync-secrets.sh" /opt/gym/ops/sync-secrets.sh',
                f"/opt/gym/ops/sync-secrets.sh {self.scope}",
                f"kubectl -n {self.prefix} get secrets",
                f"kubectl -n {self.prefix}-monitoring get secrets",
            ],
            [ROOT / "ops/sync-secrets.sh"],
        )

    def network(self):
        self.run(
            "k3s",
            [
                f"timeout 8 bash -c {shlex.quote(f': </dev/tcp/{self.database_ip}/3306')}",
                f"printf '%s\\n' 'k3s can connect to private MySQL at {self.database_ip}:3306'",
            ],
        )

    def smoke(self, image):
        if not image.startswith(self.repository + ":rotation-check-"):
            raise SystemExit("Use a rotation-check image in the project's ECR repository")
        registry = self.repository.split("/")[0]
        deployment = f"{self.prefix}-rotation-check"
        self.run(
            "k3s",
            [
                'export DOCKER_CONFIG="$(mktemp -d)"',
                "trap 'rm -rf \"$DOCKER_CONFIG\"' EXIT",
                f"aws --region {self.region} ecr get-login-password | "
                f"docker login --username AWS --password-stdin {registry}",
                f"docker pull {shlex.quote(image)}",
                f"docker save {shlex.quote(image)} | k3s ctr images import -",
                f"""kubectl apply -f - <<'YAML'
apiVersion: apps/v1
kind: Deployment
metadata:
  name: {deployment}
  namespace: {self.prefix}
spec:
  replicas: 1
  selector:
    matchLabels:
      app: {deployment}
  template:
    metadata:
      labels:
        app: {deployment}
    spec:
      containers:
        - name: gym-classes
          image: {image}
          imagePullPolicy: Never
          envFrom:
            - secretRef:
                name: {self.prefix}-app-secrets
          env:
            - name: APP_NAME
              value: Gym classes
            - name: APP_OWNER
              value: Gym classes
            - name: DB_AUTO_CREATE_SCHEMA
              value: "false"
            - name: PASSWORD_MIN_LENGTH
              value: "13"
            - name: DB_URL
              value: 'mysql+pymysql://app_rw:${{DB_PASSWORD}}@{self.database_ip}:3306/campus'
          readinessProbe:
            httpGet:
              port: 8000
              path: /readyz
            periodSeconds: 3
YAML""",
                *self.health(deployment),
            ],
        )

    def health(self, deployment):
        check = (
            "import json, urllib.request; "
            "ready = urllib.request.urlopen('http://127.0.0.1:8000/readyz', timeout=5); "
            "items = urllib.request.urlopen('http://127.0.0.1:8000/api/items', timeout=5); "
            "records = json.load(items); assert isinstance(records, list); "
            "print(f'/readyz HTTP {ready.status}; /api/items HTTP {items.status}; records: {len(records)}')"
        )
        return [
            f"kubectl -n {self.prefix} rollout status deployment/{deployment} --timeout=180s",
            f"kubectl -n {self.prefix} exec deployment/{deployment} -- python -c {shlex.quote(check)}",
        ]

    def rotate(self, deployment):
        secret_name = f"{self.prefix}-app-secrets"
        verify_ref = """
import json
import sys

containers = json.load(sys.stdin)["spec"]["template"]["spec"]["containers"]
app = next(container for container in containers if container["name"] == "gym-classes")
env = {entry["name"]: entry for entry in app.get("env", [])}
explicit = env.get("DB_PASSWORD")
if explicit:
    ref = explicit.get("valueFrom", {}).get("secretKeyRef", {})
    using_synced_secret = ref.get("name") == sys.argv[1] and ref.get("key") == "DB_PASSWORD"
else:
    using_synced_secret = any(
        source.get("secretRef", {}).get("name") == sys.argv[1] and not source.get("prefix")
        for source in app.get("envFrom", [])
    )
if not using_synced_secret or "DB_PASSWORD_FILE" in env:
    sys.exit("deployment must read DB_PASSWORD from the synced secret")
"""
        metadata = self.aws("secretsmanager", "describe-secret", "--secret-id", self.secret_id)
        versions = {stage: version for version, stages in metadata["VersionIdsToStages"].items() for stage in stages}
        current = versions["AWSCURRENT"]
        pending = versions.get("AWSPENDING")
        check_deployment = [
            f"kubectl -n {self.prefix} get deployment {deployment} -o json | "
            f"python3 -c {shlex.quote(verify_ref)} {secret_name}"
        ]
        if pending is None:
            check_deployment.extend(self.health(deployment))
        self.run("k3s", check_deployment)
        if pending is None:
            pending = str(uuid.uuid4())
            with tempfile.NamedTemporaryFile(mode="w", encoding="utf-8") as candidate:
                candidate.write(password())
                candidate.flush()
                self.aws(
                    "secretsmanager",
                    "put-secret-value",
                    "--secret-id",
                    self.secret_id,
                    "--client-request-token",
                    pending,
                    "--version-stages",
                    "AWSPENDING",
                    "--secret-string",
                    f"file://{candidate.name}",
                )
            print(f"Created AWSPENDING version {pending}", flush=True)
        if current != pending:
            self.run("db", [f"python3 /opt/gym/ops/mysql-accounts.py prepare-rotation {self.scope}"])
            self.aws(
                "secretsmanager",
                "update-secret-version-stage",
                "--secret-id",
                self.secret_id,
                "--version-stage",
                "AWSCURRENT",
                "--move-to-version-id",
                pending,
                "--remove-from-version-id",
                current,
            )
            print(f"Promoted {pending} to AWSCURRENT", flush=True)
        self.run(
            "k3s",
            [
                f"/opt/gym/ops/sync-secrets.sh {self.scope}",
                f"kubectl -n {self.prefix} rollout restart deployment/{deployment}",
                *self.health(deployment),
            ],
        )
        self.run("db", [f"python3 /opt/gym/ops/mysql-accounts.py finish-rotation {self.scope}"])
        metadata = self.aws("secretsmanager", "describe-secret", "--secret-id", self.secret_id)
        if "AWSPENDING" in metadata["VersionIdsToStages"][pending]:
            self.aws(
                "secretsmanager",
                "update-secret-version-stage",
                "--secret-id",
                self.secret_id,
                "--version-stage",
                "AWSPENDING",
                "--remove-from-version-id",
                pending,
            )
        self.run("k3s", self.health(deployment))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("region")
    parser.add_argument("prefix")
    sub = parser.add_subparsers(dest="action", required=True)
    for action in ("database", "sync", "network", "remove-smoke", "backups", "check-backups", "observability"):
        sub.add_parser(action)
    sub.add_parser("smoke").add_argument("image")
    sub.add_parser("rotate").add_argument("deployment")
    args = parser.parse_args()

    if not all(
        value and all(char in "abcdefghijklmnopqrstuvwxyz0123456789-" for char in value)
        for value in (args.region, args.prefix, getattr(args, "deployment", args.prefix))
    ):
        parser.error("Region, prefix and deployment must contain only lowercase letters, digits and dashes")
    project = Project(args)
    if args.action == "smoke":
        project.smoke(args.image)
    elif args.action == "rotate":
        project.rotate(args.deployment)
    elif args.action == "remove-smoke":
        project.run(
            "k3s", [f"kubectl -n {args.prefix} delete deployment/{args.prefix}-rotation-check --ignore-not-found"]
        )
    else:
        getattr(project, args.action.replace("-", "_"))()


if __name__ == "__main__":
    main()
