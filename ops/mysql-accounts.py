#!/usr/bin/env python3
# The ops commands execute local tools with explicit argument lists.
# ruff: noqa: S603, S607
"""Initialize and verify local MySQL accounts and manage dual-password rotation."""

import argparse
import json
import re
import subprocess
import uuid
from pathlib import Path

CLIENT = r"""
set -eu
umask 077
IFS= read -r password
options="$(mktemp)"
trap 'rm -f "$options"' EXIT
printf '[client]\npassword="%s"\n' "$password" > "$options"
unset password
mysql --defaults-extra-file="$options" --batch --skip-column-names "$@"
"""
ADMIN_GRANT = "GRANT SELECT, CREATE, ALTER, DROP, INDEX, REFERENCES ON campus.* TO 'admin'@'localhost';"
ACCOUNTS = (("admin", "localhost"), ("app_rw", "%"), ("app_ro", "%"))
POLICY_SQL = """
SET PERSIST validate_password.policy = 'MEDIUM';
SET PERSIST validate_password.length = 13;
SET PERSIST validate_password.special_char_count = 1;
SET PERSIST validate_password.mixed_case_count = 1;
SET PERSIST validate_password.number_count = 1;
"""


class MySQLError(Exception):
    def __init__(self, code):
        super().__init__(f"MySQL statement failed (error {code})")
        self.code = code


class Database:
    def __init__(self, args):
        self.args = args

    def secret(self, key, stage="AWSCURRENT"):
        result = subprocess.run(
            [
                "aws",
                "--no-cli-pager",
                "--region",
                self.args.region,
                "secretsmanager",
                "get-secret-value",
                "--secret-id",
                f"{self.args.prefix}/db-{key}",
                "--version-stage",
                stage,
                "--query",
                "SecretString",
                "--output",
                "json",
            ],
            capture_output=True,
            text=True,
        )
        if result.returncode:
            raise SystemExit(f"Cannot read db-{key} ({stage}) from Secrets Manager")
        value = json.loads(result.stdout)
        if not isinstance(value, str) or not re.fullmatch(r"[a-zA-Z0-9!@%_+=-]{13,128}", value):
            raise SystemExit(f"db-{key} ({stage}) does not match the project's generated password format")
        return value

    def sql(self, user, script, password=None):
        if password is None:
            password = self.secret(user.replace("_", "-"))
        result = subprocess.run(
            ["docker", "exec", "-i", self.args.container, "bash", "-c", CLIENT, "gym-mysql-client", "--user", user],
            input=f"{password}\n{script}\n",
            text=True,
            capture_output=True,
        )
        if result.returncode:
            error = re.search(r"\bERROR (\d{4})\b", result.stderr)
            raise MySQLError(int(error[1]) if error else "client failure")
        return result.stdout.strip()

    def rejected(self, user, script, code, password=None):
        try:
            self.sql(user, script, password)
        except MySQLError as error:
            if error.code == code:
                return
            raise
        raise SystemExit(f"{user}: statement unexpectedly succeeded")

    def initialize(self):
        if (
            self.sql(
                "root",
                "SELECT COUNT(*) FROM mysql.component WHERE component_urn = 'file://component_validate_password';",
            )
            == "0"
        ):
            self.sql("root", "INSTALL COMPONENT 'file://component_validate_password';")
        self.sql("root", POLICY_SQL + "\nCREATE DATABASE IF NOT EXISTS campus;")
        for user, host in ACCOUNTS:
            value = self.secret(user.replace("_", "-"))
            self.sql("root", f"CREATE USER IF NOT EXISTS '{user}'@'{host}' IDENTIFIED BY '{value}';")
        self.sql("root", ADMIN_GRANT)
        self.sql("admin", (self.args.sql_dir / "mysql_schema.sql").read_text())
        self.sql("root", (self.args.sql_dir / "mysql_roles.sql").read_text())
        print("MySQL password policy installed; admin created schema and app grants were applied")

    def verify(self):
        print("Server version:", self.sql("root", "SELECT VERSION();"))
        print(self.sql("root", "SHOW GLOBAL VARIABLES LIKE 'validate_password.%';"))
        account = "'gym_policy_probe_" + uuid.uuid4().hex[:12] + "'@'localhost'"
        try:
            self.rejected("root", f"CREATE USER {account} IDENTIFIED BY 'GymClass12!X' ACCOUNT LOCK;", 1819)
            self.rejected("root", f"CREATE USER {account} IDENTIFIED BY 'NoSymbolAtAll1234' ACCOUNT LOCK;", 1819)
            self.sql("root", f"CREATE USER {account} IDENTIFIED BY 'GymClass123!X' ACCOUNT LOCK;")
        finally:
            self.sql("root", f"DROP USER IF EXISTS {account};")
        print("MySQL rejected 12 characters and a long password without symbols (ERROR 1819)")
        print("MySQL accepted 13 characters with a symbol for a disposable locked account")
        for user, host in ACCOUNTS:
            print(self.sql("root", f"SHOW GRANTS FOR '{user}'@'{host}';"))
        insert = (
            "INSERT INTO campus.items (title, description, created_at) VALUES ('Grant probe', '', UTC_TIMESTAMP());"
        )
        self.rejected("app_ro", "START TRANSACTION; " + insert + " ROLLBACK;", 1142)
        print("app_ro INSERT rejected (ERROR 1142)")
        self.sql("app_ro", "SELECT COUNT(*) FROM campus.items;")
        self.sql("app_rw", "START TRANSACTION; " + insert + " ROLLBACK;")
        print("app_ro SELECT and app_rw INSERT in rolled-back transaction succeeded")
        fixture = "campus.privilege_demo_" + uuid.uuid4().hex[:12]
        self.sql("admin", f"CREATE TABLE {fixture} (id INT);")
        try:
            self.rejected("app_rw", f"DROP TABLE {fixture};", 1142)
            print("app_rw DROP on disposable admin-created table rejected (ERROR 1142)")
        finally:
            self.sql("admin", f"DROP TABLE IF EXISTS {fixture};")

    def prepare_rotation(self):
        current = self.secret("app-rw")
        pending = self.secret("app-rw", "AWSPENDING")
        if current == pending:
            raise SystemExit("Rotation requires a distinct pending version")
        self.sql("app_rw", "SELECT 1;", current)
        try:
            self.sql("app_rw", "SELECT 1;", pending)
        except MySQLError as error:
            if error.code != 1045:
                raise
            self.sql("root", f"ALTER USER 'app_rw'@'%' IDENTIFIED BY '{pending}' RETAIN CURRENT PASSWORD;")
        self.sql("app_rw", "SELECT 1;", pending)
        self.sql("app_rw", "SELECT 1;", current)
        print("MySQL accepts the verified pending password and the current password during the transition")

    def finish_rotation(self):
        current = self.secret("app-rw")
        previous = self.secret("app-rw", "AWSPREVIOUS")
        if current == previous:
            raise SystemExit("Rotation requires distinct current and previous versions")
        self.sql("app_rw", "SELECT 1;", current)
        self.sql("root", "ALTER USER 'app_rw'@'%' DISCARD OLD PASSWORD;")
        self.sql("app_rw", "SELECT 1;", current)
        self.rejected("app_rw", "SELECT 1;", 1045, previous)
        print("MySQL accepts the new password and rejects the previous password (ERROR 1045)")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("action", choices=("initialize", "verify", "prepare-rotation", "finish-rotation"))
    parser.add_argument("region")
    parser.add_argument("prefix")
    parser.add_argument("--container", default="gym-mysql")
    parser.add_argument("--sql-dir", type=Path, default=Path(__file__).resolve().parent.parent / "app/sql")
    args = parser.parse_args()
    database = Database(args)
    action = {
        "initialize": database.initialize,
        "verify": database.verify,
        "prepare-rotation": database.prepare_rotation,
        "finish-rotation": database.finish_rotation,
    }[args.action]
    try:
        action()
    except MySQLError as error:
        raise SystemExit(str(error)) from None


if __name__ == "__main__":
    main()
