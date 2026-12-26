"""Deterministic rolling family search witness. Public development data only."""
from __future__ import annotations

import argparse
from collections import deque
from dataclasses import asdict
from datetime import datetime, timezone
from hashlib import sha256
import json
from pathlib import Path
from statistics import median
from tempfile import TemporaryDirectory

from lab import POLICY, acceptable, score, screen_rejections
from market_data import load_dataset
from pipeline import canonical
from research_families import FAMILIES, catalog, positions, simulate_family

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
              intermediate_cost=False, include_training_trials=False):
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
    if include_training_trials:
        row["training_trials"] = trial_census
    return row


def _compare_frozen_first_fold(folds, bars, ideas):
    """Use the initial train winners as an unretuned development baseline."""
    by_definition = {canonical(asdict(idea)):idea for idea in ideas}
    first = folds[0]["families"]
    metrics = (("validation_base", 1.), ("validation_1_5x", 1.5), ("validation_2x", 2.))
    for fold in folds:
        start, stop = fold["validation_range"]
        rows = bars[start:stop]
        for family in FAMILIES:
            baseline = first[family]["winner"]
            active = fold["families"][family]
            unchanged = active["winner"] == baseline
            idea = by_definition[canonical(baseline)]
            frozen = {key:active[key] if unchanged else simulate_family(rows, idea, factor)
                      for key, factor in metrics}
            active["validation_rejections"] = {
                key:screen_rejections(active[key]) for key, _ in metrics
            }
            active["fixed_first_fold"] = {
                "candidate":baseline, "same_candidate":unchanged,
                "validation":frozen,
                "screen_pass":all(acceptable(metric) for metric in frozen.values()),
                "rejections":{key:screen_rejections(metric) for key, metric in frozen.items()},
            }


def _paired_benchmark_summary(folds):
    # Isolated fold simulations reset capital; these are not chain-linked returns.
    metrics = (("1x", "validation_base"), ("1.5x", "validation_1_5x"),
               ("2x", "validation_2x"))
    result = {}
    for family in FAMILIES:
        paired = [fold["families"][family] for fold in folds]
        breakdown = {}
        for label, metric in metrics:
            outcomes = [(item[metric], item["fixed_first_fold"]["validation"][metric])
                        for item in paired]
            deltas = [active["return"] - baseline["return"] for active, baseline in outcomes]
            gates = [(acceptable(active), acceptable(baseline)) for active, baseline in outcomes]
            breakdown[label] = {
                "refit_outperformed":sum(value > 0 for value in deltas),
                "frozen_outperformed":sum(value < 0 for value in deltas),
                "ties":sum(value == 0 for value in deltas),
                "median_paired_return_delta":median(deltas),
                "both_screen_pass":gates.count((True, True)),
                "refit_only_screen_pass":gates.count((True, False)),
                "frozen_only_screen_pass":gates.count((False, True)),
                "neither_screen_pass":gates.count((False, False)),
            }
        result[family] = {"fold_count":len(paired), "per_cost":breakdown}
    return result


def _cross_cost_benchmark_summary(folds):
    """Count robustness on each fold jointly, never across a synthetic equity curve."""
    outcomes = {}
    for family in FAMILIES:
        cells = [fold["families"][family] for fold in folds]
        counts = {"both_all_costs":0, "refit_only_all_costs":0,
                  "frozen_only_all_costs":0, "neither_all_costs":0}
        rejections = {"refit":{}, "frozen":{}}
        labels = {(True, True):"both_all_costs", (True, False):"refit_only_all_costs",
                  (False, True):"frozen_only_all_costs", (False, False):"neither_all_costs"}
        for cell in cells:
            failed = []
            for role, reports in (("refit", cell["validation_rejections"]),
                                  ("frozen", cell["fixed_first_fold"]["rejections"])):
                # A reason repeated under multiple costs counts once per fold.
                reasons = {reason for codes in reports.values() for reason in codes}
                failed.append(bool(reasons))
                for reason in sorted(reasons):
                    tally = rejections[role]
                    tally[reason] = tally.get(reason, 0) + 1
            counts[labels[(not failed[0], not failed[1])]] += 1
        outcomes[family] = {"fold_count":len(cells), "paired_gates":counts,
                            "rejected_folds_by_reason":rejections}
    return outcomes


def _screen_summary(folds):
    return {family: {
        "train_screen_passes":sum(x["families"][family]["train_screen_pass"] for x in folds),
        "validation_screen_passes":sum(x["families"][family]["validation_screen_pass"] for x in folds),
        "both_screen_passes":sum(x["families"][family]["train_screen_pass"] and
                                 x["families"][family]["validation_screen_pass"] for x in folds),
        "selected_variants":len({canonical(x["families"][family]["winner"]) for x in folds}),
    } for family in FAMILIES}


def audit(data, planned_bars, *, training_mode="anchored", compare_frozen=False,
          include_training_trials=False):
    if training_mode not in ("anchored", "rolling"):
        raise ValueError("unknown walk-forward training mode")
    if type(compare_frozen) is not bool or (compare_frozen and training_mode != "rolling"):
        raise ValueError("frozen benchmark requires rolling mode")
    if (type(include_training_trials) is not bool or
            (include_training_trials and training_mode != "rolling")):
        raise ValueError("training trial receipts require rolling mode")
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
                  intermediate_cost=training_mode == "rolling",
                  include_training_trials=include_training_trials)
        for window in windows
    ]
    if compare_frozen:
        _compare_frozen_first_fold(folds, bars, ideas)
    matrix = _screen_summary(folds)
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
    if compare_frozen:
        report["schema"] = "tradelab.research.walkforward.stage14.rolling.frozen.v2"
        report["benchmark"] = "first_train_window_only_same_validation_intervals"
        report["benchmark_summary_kind"] = "paired_fold_diagnostics_not_compounded_returns"
        report["benchmark_summary"] = _paired_benchmark_summary(folds)
        report["benchmark_cross_cost"] = _cross_cost_benchmark_summary(folds)
    if include_training_trials:
        report["training_trials_kind"] = "complete_fixed_catalog_train_2x_no_validation_results"
    return {**report,"report_sha256":sha256(canonical(report).encode()).hexdigest()}


def verify_training_receipt(report, *, development=None):
    """Check recorded evidence and optionally bind folds to admitted decoded rows.

    Does not replay the simulator, open Holdout, or grant execution authority.
    """
    if (type(report) is not dict or report.get("training_mode") != "rolling"
            or report.get("training_trials_kind") !=
            "complete_fixed_catalog_train_2x_no_validation_results"
            or any(report.get(key) is not False for key in
                   ("reserved_holdout_read", "risk_approval", "execution_allowed",
                    "paper_connected", "live_trading"))):
        raise ValueError("requires a rolling development training receipt")
    report_digest = report.get("report_sha256")
    if sha256(canonical({k:v for k,v in report.items() if k != "report_sha256"}).encode()
              ).hexdigest() != report_digest:
        raise ValueError("walk-forward receipt digest mismatch")
    if (report.get("schema") not in ("tradelab.research.walkforward.stage14.rolling.v2",
                                    "tradelab.research.walkforward.stage14.rolling.frozen.v2")
            or canonical(report.get("policy")) != canonical(asdict(POLICY))
            or canonical(report.get("validation_cost_factors")) != canonical([1, 1.5, 2])
            or report.get("validation_kind") != "development_diagnostic_not_sealed_judge"):
        raise ValueError("walk-forward receipt policy or protocol mismatch")
    receipt = report.get("development")
    scope = receipt.get("scope") if type(receipt) is dict else None
    n = receipt.get("bar_count") if type(receipt) is dict else None
    planned = report.get("planned_bars")
    if (type(n) is not int or type(planned) is not int
            or n != planned * 4 // 5 or receipt.get("provider") != "binance"
            or type(scope) is not dict or scope.get("market") != "spot"
            or type(report.get("training_window_bars")) is not int
            or report["training_window_bars"] != n // 2):
        raise ValueError("walk-forward receipt development plan mismatch")
    geometry = tuple(walk_windows(n))
    folds = report.get("folds")
    if type(folds) is not list or len(folds) != FOLDS:
        raise ValueError("walk-forward receipt fold count mismatch")
    definitions = {family:[asdict(idea) for idea in catalog() if idea.family == family]
                   for family in FAMILIES}
    expected = [idea for family in FAMILIES for idea in definitions[family]]
    if report.get("registered_family_variants") != len(expected):
        raise ValueError("walk-forward receipt catalog count mismatch")
    bars = None
    if development is not None:
        bars = development.bars
        if (len(bars) != n or receipt != development.receipt
                or any(a.close_time != b.time for a,b in zip(bars,bars[1:]))):
            raise ValueError("training receipt does not match admitted development data")
    for ordinal, fold in enumerate(folds):
        if type(fold) is not dict:
            raise ValueError("invalid walk-forward fold")
        trials, pins, families = (fold.get(key) for key in
                                  ("training_trials", "reproduction", "families"))
        if (type(trials) is not list or len(trials) != len(expected)
                or type(pins) is not dict or type(families) is not dict
                or set(families) != set(FAMILIES)
                or pins.get("train_trial_count") != len(expected)):
            raise ValueError("training census or family count mismatch")
        train_stop, score_start, score_stop = geometry[ordinal]
        train_start = train_stop - n // 2
        if (canonical(fold.get("training_range")) != canonical([train_start, train_stop])
                or canonical(fold.get("embargo_range")) != canonical([train_stop, score_start])
                or canonical(fold.get("validation_range")) != canonical([score_start, score_stop])):
            raise ValueError("training receipt fold does not match admitted windows geometry")
        if bars is not None:
            train = bars[train_start:train_stop]
            validation = bars[score_start:score_stop]
            if (fold.get("training_end") != train[-1].close_time.isoformat()
                    or fold.get("validation_first_open") != validation[0].time.isoformat()
                    or fold.get("validation_end") != validation[-1].close_time.isoformat()
                    or pins.get("train_input_sha256") != _window_digest(train)
                    or pins.get("validation_input_sha256") != _window_digest(validation)):
                raise ValueError("training receipt fold does not match admitted windows")
        if sha256(canonical(trials).encode()).hexdigest() != pins.get("train_trial_census_sha256"):
            raise ValueError("training census digest mismatch")
        grouped = {family:[] for family in FAMILIES}
        for row, definition in zip(trials, expected, strict=True):
            if (type(row) is not dict or row.keys() != {"candidate", "training_2x"}
                    or canonical(row["candidate"]) != canonical(definition)):
                raise ValueError("training census does not contain the exact ordered catalog")
            metrics = row["training_2x"]
            if type(metrics) is not dict or any(type(metrics.get(k)) not in (int,float)
                                                for k in ("return", "max_drawdown")):
                raise ValueError("training census scoring metrics are malformed")
            grouped[definition["family"]].append(row)
        for family, rows in grouped.items():
            top = min(rows, key=lambda row: (-score(row["training_2x"]), canonical(row["candidate"])))
            cell = families[family]
            if (type(cell) is not dict or cell.get("winner") != top["candidate"]
                    or cell.get("train_2x") != top["training_2x"]):
                raise ValueError("recorded winner does not match the training census")
            try:
                train_screen = all([acceptable(cell[key]) for key in ("train_base", "train_2x")])
                validation_screen = all([acceptable(cell[key]) for key in
                                         ("validation_base", "validation_1_5x", "validation_2x")])
            except (KeyError, TypeError) as exc:
                raise ValueError("recorded screen metrics are malformed") from exc
            if (cell.get("train_screen_pass") is not train_screen
                    or cell.get("validation_screen_pass") is not validation_screen):
                raise ValueError("recorded screen verdict does not match the cost metrics")
    _verify_frozen_benchmark(report, folds)
    if canonical(report.get("summary")) != canonical(_screen_summary(folds)):
        raise ValueError("recorded summary does not match the fold verdicts")
    return {"kind":"training_receipt_internal_consistency", "fold_count":len(folds),
            "trials_per_fold":len(expected), "report_sha256":report_digest,
            "development_windows_rechecked":bars is not None,
            "data_replayed":False, "execution_allowed":False}


def _verify_frozen_benchmark(report, folds):
    metadata = {"benchmark", "benchmark_summary_kind", "benchmark_summary",
                "benchmark_cross_cost"}
    frozen_schema = "tradelab.research.walkforward.stage14.rolling.frozen.v2"
    if report.get("schema") != frozen_schema:
        if metadata.intersection(report) or any(
                "fixed_first_fold" in cell or "validation_rejections" in cell
                for fold in folds for cell in fold["families"].values()):
            raise ValueError("unexpected frozen benchmark evidence")
        return
    if (report.get("benchmark") != "first_train_window_only_same_validation_intervals"
            or report.get("benchmark_summary_kind") != "paired_fold_diagnostics_not_compounded_returns"):
        raise ValueError("invalid frozen benchmark metadata")
    costs = ("validation_base", "validation_1_5x", "validation_2x")
    for fold in folds:
        for family in FAMILIES:
            cell = fold["families"][family]
            initial = folds[0]["families"][family]["winner"]
            same = cell["winner"] == initial
            frozen = cell.get("fixed_first_fold")
            if (type(frozen) is not dict or frozen.get("candidate") != initial
                    or frozen.get("same_candidate") is not same):
                raise ValueError("frozen benchmark changed its first-fold candidate")
            saved = frozen.get("validation")
            if (type(saved) is not dict or set(saved) != set(costs)
                    or same and any(saved[key] != cell[key] for key in costs)):
                raise ValueError("frozen benchmark costs do not match the paired evidence")
            try:
                fixed_rejections = {key:screen_rejections(saved[key]) for key in costs}
                refit_rejections = {key:screen_rejections(cell[key]) for key in costs}
            except (KeyError, TypeError) as exc:
                raise ValueError("malformed frozen benchmark metrics") from exc
            if (canonical(frozen.get("rejections")) != canonical(fixed_rejections)
                    or canonical(cell.get("validation_rejections")) != canonical(refit_rejections)
                    or frozen.get("screen_pass") is not (not any(fixed_rejections.values()))):
                raise ValueError("frozen benchmark verdict does not match its cost metrics")
    if (canonical(report.get("benchmark_summary")) != canonical(_paired_benchmark_summary(folds))
            or canonical(report.get("benchmark_cross_cost")) != canonical(_cross_cost_benchmark_summary(folds))):
        raise ValueError("frozen benchmark summary does not match paired folds")


def run(archives, acquired_utc, *, training_mode="anchored", compare_frozen=False,
        include_training_trials=False):
    if datetime.fromisoformat(acquired_utc).utcoffset() != timezone.utc.utcoffset(None):
        raise ValueError("acquired timestamp must be explicit UTC")
    # Archive acquisition belongs to the CLI, not the mobile evaluator.
    from research_process_recovery_stage13 import prepare

    with TemporaryDirectory(prefix="omx-walkforward-stage14-") as tmp:
        csv, meta, planned, provenance = prepare(Path(tmp), archives, acquired_utc)
        development = load_dataset(csv, meta)
        report = audit(development, planned, training_mode=training_mode,
                       compare_frozen=compare_frozen, include_training_trials=include_training_trials)
        if include_training_trials:
            verify_training_receipt(report, development=development)
        return {"archive_provenance":provenance, "result":report}


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("archive_root",type=Path)
    p.add_argument("--acquired-utc",required=True)
    p.add_argument("--output",type=Path,required=True)
    p.add_argument("--training-mode", choices=("anchored", "rolling"), default="anchored")
    p.add_argument("--compare-frozen", action="store_true")
    p.add_argument("--include-training-trials", action="store_true",
                   help="Include every already-scored 2x rolling training trial.")
    a = p.parse_args()
    evidence = run(a.archive_root,a.acquired_utc,training_mode=a.training_mode, compare_frozen=a.compare_frozen,
                   include_training_trials=a.include_training_trials)
    with a.output.open("x") as f:
        f.write(canonical(evidence)+"\n")


if __name__ == "__main__":
    main()
