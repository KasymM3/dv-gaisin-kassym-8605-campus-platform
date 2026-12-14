#!/usr/bin/env python3
# The ops commands execute local tools with explicit argument lists.
# ruff: noqa: S603, S607
"""Populate empty Terraform-created Secrets Manager secrets."""

import argparse
import json
import secrets
import string
import subprocess
import tempfile
import uuid

NAMES = ("db-root", "db-admin", "db-app-rw", "db-app-ro", "app-secret-key", "clickhouse", "grafana")
SYMBOLS = "!@%_+=-"


def password():
    groups = (string.ascii_lowercase, string.ascii_uppercase, string.digits, SYMBOLS)
    characters = [secrets.choice(group) for group in groups]
    characters.extend(secrets.choice("".join(groups)) for _ in range(28))
    secrets.SystemRandom().shuffle(characters)
    return "".join(characters)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("region")
    parser.add_argument("prefix")
    args = parser.parse_args()

    def aws(*command):
        result = subprocess.run(
            ["aws", "--no-cli-pager", "--region", args.region, "secretsmanager", *command, "--output", "json"],
            capture_output=True,
            text=True,
        )
        return result

    for name in NAMES:
        secret_id = f"{args.prefix}/{name}"
        described = aws("describe-secret", "--secret-id", secret_id)
        if described.returncode:
            raise SystemExit(f"Cannot describe secret {secret_id}: {described.stderr.strip()}")
        metadata = json.loads(described.stdout)
        versions = metadata.get("VersionIdsToStages", {})
        if any("AWSCURRENT" in stages for stages in versions.values()):
            print(f"{secret_id}: existing current version retained")
            continue
        if versions:
            raise SystemExit(f"{secret_id}: versions already exist without AWSCURRENT")
        token = uuid.uuid5(uuid.NAMESPACE_URL, f"{metadata['ARN']}:initial")
        with tempfile.NamedTemporaryFile(mode="w", encoding="utf-8") as secret_file:
            secret_file.write(secrets.token_urlsafe(48) if name == "app-secret-key" else password())
            secret_file.flush()
            result = aws(
                "put-secret-value",
                "--secret-id",
                secret_id,
                "--client-request-token",
                str(token),
                "--secret-string",
                f"file://{secret_file.name}",
            )
        if result.returncode:
            raise SystemExit(f"{secret_id}: put-secret-value failed. Safe to retry seeding.")
        print(f"{secret_id}: initial version created")


if __name__ == "__main__":
    main()
