#!/bin/sh
set -e
# Data and model are baked in at build time; regenerate only if a mounted volume lacks them.
[ -f data/synthetic_outcomes.csv ] || python generate_data.py
[ -f data/model.joblib ] || python train_model.py
exec uvicorn app:app --host 0.0.0.0 --port 8000
