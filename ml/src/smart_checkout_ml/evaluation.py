"""Chronological splits and transaction-level routing metrics."""
import numpy as np
import pandas as pd
from sklearn.metrics import brier_score_loss, roc_auc_score
from .features import TARGET, feature_frame


def chronological_split(frame: pd.DataFrame) -> tuple[pd.DataFrame, pd.DataFrame, pd.DataFrame]:
    """Split by checkout time_step so provider rows for a checkout stay together."""
    ordered_ids = np.sort(frame["transaction_id"].unique())
    train_end = int(len(ordered_ids) * 0.70)
    validation_end = int(len(ordered_ids) * 0.85)
    train_ids = set(ordered_ids[:train_end])
    validation_ids = set(ordered_ids[train_end:validation_end])
    test_ids = set(ordered_ids[validation_end:])
    return (
        frame[frame.transaction_id.isin(train_ids)].copy(),
        frame[frame.transaction_id.isin(validation_ids)].copy(),
        frame[frame.transaction_id.isin(test_ids)].copy(),
    )


def binary_metrics(frame: pd.DataFrame, probabilities: np.ndarray) -> dict[str, float]:
    return {
        "roc_auc": float(roc_auc_score(frame[TARGET], probabilities)),
        "brier_score": float(brier_score_loss(frame[TARGET], probabilities)),
    }


def route_metrics(frame: pd.DataFrame, probabilities: np.ndarray) -> dict[str, dict[str, float]]:
    """Evaluate choosing one provider per paired checkout context."""
    scored = frame[["transaction_id", "provider", TARGET, "fee_cents", "latency_ms"]].copy()
    scored["predicted_success"] = probabilities
    chosen = scored.sort_values(
        ["transaction_id", "predicted_success", "provider"],
        ascending=[True, False, True],
    ).groupby("transaction_id", sort=False).head(1)
    result = {"model": _summary(chosen)}
    for provider in sorted(scored.provider.unique()):
        result[f"fixed_{provider}"] = _summary(scored[scored.provider == provider])
    return result


def _summary(chosen: pd.DataFrame) -> dict[str, float]:
    return {
        "approval_rate": float(chosen[TARGET].mean()),
        "avg_fee_cents": float(chosen["fee_cents"].mean()),
        "avg_latency_ms": float(chosen["latency_ms"].mean()),
        "transactions": int(len(chosen)),
    }


def model_report(model, frame: pd.DataFrame) -> dict:
    probabilities = model.predict_proba(feature_frame(frame))[:, 1]
    return {"binary": binary_metrics(frame, probabilities), "routing": route_metrics(frame, probabilities)}
