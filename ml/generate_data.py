"""CLI wrapper for the shared synthetic data generator."""
from pathlib import Path
import sys
sys.path.insert(0, str(Path(__file__).resolve().parent / "src"))
from smart_checkout_ml.data import write_synthetic_outcomes

DATA = Path(__file__).resolve().parent / "data" / "synthetic_outcomes.csv"

if __name__ == "__main__":
    frame = write_synthetic_outcomes(DATA)
    print(f"Wrote {len(frame)} synthetic provider outcomes to {DATA}")
