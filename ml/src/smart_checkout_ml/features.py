"""Feature preparation with an explicit pre-routing feature boundary."""
import pandas as pd

NUMERIC_FEATURES = ["amount_cents"]
CATEGORICAL_FEATURES = [
    "currency", "country", "merchant_category", "payment_method", "channel", "provider",
    "amount_band", "provider_country", "provider_merchant_category",
    "provider_payment_method", "provider_channel", "provider_amount_band",
]
MODEL_FEATURES = NUMERIC_FEATURES + CATEGORICAL_FEATURES
TARGET = "succeeded"
OUTCOME_ONLY_COLUMNS = {TARGET, "latency_ms", "fee_cents", "is_synthetic", "time_step", "transaction_id", "attempt_id", "propensity"}


def prepare_features(frame: pd.DataFrame) -> pd.DataFrame:
    """Derive provider interactions from fields known before routing."""
    result = frame.copy()
    for field in ("country", "currency", "merchant_category", "payment_method", "channel", "provider"):
        result[field] = result[field].astype(str).str.lower() if field not in {"country", "currency"} else result[field].astype(str).str.upper()
    result["amount_band"] = result["amount_cents"].map(lambda value: "high" if value > 100_000 else "standard")
    result["provider_country"] = result["provider"] + ":" + result["country"]
    result["provider_merchant_category"] = result["provider"] + ":" + result["merchant_category"]
    result["provider_payment_method"] = result["provider"] + ":" + result["payment_method"]
    result["provider_channel"] = result["provider"] + ":" + result["channel"]
    result["provider_amount_band"] = result["provider"] + ":" + result["amount_band"]
    return result


def feature_frame(frame: pd.DataFrame) -> pd.DataFrame:
    return prepare_features(frame)[MODEL_FEATURES]
