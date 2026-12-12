from pathlib import Path

import pytest
from fastapi.testclient import TestClient

from app.main import create_app

EXPECTED_MIN_LENGTH = 13
ENV_EXAMPLE = Path(__file__).resolve().parents[1] / ".env.example"


@pytest.fixture
def variant_client(tmp_path, monkeypatch):
    settings = dict(
        line.split("=", 1)
        for line in ENV_EXAMPLE.read_text(encoding="utf-8").splitlines()
        if line and not line.startswith("#")
    )
    monkeypatch.setenv("PASSWORD_MIN_LENGTH", settings["PASSWORD_MIN_LENGTH"])
    monkeypatch.setenv("SECRET_KEY", "x" * 40)
    monkeypatch.setenv("DB_URL", "sqlite://")
    monkeypatch.setenv("CLICKHOUSE_URL", "")
    monkeypatch.setenv("STORAGE_BACKEND", "local")
    monkeypatch.setenv("BUCKET", str(tmp_path / "uploads"))
    with TestClient(create_app()) as client:
        yield client


@pytest.mark.parametrize(
    ("password", "accepted", "violated_rule"),
    [
        ("12345", False, "min_length"),
        ("Gym123!", False, "min_length"),
        ("GymTrain123!", False, "min_length"),
        ("GymTraining12345", False, "has_symbol"),
        ("GymTrain1234!", True, None),
        ("GymTraining2026!", True, None),
    ],
)
def test_password_policy(variant_client, password, accepted, violated_rule):
    response = variant_client.post("/api/admin/check-password", json={"password": password})

    assert response.status_code == 200
    result = response.json()
    assert result["ok"] is accepted
    assert result["min_length"] == EXPECTED_MIN_LENGTH
    if violated_rule:
        assert result["rules"][violated_rule] is False
