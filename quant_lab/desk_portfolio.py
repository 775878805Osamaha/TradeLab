"""Bind offline portfolio diagnostics to explicitly pinned development artifacts."""
import argparse
import json
import os
from dataclasses import dataclass
from hashlib import sha256
from heapq import nlargest
from itertools import chain, islice
from pathlib import Path
from math import expm1, fsum, isclose, isfinite, log1p
from statistics import StatisticsError, correlation, covariance, stdev

from lab import Idea
from market_data import load_dataset
from portfolio_research import (MAX_ROWS, OOS_MIN, SHA256, TRAIN_MIN, AllocationBlocked,
                                allocate, returns_for_strategy, _digest, _validate)


@dataclass(frozen=True)
class PortfolioInput:
    csv: Path
    manifest: Path
    csv_sha256: str
    manifest_sha256: str


def _empirical_tail_loss(returns):
    """Signed one-bar historical loss, not a gate or forecast."""
    n = len(returns)
    if not 0 < n <= MAX_ROWS or any(
        type(r) not in (int, float) or not -.999999 < r <= 10 or not isfinite(r)
        for r in returns
    ):
        raise AllocationBlocked("invalid or missing simple returns")
    full, remainder = divmod(n, 20)
    report = {
        "bars": n,
        "full_tail_observations": full,
        "boundary_weight_twentieths": remainder,
        "var_loss_per_bar": None,
        "expected_shortfall_loss_per_bar": None,
        "availability": "insufficient_tail_observations",
    }
    if full < 5:
        return report
    # Retain only the tail and its boundary. Index full is the 95% inverse
    # empirical CDF rank in descending loss order, including for n % 20 = 0.
    losses = nlargest(full + 1, (-float(r) if r else 0. for r in returns))
    boundary = losses[full]
    shortfall = fsum(chain(islice(losses, full), (boundary * (remainder / 20),))) / (n / 20)
    if not isfinite(shortfall):
        raise AllocationBlocked("nonfinite empirical tail loss")
    return {**report, "var_loss_per_bar": boundary,
            "expected_shortfall_loss_per_bar": shortfall, "availability": "measured"}


def _drawdown_episode(rows, legs, grid):
    """First deepest drawdown, using the most recent prior peak within this window."""
    wealth = peak = deepest = 0.
    high = top = low = -1
    recovery = None
    for i, r in enumerate(rows):
        wealth += log1p(r)
        if wealth >= peak:
            if low >= 0 and recovery is None:
                recovery = i
            peak, high = wealth, i
        depth = peak - wealth
        if depth > deepest:
            deepest, top, low, recovery = depth, high, i, None
    if low < 0:
        return None
    # Contributions use pre-bar wealth relative to peak, with daily or intraday
    # rebalancing at the same cadence as the equal-weight reference.
    weights = []
    relative = 1.
    for i in range(top + 1, low + 1):
        weights.append(relative / len(legs))
        relative *= 1 + rows[i]
    parts = [fsum(-w * leg[i] for i, w in enumerate(weights, top + 1)) for leg in legs]
    loss = -expm1(-deepest)
    if not isclose(fsum(parts), loss, abs_tol=1e-10, rel_tol=1e-9):
        raise AllocationBlocked("drawdown contributions failed reconciliation")
    return {"peak_close": grid[top].isoformat() if top >= 0 else None,
            "peak_is_initial_capital": top < 0, "trough_close": grid[low].isoformat(),
            "loss": loss, "decline_bars": low - top,
            "recovery_close": None if recovery is None else grid[recovery].isoformat(),
            "recovery_bars_from_trough": None if recovery is None else recovery - low,
            "unrecovered_at_window_end": recovery is None,
            "loss_contributions_in_sleeve_order": parts}


def _variance_attribution(sleeves, grid, start, stop):
    legs = [sleeve.returns[start:stop] for sleeve in sleeves]
    portfolio = [fsum(row) / len(legs) for row in zip(*legs, strict=True)]
    variance = stdev(portfolio) ** 2
    parts = [covariance(leg, portfolio) / len(legs) for leg in legs]
    if not isclose(fsum(parts), variance, rel_tol=1e-9, abs_tol=1e-20):
        raise AllocationBlocked("variance contributions failed reconciliation")
    shares = (None,) * len(parts) if variance == 0 else tuple(v / variance for v in parts)
    if not all(value is None or isfinite(value) for value in shares):
        raise AllocationBlocked("nonfinite portfolio variance shares")
    return {
        "bars": len(portfolio),
        "start_close": grid[start].isoformat(),
        "end_close": grid[stop - 1].isoformat(),
        "portfolio_returns_sha256": _digest(portfolio),
        "variance_per_bar": variance,
        "deepest_drawdown": _drawdown_episode(portfolio, legs, grid[start:stop]),
        "sleeves": [
            {"strategy_id": sleeve.strategy_id,
             "strategy_revision_sha256": sleeve.strategy_revision_sha256,
             "returns_sha256": _digest(leg),
             "variance_contribution": part, "variance_share": share}
            for sleeve, leg, part, share in zip(sleeves, legs, parts, shares, strict=True)
        ],
    }


def _benchmark(sleeves, cutoff, *, risk_attribution=False, historical_tail=False):
    """Fixed equal exposure for comparison only; no fitting or approval."""
    grid, ntrain = _validate(sleeves, cutoff)
    if len({s.exposure_group for s in sleeves}) != len(sleeves):
        raise AllocationBlocked("benchmark requires distinct market exposures")
    def metrics(start, stop):
        rows = [fsum(s.returns[i] for s in sleeves) / len(sleeves)
                for i in range(start, stop)]
        wealth_log = peak = drawdown = 0.
        for ret in rows:
            wealth_log += log1p(ret)
            peak = max(peak, wealth_log)
            drawdown = max(drawdown, -expm1(wealth_log - peak))
        if abs(wealth_log) > 700:
            raise AllocationBlocked("portfolio return compound overflow")
        result = {"bars": len(rows), "start_close": grid[start].isoformat(),
                  "end_close": grid[stop-1].isoformat(), "cumulative_return": expm1(wealth_log),
                  "max_drawdown": drawdown, "stddev_per_bar": stdev(rows),
                  "returns_sha256": _digest(rows)}
        if historical_tail:
            result["historical_loss_tail"] = _empirical_tail_loss(rows)
        return result
    prefixes = [s.returns[:ntrain] for s in sleeves]
    def corr(a,b):
        try:
            return correlation(a,b)
        except StatisticsError:
            return None  # Undefined for an inactive sleeve; not zero.
    report = {"schema":"tradelab.quant.equal_weight_reference.v1",
            "model":"fixed equal target weights each bar; sleeve simulator costs included; portfolio rebalance costs excluded",
            "annualization":"none",
            "bar_seconds":(grid[1]-grid[0]).total_seconds(),
            "train":metrics(0,ntrain),
            "evaluation":{"benchmark":metrics(ntrain,len(grid)), "weights_refit":False},
            "train_correlation":[[corr(a,b) for b in prefixes] for a in prefixes],
            "allocations":[{"strategy_id":s.strategy_id,"strategy_revision_sha256":s.strategy_revision_sha256,
                            "exposure_group":s.exposure_group,"weight":1/len(sleeves),
                            "data_sha256":s.data_sha256,"manifest_sha256":s.manifest_sha256}
                           for s in sleeves],
            "risk_approval":False, "execution_allowed":False}
    if historical_tail:
        report["historical_loss_tail_method"] = {
            "confidence_percent": 95,
            "sample": "same synchronized closed-bar net simple returns; training and evaluation separate",
            "signed_loss": "negative of the return; negative loss denotes gain",
            "var": "inverse empirical CDF without interpolation",
            "expected_shortfall": "mean of the worst 5% empirical mass, fractional boundary included",
            "minimum_whole_tail_observations": 5,
            "annualized": False,
            "risk_or_execution_authority": False,
        }
    if risk_attribution:
        report["variance_attribution"] = {
            "method": "sample covariance of each sleeve with the fixed portfolio, times fixed weight",
            "basis": "unannualized per-bar development returns",
            "training": _variance_attribution(sleeves, grid, 0, ntrain),
            "evaluation": _variance_attribution(sleeves, grid, ntrain, len(grid)),
        }
    return report


def run_diagnostic(primary, additional, *, study_bars, benchmark_only=False,
                   risk_attribution=False, historical_tail=False):
    """Fit only on study train; evaluate on development validation, not final."""
    if risk_attribution and not benchmark_only:
        raise AllocationBlocked("variance attribution requires fixed equal weights")
    if historical_tail and not benchmark_only:
        raise AllocationBlocked("historical loss tail requires fixed equal weights")
    sources = (primary, *tuple(additional))
    if not 2 <= len(sources) <= 8:
        raise AllocationBlocked("diagnostic requires 2–8 owner-pinned development sources")
    # Preflight the existing synchronized-history gates before opening any
    # source or running any sleeve; preserve the prior accepted partitions.
    if type(study_bars) is not int or study_bars <= 0:
        raise AllocationBlocked("portfolio study length must be a positive integer")
    expected_rows = study_bars * 4 // 5
    if expected_rows > MAX_ROWS:
        raise AllocationBlocked("portfolio development partition exceeds row budget")
    train_rows = study_bars * 3 // 5
    if (train_rows < max(TRAIN_MIN, 3 * len(sources)) or
            expected_rows - train_rows < OOS_MIN):
        raise AllocationBlocked("portfolio study length cannot form disjoint train and evaluation windows")
    if any(not isinstance(source, PortfolioInput) or
           not all(isinstance(pin, str) and SHA256.fullmatch(pin)
                   for pin in (source.csv_sha256, source.manifest_sha256))
           for source in sources):
        raise AllocationBlocked("portfolio input requires exact development pins")
    sleeves = []
    for index, source in enumerate(sources):
        data = load_dataset(source.csv, source.manifest)
        if (len(data.bars) != expected_rows or
                data.receipt["sha256"] != source.csv_sha256 or
                data.receipt["manifest_sha256"] != source.manifest_sha256):
            raise AllocationBlocked("portfolio input differs from pinned development partition")
        # One fixed rule per source. No candidate selection or retuning here.
        sleeves.append(returns_for_strategy(data, Idea(4, 10, 0.), strategy_id=f"diagnostic-{index+1}"))
    cutoff = sleeves[0].closes[train_rows-1]
    report = (_benchmark(sleeves, cutoff, risk_attribution=risk_attribution,
                         historical_tail=historical_tail)
              if benchmark_only else allocate(sleeves, train_through=cutoff))
    if (report["risk_approval"] is not False or report["execution_allowed"] is not False
            or report["evaluation"]["weights_refit"] is not False):
        raise RuntimeError("portfolio diagnostic unexpectedly exceeded development scope")
    return {**report, "scope": "pinned_development_validation_only",
            "final_holdout_used": False, "study_bars": study_bars}

def write_report(report, path):
    """Persist a new canonical report; return its exact byte digest."""
    payload = json.dumps(report, ensure_ascii=False, allow_nan=False, sort_keys=True).encode() + b"\n"
    with Path(path).open("xb") as out:
        out.write(payload)
        out.flush()
        os.fsync(out.fileno())
    return sha256(payload).hexdigest()


def main():
    parser = argparse.ArgumentParser(description="Run a local equal-weight development benchmark")
    parser.add_argument("--source", action="append", required=True, nargs=4,
                        metavar=("CSV", "MANIFEST", "CSV_SHA256", "MANIFEST_SHA256"))
    parser.add_argument("--study-bars", required=True, type=int,
                        help="declared study length; input must already contain only its 80%% development prefix")
    parser.add_argument("--risk-attribution", action="store_true",
                        help="add variance and peak-to-trough contributions on synchronized development returns")
    parser.add_argument("--historical-tail", action="store_true",
                        help="add historical per-bar loss VaR and expected shortfall")
    parser.add_argument("--output", required=True, type=Path)
    args = parser.parse_args()
    sources = [PortfolioInput(Path(csv), Path(manifest), data_sha, manifest_sha)
               for csv, manifest, data_sha, manifest_sha in args.source]
    try:
        report = run_diagnostic(sources[0], sources[1:], study_bars=args.study_bars,
                                benchmark_only=True, risk_attribution=args.risk_attribution,
                                historical_tail=args.historical_tail)
        digest = write_report(report, args.output)
    except (ValueError, OSError, ArithmeticError):
        parser.error("benchmark input, simulation or new output rejected")
    print(json.dumps({"schema": report["schema"], "sha256": digest}, sort_keys=True))


if __name__ == "__main__":
    main()
