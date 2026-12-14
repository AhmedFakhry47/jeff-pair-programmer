"""Train the acceptance ranker (ISS-018).

Deliberately a logistic regression over ~30 cheap features, not a neural
network. Rationale:

* it trains on a few hundred examples without overfitting, which is the data
  volume a single developer will realistically produce;
* the weights are inspectable, so "why was this suppressed?" has an answer;
* it exports as plain coefficients, so the plugin scores it in pure Lua with no
  Python at runtime and no measurable latency.

The export format is a flat JSON object: feature name -> coefficient, plus an
intercept. Scoring is sigmoid(intercept + sum(coef * value)).
"""

from __future__ import annotations

import json
import math
from dataclasses import dataclass, field
from pathlib import Path
from typing import Any

MIN_RECORDS = 200
POSITIVE = "accepted"

# Categorical features are one-hot encoded as "<field>=<value>".
CATEGORICAL = ("rule", "provider", "category", "severity", "lang")

# Interaction features. A linear model over separate one-hot features cannot
# represent "R004 is usually accepted, EXCEPT in Python" - that needs the cross
# term. Without these the ranker loses to a per-rule accept-rate baseline,
# which is exactly what the ship/no-ship gate caught.
CROSSES = (("rule", "lang"), ("rule", "severity"))

# Numeric features are used as-is, after the scaling in NUMERIC_SCALE.
NUMERIC_SCALE: dict[str, float] = {
    "confidence": 1.0,
    "line_len": 0.01,  # ~100 chars -> 1.0
    "indent": 0.25,  # 4 spaces -> 1.0
    "lnum_bucket": 0.1,
    "buffer_lines_bucket": 0.1,
    "position_in_list": 0.2,
    "has_fix": 1.0,
}


@dataclass
class Dataset:
    rows: list[dict[str, Any]] = field(default_factory=list)

    @property
    def n_positive(self) -> int:
        return sum(1 for r in self.rows if r.get("outcome") == POSITIVE)


def load(path: Path) -> Dataset:
    """Read a JSONL feedback log, skipping malformed lines rather than dying."""
    rows: list[dict[str, Any]] = []
    if not path.exists():
        return Dataset(rows)

    with path.open() as fh:
        for line in fh:
            line = line.strip()
            if not line:
                continue
            try:
                rows.append(json.loads(line))
            except json.JSONDecodeError:
                continue
    return Dataset(rows)


def featurise(row: dict[str, Any]) -> dict[str, float]:
    """One row -> a sparse feature dict. Must mirror the Lua scorer exactly."""
    features: dict[str, float] = {}

    for key in CATEGORICAL:
        value = row.get(key)
        if value:
            features[f"{key}={value}"] = 1.0

    for left, right in CROSSES:
        lv, rv = row.get(left), row.get(right)
        if lv and rv:
            features[f"{left}={lv}&{right}={rv}"] = 1.0

    for key, scale in NUMERIC_SCALE.items():
        value = row.get(key)
        if value is None:
            continue
        if isinstance(value, bool):
            value = 1.0 if value else 0.0
        features[key] = float(value) * scale

    return features


def baseline_auc(
    train_rows: list[dict[str, Any]], test_rows: list[dict[str, Any]]
) -> float:
    """Per-rule accept rate - the thing a model must beat to be worth shipping.

    This is the "just count it" strategy: no model, no features beyond the rule
    id. If logistic regression cannot beat it, it is added complexity for
    nothing.

    The rates are estimated on the TRAINING rows only and evaluated on the
    held-out rows, exactly like the model. Scoring the baseline on all rows
    (as the first version of this function did) fits it on the test set and
    makes the comparison meaningless - the baseline then looks artificially
    strong and a genuinely better model gets rejected.
    """
    from sklearn.metrics import roc_auc_score

    accepted: dict[str, int] = {}
    total: dict[str, int] = {}
    for row in train_rows:
        rule = row.get("rule", "?")
        total[rule] = total.get(rule, 0) + 1
        if row.get("outcome") == POSITIVE:
            accepted[rule] = accepted.get(rule, 0) + 1

    # Unseen rules fall back to the overall training accept rate.
    overall = (
        sum(accepted.values()) / len(train_rows) if train_rows else 0.5
    )

    y_true = [1 if r.get("outcome") == POSITIVE else 0 for r in test_rows]
    y_score = []
    for row in test_rows:
        rule = row.get("rule", "?")
        if rule in total:
            y_score.append(accepted.get(rule, 0) / total[rule])
        else:
            y_score.append(overall)

    if len(set(y_true)) < 2:
        return 0.5
    return float(roc_auc_score(y_true, y_score))


def train(dataset: Dataset, seed: int = 0) -> dict[str, Any]:
    """Fit the ranker and report whether it is worth shipping."""
    import numpy as np
    from sklearn.feature_extraction import DictVectorizer
    from sklearn.linear_model import LogisticRegression
    from sklearn.metrics import roc_auc_score
    from sklearn.model_selection import train_test_split

    rows = dataset.rows
    if len(rows) < MIN_RECORDS:
        raise SystemExit(
            f"refusing to train on {len(rows)} records (minimum {MIN_RECORDS}).\n"
            "Use the plugin with feedback.enabled = true for a while first."
        )

    if dataset.n_positive == 0 or dataset.n_positive == len(rows):
        raise SystemExit(
            "every record has the same outcome, so there is nothing to learn. "
            "Accept and reject some suggestions first."
        )

    y = np.array([1 if r.get("outcome") == POSITIVE else 0 for r in rows])
    vectoriser = DictVectorizer(sparse=False)
    X = vectoriser.fit_transform([featurise(r) for r in rows])

    # Split indices, not just X/y, so the baseline can be fit on exactly the
    # same training rows and scored on exactly the same held-out rows.
    indices = np.arange(len(rows))
    idx_train, idx_test = train_test_split(
        indices, test_size=0.25, random_state=seed, stratify=y
    )
    X_train, X_test = X[idx_train], X[idx_test]
    y_train, y_test = y[idx_train], y[idx_test]

    model = LogisticRegression(max_iter=1000, C=1.0, random_state=seed)
    model.fit(X_train, y_train)

    held_out_auc = float(roc_auc_score(y_test, model.predict_proba(X_test)[:, 1]))
    base_auc = baseline_auc([rows[i] for i in idx_train], [rows[i] for i in idx_test])

    weights = {
        name: round(float(coef), 6)
        for name, coef in zip(vectoriser.get_feature_names_out(), model.coef_[0])
        # Drop negligible weights so the exported model stays readable.
        if abs(coef) > 1e-4
    }

    return {
        "version": 1,
        "intercept": round(float(model.intercept_[0]), 6),
        "weights": weights,
        "numeric_scale": NUMERIC_SCALE,
        "categorical": list(CATEGORICAL),
        "crosses": [list(c) for c in CROSSES],
        "metrics": {
            "records": len(rows),
            "positives": dataset.n_positive,
            "held_out_auc": round(held_out_auc, 4),
            "baseline_auc": round(base_auc, 4),
            "beats_baseline": held_out_auc > base_auc,
        },
    }


def sigmoid(x: float) -> float:
    return 1.0 / (1.0 + math.exp(-x))


def score(model: dict[str, Any], row: dict[str, Any]) -> float:
    """Reference implementation. The Lua scorer must agree with this."""
    total = model["intercept"]
    for name, value in featurise(row).items():
        total += model["weights"].get(name, 0.0) * value
    return sigmoid(total)
