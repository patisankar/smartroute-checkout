"""Training entry points shared by the service and notebooks."""
from datetime import datetime, timezone
from pathlib import Path
import json
import os
import joblib
import numpy as np
import pandas as pd
from sklearn.metrics import brier_score_loss, roc_auc_score
from .evaluation import chronological_split, model_report
from .features import TARGET, feature_frame
from .models import build_model

ROOT = Path(__file__).resolve().parents[2]
DATA = ROOT / "data" / "synthetic_outcomes.csv"
OBSERVED = ROOT / "data" / "observed_outcomes.jsonl"
MODEL_PATH = ROOT / "data" / "model.joblib"
SELECTED_MODEL = "logistic_regression"
# A candidate may be at most this much worse (Brier) than the serving model on the holdout.
PROMOTION_TOLERANCE = 0.002
HOLDOUT_FRACTION = 0.15


def load_synthetic_data(path: str | Path = DATA) -> pd.DataFrame:
    return pd.read_csv(path)


def read_observed(path: Path | None = None) -> list[dict]:
    """Read observed outcomes, skipping a partially written trailing line."""
    path = path or OBSERVED
    rows: list[dict] = []
    if not path.exists():
        return rows
    for line in path.read_text(encoding="utf-8").splitlines():
        if not line.strip():
            continue
        try:
            rows.append(json.loads(line))
        except json.JSONDecodeError:
            continue
    return rows


def _weights(frame: pd.DataFrame) -> pd.Series:
    propensity = pd.to_numeric(frame.get("propensity", pd.Series(1.0, index=frame.index)), errors="coerce")
    return 1 / propensity.fillna(1.0).clip(lower=0.05, upper=1.0)


def _split_holdout(synthetic: pd.DataFrame, observed: pd.DataFrame):
    """Hold out the newest slice of each source so observed traffic is evaluated too."""
    def tail_split(frame: pd.DataFrame):
        cut = int(len(frame) * (1 - HOLDOUT_FRACTION))
        return frame.iloc[:cut], frame.iloc[cut:]

    syn_train, syn_hold = tail_split(synthetic)
    if observed.empty:
        return syn_train, syn_hold
    obs_train, obs_hold = tail_split(observed)
    return (pd.concat([syn_train, obs_train], ignore_index=True, sort=False),
            pd.concat([syn_hold, obs_hold], ignore_index=True, sort=False))


def _holdout_metrics(model, holdout: pd.DataFrame) -> dict | None:
    try:
        probabilities = model.predict_proba(feature_frame(holdout))[:, 1]
        y = holdout[TARGET].astype(int)
        return {"brier_score": float(brier_score_loss(y, probabilities)),
                "roc_auc": float(roc_auc_score(y, probabilities)) if y.nunique() > 1 else None}
    except Exception:
        return None


def _current_artifact() -> dict | None:
    if not MODEL_PATH.exists():
        return None
    try:
        return joblib.load(MODEL_PATH)
    except Exception:
        return None


def save_artifact_atomically(artifact: dict, path: Path | None = None) -> None:
    path = path or MODEL_PATH
    path.parent.mkdir(parents=True, exist_ok=True)
    temporary = path.with_name(path.name + f".{os.getpid()}.tmp")
    try:
        joblib.dump(artifact, temporary)
        os.replace(temporary, path)
    finally:
        temporary.unlink(missing_ok=True)


def train_from_observed() -> dict:
    """Fit on paired simulator data plus weighted online outcomes; promote only if not worse.

    The candidate is first fit on the older rows and compared with the serving model on a
    holdout made of the newest synthetic and observed rows. Only then is the final model
    refit on all rows and written atomically under a new version.
    """
    synthetic = load_synthetic_data()
    observed = pd.DataFrame(read_observed())
    frame = pd.concat([synthetic, observed], ignore_index=True, sort=False) if not observed.empty else synthetic

    train_frame, holdout = _split_holdout(synthetic, observed)
    candidate = build_model(SELECTED_MODEL)
    candidate.fit(feature_frame(train_frame), train_frame[TARGET].astype(int),
                  classifier__sample_weight=_weights(train_frame))
    candidate_metrics = _holdout_metrics(candidate, holdout)

    current = _current_artifact()
    current_metrics = _holdout_metrics(current["model"], holdout) if current else None
    promoted = (
        candidate_metrics is not None
        and (current_metrics is None
             or candidate_metrics["brier_score"] <= current_metrics["brier_score"] + PROMOTION_TOLERANCE)
    )
    result = {"rows": len(frame), "model_name": SELECTED_MODEL, "model_path": str(MODEL_PATH),
              "promoted": promoted, "candidate_metrics": candidate_metrics, "current_metrics": current_metrics}
    if not promoted:
        return result

    final = build_model(SELECTED_MODEL)
    final.fit(feature_frame(frame), frame[TARGET].astype(int), classifier__sample_weight=_weights(frame))
    version = f"{SELECTED_MODEL}-{datetime.now(timezone.utc):%Y%m%dT%H%M%SZ}-n{len(frame)}"
    save_artifact_atomically({"model": final, "model_name": SELECTED_MODEL, "version": version,
                              "metrics": candidate_metrics})
    result["version"] = version
    return result


def fit_candidate(name: str, train_frame: pd.DataFrame):
    model = build_model(name)
    model.fit(feature_frame(train_frame), train_frame[TARGET].astype(int))
    return model


def validation_score(model, validation_frame: pd.DataFrame) -> dict:
    return model_report(model, validation_frame)


def fit_final(name: str, train_and_validation: pd.DataFrame):
    return fit_candidate(name, train_and_validation)
