"""Training entry points shared by the service and notebooks."""
from pathlib import Path
import json
import joblib
import pandas as pd
from .evaluation import chronological_split, model_report
from .features import TARGET, feature_frame
from .models import build_model

ROOT = Path(__file__).resolve().parents[2]
DATA = ROOT / "data" / "synthetic_outcomes.csv"
OBSERVED = ROOT / "data" / "observed_outcomes.jsonl"
MODEL_PATH = ROOT / "data" / "model.joblib"
SELECTED_MODEL = "logistic_regression"


def load_synthetic_data(path: str | Path = DATA) -> pd.DataFrame:
    return pd.read_csv(path)


def train_from_observed() -> dict:
    """Fit the selected model on paired simulator data plus weighted online outcomes."""
    frame = load_synthetic_data()
    if OBSERVED.exists():
        rows = [json.loads(line) for line in OBSERVED.read_text(encoding="utf-8").splitlines() if line.strip()]
        if rows:
            frame = pd.concat([frame, pd.DataFrame(rows)], ignore_index=True, sort=False)
    x = feature_frame(frame)
    y = frame[TARGET].astype(int)
    weights = 1 / pd.to_numeric(frame.get("propensity", pd.Series(1.0, index=frame.index)), errors="coerce").fillna(1.0).clip(lower=0.05, upper=1.0)
    model = build_model(SELECTED_MODEL)
    model.fit(x, y, classifier__sample_weight=weights)
    artifact = {"model": model, "model_name": SELECTED_MODEL, "version": f"{SELECTED_MODEL}-v1"}
    MODEL_PATH.parent.mkdir(parents=True, exist_ok=True)
    joblib.dump(artifact, MODEL_PATH)
    return {"rows": len(frame), "model_name": SELECTED_MODEL, "model_path": str(MODEL_PATH)}


def fit_candidate(name: str, train_frame: pd.DataFrame):
    model = build_model(name)
    model.fit(feature_frame(train_frame), train_frame[TARGET].astype(int))
    return model


def validation_score(model, validation_frame: pd.DataFrame) -> dict:
    return model_report(model, validation_frame)


def fit_final(name: str, train_and_validation: pd.DataFrame):
    return fit_candidate(name, train_and_validation)
