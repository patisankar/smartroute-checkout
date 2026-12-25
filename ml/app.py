"""Bounded scoring API; Rails owns provider eligibility and payment state."""
from pathlib import Path
import sys
from threading import Lock
import json
import joblib
import pandas as pd
from fastapi import BackgroundTasks, FastAPI, HTTPException
from pydantic import BaseModel, Field
from typing import Literal

ROOT = Path(__file__).resolve().parent
sys.path.insert(0, str(ROOT / "src"))
from smart_checkout_ml.features import feature_frame
from smart_checkout_ml.data import PROVIDERS
from smart_checkout_ml.training import MODEL_PATH, OBSERVED, train_from_observed

app = FastAPI(title="Smart Checkout ML", version="0.2.0")
model_lock = Lock()
training_lock = Lock()
model = None
model_version = "cold-start-prior"

class ScoreRequest(BaseModel):
    amount_cents: int = Field(gt=0)
    currency: Literal["USD", "CAD", "GBP"]
    country: Literal["US", "CA", "GB"]
    merchant_category: Literal["retail", "travel", "digital_goods", "subscription"]
    payment_method: Literal["card", "wallet"]
    channel: Literal["web", "mobile"]

class Outcome(BaseModel):
    attempt_id: int
    provider: str
    amount_cents: int = Field(gt=0)
    currency: str
    country: str
    merchant_category: str
    payment_method: str
    channel: str
    succeeded: bool
    latency_ms: int
    fee_cents: int
    propensity: float = Field(gt=0, le=1)


def load_model():
    global model, model_version
    if MODEL_PATH.exists():
        artifact = joblib.load(MODEL_PATH)
        with model_lock:
            model = artifact["model"]
            model_version = artifact["version"]


def retrain():
    global model, model_version
    with training_lock:
        result = train_from_observed()
        load_model()
        checkpoint = ROOT / "data" / "trained_outcome_count.txt"
        count = sum(1 for _ in OBSERVED.open(encoding="utf-8")) if OBSERVED.exists() else 0
        checkpoint.write_text(str(count), encoding="utf-8")
        return result


def maybe_train():
    if not OBSERVED.exists():
        return
    checkpoint = ROOT / "data" / "trained_outcome_count.txt"
    count = sum(1 for _ in OBSERVED.open(encoding="utf-8"))
    previous = int(checkpoint.read_text(encoding="utf-8").strip()) if checkpoint.exists() else 0
    if count >= 100 and count - previous >= 100:
        retrain()

@app.on_event("startup")
def startup():
    load_model()

@app.get("/health")
def health():
    return {"status": "ok", "model_loaded": model is not None, "model_version": model_version}

@app.post("/score")
def score(payload: ScoreRequest):
    with model_lock:
        current_model = model
        current_version = model_version
    if current_model is None:
        scores = {}
        for provider, config in PROVIDERS.items():
            probability = config["base"] + config["country_bonus"][payload.country]
            probability += config["merchant_bonus"][payload.merchant_category]
            probability += config["payment_bonus"][payload.payment_method]
            probability += config["channel_bonus"][payload.channel]
            if payload.amount_cents > 100_000:
                probability -= config["high_amount_penalty"]
            scores[provider] = probability
        return {"scores": scores, "model_version": "cold-start-prior"}
    rows = pd.DataFrame([
        {
            "amount_cents": payload.amount_cents,
            "currency": payload.currency.upper(),
            "country": payload.country.upper(),
            "merchant_category": payload.merchant_category,
            "payment_method": payload.payment_method,
            "channel": payload.channel,
            "provider": provider,
        }
        for provider in ("northstar", "bluebank")
    ])
    probabilities = current_model.predict_proba(feature_frame(rows))[:, 1]
    return {"scores": dict(zip(rows["provider"], probabilities.tolist())), "model_version": current_version}

@app.post("/outcomes", status_code=202)
def record_outcome(payload: Outcome, background_tasks: BackgroundTasks):
    OBSERVED.parent.mkdir(parents=True, exist_ok=True)
    known_ids = set()
    if OBSERVED.exists():
        for line in OBSERVED.read_text(encoding="utf-8").splitlines():
            if line.strip():
                known_ids.add(json.loads(line)["attempt_id"])
    if payload.attempt_id not in known_ids:
        with OBSERVED.open("a", encoding="utf-8") as stream:
            stream.write(json.dumps(payload.model_dump()) + "\n")
    background_tasks.add_task(maybe_train)
    return {"accepted": True}

@app.post("/train", status_code=202)
def train(background_tasks: BackgroundTasks):
    if not (ROOT / "data" / "synthetic_outcomes.csv").exists():
        raise HTTPException(status_code=409, detail="Generate synthetic data first")
    background_tasks.add_task(retrain)
    return {"accepted": True}
