"""Deterministic rolling family search witness. Public development data only."""
from __future__ import annotations

import argparse
from collections import deque
from dataclasses import asdict
from datetime import datetime, timezone
from hashlib import sha256
import json
from pathlib import Path
from tempfile import TemporaryDirectory

from lab import POLICY, acceptable, score
from market_data import load_dataset
from pipeline import canonical
from research_families import FAMILIES, catalog, positions, simulate_family
from research_process_recovery_stage13 import prepare

FOLDS = 4
EMBARGO = 5  # Max registered persistence; no bars/inventory cross a scoring boundary.


def walk_windows(n):
    if type(n) is not int or n < 400:
        raise ValueError("walk-forward requires >=400 contiguous development bars")
    initial = n // 2
    for i in range(FOLDS):
        train_stop = initial + (n-initial)*i//FOLDS
        test_stop = initial + (n-initial)*(i+1)//FOLDS
        yield train_stop, train_stop+EMBARGO, test_stop


def observed_online(bars, idea):
    """Independent one-bar-at-a-time implementation; never sees the next row."""
    n = idea.lookback
    history = deque(maxlen=n)
    previous_close = None
    remaining = 0
    targets = []
    for b in bars:
        enter = False
        if len(history) == n:
            first_close = history[0][1]
            ceiling = max(item[0] for item in history)
            mean_close = sum(item[1] for item in history)/n
            if idea.family == "time_series_momentum":
                enter = b.close > first_close * (1+idea.threshold)
            elif idea.family == "donchian_breakout":
                enter = b.close > ceiling * (1+idea.threshold)
            elif idea.family == "mean_reversion":
                enter = b.close < mean_close * (1-idea.threshold)
                if b.close >= mean_close:
                    remaining = 0
            elif idea.family == "atr_range_expansion":
                if history[0][2] is not None:
                    atr = sum(item[2] for item in history)/n
                    enter = atr > 0 and b.close-b.open > idea.threshold*atr and b.close > history[-1][0]
            else:
                raise ValueError("unexpected registered family")
        if not remaining and enter:
            remaining = idea.persistence
        targets.append(remaining > 0)
        if remaining:
            remaining -= 1
        tr = (None if previous_close is None
              else max(b.high-b.low,abs(b.high-previous_close),abs(b.low-previous_close)))
        history.append((b.high,b.close,tr))
        previous_close = b.close
    return targets


def _assert_parity(bars, ideas, cuts):
    counts = 0
    for idea in ideas:
        observed = positions(bars, idea)
        expected = observed_online(bars, idea)
        for i, (a, b) in enumerate(zip(observed, expected, strict=True)):
            if a != b:
                raise ValueError(f"online signal mismatch {idea} at {bars[i].time.isoformat()}")
        for cut in cuts:
            if positions(bars[:cut], idea) != expected[:cut]:
                raise ValueError(f"prefix causality mismatch {idea} at cut {cut}")
            counts += cut
    return counts


def _window_digest(bars):
    """Fingerprint decoded simulator inputs, not archive bytes or execution results."""
    digest = sha256(b"tradelab.walkforward.market-bars.v1\n")
    for row in bars:
        packed = [row.time.isoformat(), row.close_time.isoformat(), row.open,
                  row.high, row.low, row.close, row.volume]
        digest.update((canonical(packed)+"\n").encode("utf-8"))
    return digest.hexdigest()


def _fold_row(bars, ideas, train_stop, test_start, test_stop, *, train_start=0,
              intermediate_cost=False):
    train = bars[train_start:train_stop]
    validation = bars[test_start:test_stop]
    families = {}
    trial_census = []
    for family in FAMILIES:
        inputs = [idea for idea in ideas if idea.family == family]
        ranked = [(simulate_family(train, idea, 2.), idea) for idea in inputs]
        if intermediate_cost:
            trial_census.extend(
                {"candidate":asdict(idea), "training_2x":metric}
                for metric, idea in ranked)
        # Fixed tie-break. Scoring and selection never see validation rows.
        train_metric, winner = min(ranked, key=lambda item: (-score(item[0]), canonical(asdict(item[1]))))
        base_train = simulate_family(train, winner)
        base = simulate_family(validation, winner)
        stress = simulate_family(validation, winner, 2.)
        families[family] = {
            "winner":asdict(winner),"train_base":base_train,"train_2x":train_metric,
            "validation_base":base,"validation_2x":stress,
            "train_screen_pass":acceptable(base_train) and acceptable(train_metric),
            "validation_screen_pass":acceptable(base) and acceptable(stress),
        }
        if intermediate_cost:
            moderate = simulate_family(validation, winner, 1.5)
            families[family]["validation_1_5x"] = moderate
            families[family]["validation_screen_pass"] &= acceptable(moderate)
    row = {
        "training_range":[train_start,train_stop],"embargo_range":[train_stop,test_start],
        "validation_range":[test_start,test_stop],
        "training_end":train[-1].close_time.isoformat(),
        "validation_first_open":validation[0].time.isoformat(),
        "validation_end":validation[-1].close_time.isoformat(),
        "diagnostic_only":True,"families":families,
    }
    if intermediate_cost:
        row["reproduction"] = {
            "train_input_sha256":_window_digest(train),
            "validation_input_sha256":_window_digest(validation),
            "train_trial_count":len(trial_census),
            "train_trial_census_sha256":sha256(canonical(trial_census).encode()).hexdigest(),
        }
    return row


def audit(data, planned_bars, *, training_mode="anchored"):
    if training_mode not in ("anchored", "rolling"):
        raise ValueError("unknown walk-forward training mode")
    n = len(data.bars)
    if (type(planned_bars) is not int or n != planned_bars*4//5
            or data.receipt.get("provider") != "binance"
            or data.receipt.get("scope", {}).get("market") != "spot"
            or data.receipt.get("bar_count") != n):
        raise ValueError("requires exact public Binance Spot development slice")
    bars = data.bars
    if any(a.close_time != b.time for a,b in zip(bars,bars[1:])):
        raise ValueError("contiguous input required")
    ideas = catalog()
    if max(x.persistence for x in ideas) > EMBARGO:
        raise ValueError("registered persistence exceeds the predeclared embargo")
    windows = tuple(walk_windows(n))
    cuts = tuple(sorted({1,*[k for window in windows for k in window]}))
    comparisons = _assert_parity(bars, ideas, cuts)
    folds = [
        _fold_row(bars, ideas, *window,
                  train_start=window[0] - n // 2 if training_mode == "rolling" else 0,
                  intermediate_cost=training_mode == "rolling")
        for window in windows
    ]
    matrix = {family: {
        "train_screen_passes":sum(x["families"][family]["train_screen_pass"] for x in folds),
        "validation_screen_passes":sum(x["families"][family]["validation_screen_pass"] for x in folds),
        "both_screen_passes":sum(x["families"][family]["train_screen_pass"] and
                                 x["families"][family]["validation_screen_pass"] for x in folds),
        "selected_variants":len({canonical(x["families"][family]["winner"]) for x in folds}),
    } for family in FAMILIES}
    report = {
        "schema":"tradelab.research.walkforward.stage14.v1",
        "policy":asdict(POLICY),"development":data.receipt,"planned_bars":planned_bars,
        "registered_family_variants":len(ideas),"independent_signal_comparisons":n*len(ideas),
        "prefix_signal_comparisons":comparisons,"prefix_cuts":cuts,"folds":folds,
        "summary":matrix,"validation_kind":"development_diagnostic_not_sealed_judge",
        "reserved_holdout_read":False,"risk_approval":False,"execution_allowed":False,
        "paper_connected":False,"live_trading":False,
    }
    if training_mode == "rolling":
        report.update(schema="tradelab.research.walkforward.stage14.rolling.v2",
                      training_mode="rolling", training_window_bars=n // 2,
                      validation_cost_factors=[1, 1.5, 2])
    return {**report,"report_sha256":sha256(canonical(report).encode()).hexdigest()}


def run(archives, acquired_utc, *, training_mode="anchored"):
    if datetime.fromisoformat(acquired_utc).utcoffset() != timezone.utc.utcoffset(None):
        raise ValueError("acquired timestamp must be explicit UTC")
    with TemporaryDirectory(prefix="omx-walkforward-stage14-") as tmp:
        csv, meta, planned, provenance = prepare(Path(tmp), archives, acquired_utc)
        return {"archive_provenance":provenance,"result":audit(load_dataset(csv, meta), planned, training_mode=training_mode)}


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("archive_root",type=Path)
    p.add_argument("--acquired-utc",required=True)
    p.add_argument("--output",type=Path,required=True)
    p.add_argument("--training-mode", choices=("anchored", "rolling"), default="anchored")
    a = p.parse_args()
    evidence = run(a.archive_root,a.acquired_utc,training_mode=a.training_mode)
    with a.output.open("x") as f:
        f.write(canonical(evidence)+"\n")


if __name__ == "__main__":
    main()
