"""Preregistered forecast diagnostic; never reads into the reserved holdout.

All 550 cells reuse one paired forecast per origin and the same fixed set
of nonoverlapping target windows. Thresholds filter forecast direction only;
they are not order rules, independent trials, or permission to deploy.
"""
from dataclasses import dataclass
from datetime import datetime, timedelta
from hashlib import sha256
import json
from math import fsum
import re

from forecast_ablation import Checkpoint, Close, _price, _utc, evaluate_paired

HORIZONS = tuple(range(1, 23))
THRESHOLDS_BPS = tuple(range(5, 126, 5))


@dataclass(frozen=True)
class ResearchGrid:
    instrument: str
    source: str
    dataset_sha256: str
    close_series_sha256: str
    predictor_config_sha256: str
    registered_at: datetime
    research_from: datetime
    research_through: datetime
    reserved_from: datetime
    interval: timedelta
    context: int
    min_origins: int = 20

    def _record(self, checkpoint):
        if not isinstance(checkpoint, Checkpoint):
            raise ValueError("checkpoint metadata required")
        if (not all(isinstance(x, str) and x.strip()
                    for x in (self.instrument, self.source, checkpoint.revision,
                              checkpoint.provenance_reference))
                or not all(isinstance(x, str) and re.fullmatch(r"[0-9a-f]{64}", x)
                           for x in (self.dataset_sha256, self.close_series_sha256, self.predictor_config_sha256,
                                     checkpoint.weights_sha256, checkpoint.tokenizer_sha256))
                or not all(_utc(t) for t in (checkpoint.training_cutoff,
                                             checkpoint.available_from, self.registered_at,
                                             self.research_from, self.research_through,
                                             self.reserved_from))
                or not checkpoint.training_cutoff <= checkpoint.available_from <= self.registered_at
                       < self.research_from < self.research_through < self.reserved_from
                or not isinstance(self.interval, timedelta) or self.interval <= timedelta(0)
                or type(self.context) is not int or self.context < 1
                or type(self.min_origins) is not int or self.min_origins < 20):
            raise ValueError("invalid or non-prospective research registration")
        return {
            "design": "forecast-direction-v1", "instrument": self.instrument,
            "source": self.source, "dataset_sha256": self.dataset_sha256,
            "close_series_sha256": self.close_series_sha256,
            "predictor_config_sha256": self.predictor_config_sha256,
            "registered_at": self.registered_at.isoformat(),
            "research_from": self.research_from.isoformat(),
            "research_through": self.research_through.isoformat(),
            "reserved_from": self.reserved_from.isoformat(),
            "interval_microseconds": self.interval // timedelta(microseconds=1),
            "context": self.context, "min_origins": self.min_origins,
            "horizons": HORIZONS, "thresholds_bps": THRESHOLDS_BPS,
            "checkpoint": {"revision": checkpoint.revision,
                           "weights_sha256": checkpoint.weights_sha256,
                           "tokenizer_sha256": checkpoint.tokenizer_sha256,
                           "training_cutoff": checkpoint.training_cutoff.isoformat(),
                           "available_from": checkpoint.available_from.isoformat(),
                           "provenance_reference": checkpoint.provenance_reference},
        }

    def fingerprint(self, checkpoint):
        """Content pin only; verify timestamp, custody, and provenance externally."""
        payload = json.dumps(self._record(checkpoint), sort_keys=True, separators=(",", ":"))
        return sha256(payload.encode()).hexdigest()


def close_series_fingerprint(bars):
    """Hash the exact close-scoring view, not just the caller-declared archive."""
    digest = sha256(b"TradeLab:ForecastGrid:close-series:v1\n")
    for bar in bars:
        if not isinstance(bar, Close) or not _utc(bar.time) or not _price(bar.price):
            raise ValueError("invalid closed-bar series")
        digest.update(f"{bar.time.isoformat()} {float(bar.price).hex()}\n".encode("ascii"))
    return digest.hexdigest()


def evaluate_research_grid(*, design, checkpoint, registration_sha256, bars, predictor):
    """Run the identical prospective, research-only grid; reject any extra future rows.

    Supply a physically bounded research dataset from a separate holdout store.
    Checking the declaration pin does not verify the original dataset bytes or
    constrain an arbitrary predictor callback's permissions.
    """
    if not isinstance(design, ResearchGrid) or design.fingerprint(checkpoint) != registration_sha256:
        raise ValueError("registration fingerprint does not match")
    research_bars = tuple(bars)
    if not research_bars or any(not _utc(getattr(b, "time", None))
                                or b.time > design.research_through for b in research_bars):
        raise ValueError("only the bounded research archive may be supplied")
    if close_series_fingerprint(research_bars) != design.close_series_sha256:
        raise ValueError("close scoring view fingerprint does not match")
    paired = evaluate_paired(
        bars=research_bars, predictor=predictor, checkpoint=checkpoint,
        oos_from=design.research_from, oos_through=design.research_through,
        interval=design.interval, context=design.context, horizon=max(HORIZONS),
        min_origins=design.min_origins,
    )
    cells = []
    for lead in HORIZONS:
        pairs = paired["rows"][lead - 1::len(HORIZONS)]
        # Subtract prices before dividing so nearby prices retain precision.
        returns = [(10000 * ((r["forecast"] - r["persistence"]) / r["persistence"]),
                    10000 * ((r["actual"] - r["persistence"]) / r["persistence"])) for r in pairs]
        for threshold in THRESHOLDS_BPS:
            selected = [(1 if p > 0 else -1, a) for p, a in returns if abs(p) >= threshold]
            hits = sum(direction * realized > 0 for direction, realized in selected)
            cells.append({"horizon": lead, "threshold_bps": threshold, "origins": len(pairs),
                          "active": len(selected), "correct_direction": hits,
                          "coverage": len(selected) / len(pairs),
                          "conditional_direction_accuracy": hits / len(selected) if selected else None,
                          "signed_realized_move_bps": (
                              fsum(direction * realized for direction, realized in selected)
                              / len(selected) if selected else None)})
    return {"registration_sha256": registration_sha256, "origins": paired["origins"],
            "persistence_comparison_by_lead": paired["by_lead"], "cells": cells,
            "holdout_evaluated": False, "trade_evidence": False,
            "independent_trials": False}
