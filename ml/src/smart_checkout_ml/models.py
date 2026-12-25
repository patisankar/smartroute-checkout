"""Candidate supervised models for predicting provider approval."""
from sklearn.compose import ColumnTransformer
from sklearn.ensemble import RandomForestClassifier
from sklearn.impute import SimpleImputer
from sklearn.linear_model import LogisticRegression
from sklearn.pipeline import Pipeline
from sklearn.preprocessing import OneHotEncoder, StandardScaler
from .features import NUMERIC_FEATURES, CATEGORICAL_FEATURES


def build_model(name: str) -> Pipeline:
    numeric = Pipeline([
        ("impute", SimpleImputer(strategy="median")),
        ("scale", StandardScaler()),
    ])
    categorical = Pipeline([
        ("impute", SimpleImputer(strategy="most_frequent")),
        ("encode", OneHotEncoder(handle_unknown="ignore")),
    ])
    features = ColumnTransformer([
        ("amount", numeric, NUMERIC_FEATURES),
        ("categories", categorical, CATEGORICAL_FEATURES),
    ])
    if name == "logistic_regression":
        classifier = LogisticRegression(max_iter=500, random_state=41)
    elif name == "random_forest":
        classifier = RandomForestClassifier(n_estimators=160, min_samples_leaf=10, random_state=41, n_jobs=-1)
    else:
        raise ValueError(f"Unknown model: {name}")
    return Pipeline([("features", features), ("classifier", classifier)])
