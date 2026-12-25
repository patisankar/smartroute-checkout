"""Synthetic paired provider outcomes for the routing learning exercise."""
from pathlib import Path
import numpy as np
import pandas as pd

PROVIDERS = {
    "northstar": {
        "base": 0.92,
        "high_amount_penalty": 0.08,
        "country_bonus": {"US": 0.02, "CA": -0.02, "GB": -0.03},
        "merchant_bonus": {"retail": 0.03, "travel": 0.01, "digital_goods": -0.02, "subscription": -0.04},
        "payment_bonus": {"card": 0.01, "wallet": -0.01},
        "channel_bonus": {"web": 0.01, "mobile": -0.01},
        "fee_bps": 280,
        "latency_ms": 170,
    },
    "bluebank": {
        "base": 0.88,
        "high_amount_penalty": 0.02,
        "country_bonus": {"US": -0.02, "CA": 0.04, "GB": 0.03},
        "merchant_bonus": {"retail": -0.02, "travel": -0.03, "digital_goods": 0.05, "subscription": 0.06},
        "payment_bonus": {"card": -0.01, "wallet": 0.03},
        "channel_bonus": {"web": 0.0, "mobile": 0.02},
        "fee_bps": 240,
        "latency_ms": 240,
    },
}
CURRENCIES = {"US": "USD", "CA": "CAD", "GB": "GBP"}
MERCHANT_CATEGORIES = ("retail", "travel", "digital_goods", "subscription")
PAYMENT_METHODS = ("card", "wallet")
CHANNELS = ("web", "mobile")


def generate_synthetic_outcomes(rows: int = 20_000, seed: int = 41) -> pd.DataFrame:
    """Return one labeled row per checkout/provider candidate pair."""
    rng = np.random.default_rng(seed)
    records = []
    countries = np.array(list(CURRENCIES))
    for transaction_id in range(rows):
        amount = int(rng.lognormal(mean=9.2, sigma=1.1))
        country = str(rng.choice(countries, p=[0.65, 0.18, 0.17]))
        merchant_category = str(rng.choice(MERCHANT_CATEGORIES, p=[0.48, 0.16, 0.20, 0.16]))
        payment_method = str(rng.choice(PAYMENT_METHODS, p=[0.78, 0.22]))
        channel = str(rng.choice(CHANNELS, p=[0.68, 0.32]))
        is_high = amount > 100_000
        for provider, config in PROVIDERS.items():
            probability = config["base"] + config["country_bonus"][country]
            probability += config["merchant_bonus"][merchant_category]
            probability += config["payment_bonus"][payment_method]
            probability += config["channel_bonus"][channel]
            if is_high:
                probability -= config["high_amount_penalty"]
            probability = float(np.clip(probability, 0.05, 0.99))
            records.append({
                "transaction_id": transaction_id,
                "time_step": transaction_id,
                "amount_cents": amount,
                "currency": CURRENCIES[country],
                "country": country,
                "merchant_category": merchant_category,
                "payment_method": payment_method,
                "channel": channel,
                "provider": provider,
                "succeeded": int(rng.random() < probability),
                "latency_ms": config["latency_ms"],
                "fee_cents": round(amount * config["fee_bps"] / 10_000),
                "is_synthetic": True,
            })
    return pd.DataFrame.from_records(records)


def write_synthetic_outcomes(path: str | Path, rows: int = 20_000, seed: int = 41) -> pd.DataFrame:
    frame = generate_synthetic_outcomes(rows=rows, seed=seed)
    output = Path(path)
    output.parent.mkdir(parents=True, exist_ok=True)
    frame.to_csv(output, index=False)
    return frame
