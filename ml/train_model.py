"""CLI wrapper for the shared supervised training pipeline."""
from pathlib import Path
import sys
sys.path.insert(0, str(Path(__file__).resolve().parent / "src"))
from smart_checkout_ml.training import train_from_observed

if __name__ == "__main__":
    result = train_from_observed()
    print(f"Trained {result['model_name']} on {result['rows']} rows; promoted={result['promoted']}; path={result['model_path']}")
