"""Bind offline portfolio diagnostics to explicitly pinned development artifacts."""
import argparse
import json
import os
from dataclasses import dataclass
from hashlib import sha256
from pathlib import Path
from math import expm1, fsum, log1p
from statistics import StatisticsError, correlation, stdev

from lab import Idea
from market_data import load_dataset
from portfolio_research import AllocationBlocked, allocate, returns_for_strategy, _digest, _validate


@dataclass(frozen=True)
class PortfolioInput:
    csv: Path
    manifest: Path
    csv_sha256: str
    manifest_sha256: str


def _benchmark(sleeves, cutoff):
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
        return {"bars": len(rows), "start_close": grid[start].isoformat(),
                "end_close": grid[stop-1].isoformat(), "cumulative_return": expm1(wealth_log),
                "max_drawdown": drawdown, "stddev_per_bar": stdev(rows),
                "returns_sha256": _digest(rows)}
    prefixes = [s.returns[:ntrain] for s in sleeves]
    def corr(a,b):
        try:
            return correlation(a,b)
        except StatisticsError:
            return None  # Undefined for an inactive sleeve; not zero.
    return {"schema":"tradelab.quant.equal_weight_reference.v1",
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


def run_diagnostic(primary, additional, *, study_bars, benchmark_only=False):
    """Fit only on study train; evaluate on development validation, not final."""
    sources = (primary, *tuple(additional))
    if not 2 <= len(sources) <= 8:
        raise AllocationBlocked("diagnostic requires 2–8 owner-pinned development sources")
    expected_rows = study_bars * 4 // 5
    train_rows = study_bars * 3 // 5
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
    report = _benchmark(sleeves, cutoff) if benchmark_only else allocate(sleeves, train_through=cutoff)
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
    parser.add_argument("--output", required=True, type=Path)
    args = parser.parse_args()
    sources = [PortfolioInput(Path(csv), Path(manifest), data_sha, manifest_sha)
               for csv, manifest, data_sha, manifest_sha in args.source]
    try:
        report = run_diagnostic(sources[0], sources[1:], study_bars=args.study_bars, benchmark_only=True)
        digest = write_report(report, args.output)
    except (ValueError, OSError, ArithmeticError):
        parser.error("benchmark input, simulation or new output rejected")
    print(json.dumps({"schema": report["schema"], "sha256": digest}, sort_keys=True))


if __name__ == "__main__":
    main()
