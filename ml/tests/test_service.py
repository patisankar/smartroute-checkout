import json

import pytest
from fastapi.testclient import TestClient

import app as ml_app
from smart_checkout_ml import training

TOKEN = {"X-Service-Token": "test-token"}


def outcome(attempt_id=1, **overrides):
    body = {"attempt_id": attempt_id, "provider": "northstar", "amount_cents": 5000, "currency": "USD",
            "country": "US", "merchant_category": "retail", "payment_method": "card", "channel": "web",
            "succeeded": True, "latency_ms": 170, "fee_cents": 140, "propensity": 0.9}
    body.update(overrides)
    return body


@pytest.fixture
def client(tmp_path, monkeypatch):
    observed = tmp_path / "observed.jsonl"
    monkeypatch.setenv("ML_SERVICE_TOKEN", "test-token")
    monkeypatch.setattr(ml_app, "OBSERVED", observed)
    monkeypatch.setattr(training, "OBSERVED", observed)
    monkeypatch.setattr(ml_app, "known_ids", None)
    monkeypatch.setattr(ml_app, "maybe_train", lambda: None)
    return TestClient(ml_app.app), observed


def test_outcomes_require_service_token(client):
    http, observed = client
    assert http.post("/outcomes", json=outcome()).status_code == 401
    assert http.post("/outcomes", json=outcome(), headers={"X-Service-Token": "wrong"}).status_code == 401
    assert not observed.exists()


def test_outcomes_fail_closed_when_token_not_configured(client, monkeypatch):
    http, _ = client
    monkeypatch.delenv("ML_SERVICE_TOKEN")
    assert http.post("/outcomes", json=outcome(), headers=TOKEN).status_code == 401


def test_outcome_is_deduplicated_by_attempt_id(client):
    http, observed = client
    for _ in range(3):
        assert http.post("/outcomes", json=outcome(7), headers=TOKEN).status_code == 202
    assert http.post("/outcomes", json=outcome(8), headers=TOKEN).status_code == 202
    ids = [json.loads(line)["attempt_id"] for line in observed.read_text().splitlines()]
    assert ids == [7, 8]


def test_dedupe_survives_restart(client, monkeypatch):
    http, observed = client
    http.post("/outcomes", json=outcome(7), headers=TOKEN)
    monkeypatch.setattr(ml_app, "known_ids", None)  # simulate a fresh process
    http.post("/outcomes", json=outcome(7), headers=TOKEN)
    assert len(observed.read_text().splitlines()) == 1


def test_score_uses_cold_start_prior_without_model(client, monkeypatch):
    http, _ = client
    monkeypatch.setattr(ml_app, "model", None)
    response = http.post("/score", json={"amount_cents": 5000, "currency": "USD", "country": "US",
                                         "merchant_category": "retail", "payment_method": "card", "channel": "web"})
    assert response.status_code == 200
    assert set(response.json()["scores"]) == {"northstar", "bluebank"}
    assert response.json()["model_version"] == "cold-start-prior"


def test_score_rejects_unsupported_values(client):
    http, _ = client
    response = http.post("/score", json={"amount_cents": 0, "currency": "EUR", "country": "US",
                                         "merchant_category": "retail", "payment_method": "card", "channel": "web"})
    assert response.status_code == 422


def test_corrupt_model_file_keeps_serving_model(tmp_path, monkeypatch):
    bad = tmp_path / "model.joblib"
    bad.write_bytes(b"not a joblib file")
    monkeypatch.setattr(ml_app, "MODEL_PATH", bad)
    monkeypatch.setattr(ml_app, "model", "current")
    monkeypatch.setattr(ml_app, "model_version", "v-current")
    ml_app.load_model()
    assert ml_app.model == "current" and ml_app.model_version == "v-current"
