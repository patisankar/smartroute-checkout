# ML Data and Evaluation

## Connection to the fraud-detection project

The [PaySim fraud-detection project](https://github.com/patisankar/ml-fraud-detection-project) uses supervised learning to score a transaction for fraud. SmartRoute Checkout uses the same problem-solving path but changes the prediction unit and label:

| | Fraud detection | SmartRoute Checkout routing |
|---|---|---|
| Row | One transaction | One checkout × candidate provider |
| Label | `isFraud` | `succeeded` (simulated authorization outcome) |
| Score | Fraud probability | Provider approval probability |
| Action | Rank for review | Rank eligible providers |

The workflow transfers: define the decision, define a labeled row, use only features available at decision time, check leakage, split by time, compare candidate models, and evaluate the actual product decision. Fraud labels from PaySim do not answer which payment provider would approve a checkout, so they are not reused for routing.

## Why the project uses synthetic routing data

The routing target is the probability that a particular provider will approve a particular checkout. Public payment datasets commonly label fraud, but do not provide outcomes for the same checkout sent through multiple providers. They therefore do not directly train this routing target.

The project generates paired labels in its provider simulator. It is explicitly synthetic and validates the software and evaluation pipeline; it cannot establish real-world approval lift.

## Offline training data

`ml/generate_data.py` creates 20,000 synthetic checkout contexts and one row per candidate provider (40,000 rows by default). Rows for the same checkout share a `transaction_id`, amount, country, and currency, while provider effects change the simulated approval probability, latency, and fee. `time_step` preserves the generated chronology.

Features include amount, country, currency, merchant category, payment method, checkout channel, candidate provider, and provider-specific interactions for those categories and amount band. The target is `succeeded`. `latency_ms` and `fee_cents` are measured outcomes in this first version, not prediction inputs.

## Supervised learning and evaluation

`01_model_selection.ipynb` defines the business-to-ML mapping, checks data and leakage, compares Logistic Regression with Random Forest on validation data, and selects the model. `02_final_evaluation.ipynb` trains the selected model on train plus validation and reports its performance once on the held-out final time period.

The split is chronological by `transaction_id`: first 70% train, next 15% validate, final 15% test. Both provider rows for a checkout remain together. Metrics include ROC AUC and Brier score for the classifier, then a checkout-level comparison of the model-selected provider against fixed-provider routes, including approval, fee, and latency.

## Online feedback and selection bias

At checkout, only one provider is actually selected, so its outcome alone cannot tell us what the other provider would have done. In simulated traffic, the router explores an alternate eligible provider 10% of the time and records the exact selection propensity: 0.90 for the best-scored provider and 0.10 divided across the others. Retraining weights each observed outcome by `1 / propensity` (clipped to a minimum propensity of 0.05). Only `succeeded` and `declined` outcomes are sent; `unknown` and `failed` attempts are never used as labels.

The exploration policy is simulator-only. A real payment system would need explicit experiment controls, risk limits, monitoring, and approval before routing real customer payments this way.

## Retraining, promotion, and versioning

Rails posts each resolved outcome to the ML service, which deduplicates by `attempt_id` (kept in memory under a lock and persisted to a JSONL file, so retries and restarts do not double-count). After 100 new outcomes the service retrains in the background:

1. Fit a candidate on the older rows and evaluate it on a holdout made of the newest 15% of the synthetic data plus the newest 15% of observed outcomes.
2. Evaluate the serving model on the same holdout. Promote the candidate only if its Brier score is within 0.002 of the serving model's or better; otherwise keep the serving model.
3. On promotion, refit on all rows and write the artifact atomically with a timestamped version, which Rails records in each routing decision.

A partially written last observation line is ignored, and an unreadable artifact leaves the current model (or the cold-start prior) serving. `/outcomes` and `/train` require a service token. The gate protects against a bad batch but is not a substitute for the offline evaluation in the notebooks, and its holdout still contains simulator-generated data.

## Limits

The simulator uses hand-authored provider behavior, and the model can only learn patterns represented by that generator. Test results are observations on a fixed synthetic period, not estimates for real traffic. Approval, fee, and latency should be considered together before defining a production routing objective.
