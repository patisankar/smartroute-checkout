import joblib
import pandas as pd

from smart_checkout_ml import training
from smart_checkout_ml.data import generate_synthetic_outcomes
from smart_checkout_ml.features import TARGET


def _setup(tmp_path, monkeypatch, rows=1500):
    synthetic = tmp_path / "synthetic.csv"
    generate_synthetic_outcomes(rows=rows, seed=3).to_csv(synthetic, index=False)
    monkeypatch.setattr(training, "DATA", synthetic)
    monkeypatch.setattr(training, "OBSERVED", tmp_path / "observed.jsonl")
    monkeypatch.setattr(training, "MODEL_PATH", tmp_path / "model.joblib")
    monkeypatch.setattr(training, "load_synthetic_data", lambda path=synthetic: pd.read_csv(path))


def test_first_training_promotes_and_versions_model(tmp_path, monkeypatch):
    _setup(tmp_path, monkeypatch)
    result = training.train_from_observed()
    assert result["promoted"] is True
    artifact = joblib.load(tmp_path / "model.joblib")
    assert artifact["version"] == result["version"] and artifact["version"] != "logistic_regression-v1"
    assert not list(tmp_path.glob("*.tmp"))


def test_worse_candidate_is_not_promoted(tmp_path, monkeypatch):
    _setup(tmp_path, monkeypatch)
    first = training.train_from_observed()
    before = (tmp_path / "model.joblib").read_bytes()
    # Poison observed data: labels inverted relative to the real process.
    synthetic = pd.read_csv(tmp_path / "synthetic.csv")
    poisoned = synthetic.sample(600, random_state=1).copy()
    poisoned[TARGET] = 1 - poisoned[TARGET]
    poisoned["attempt_id"] = range(len(poisoned))
    poisoned["propensity"] = 0.05  # heavily weighted
    poisoned.to_json(tmp_path / "observed.jsonl", orient="records", lines=True)
    result = training.train_from_observed()
    assert result["promoted"] is False
    assert (tmp_path / "model.joblib").read_bytes() == before
    assert first["promoted"] is True


def test_partial_trailing_observed_line_is_ignored(tmp_path, monkeypatch):
    _setup(tmp_path, monkeypatch)
    (tmp_path / "observed.jsonl").write_text('{"attempt_id": 1, "provider": "northstar"')
    assert training.read_observed() == []
    assert training.train_from_observed()["promoted"] is True
