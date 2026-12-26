"""Local CLI: test two fixed EMA-cross hypotheses on admitted Binance Spot development data.

The immutable per-candidate receipts are stored by the existing Pine engine.
The deterministic summary is reconstructed on rerun; no comparison is a quality
verdict, and this command does not validate, rank, or authorize strategies.
"""
import argparse
import json

from intent_backtest import execute, read_report
from research_worker_lease import ResearchWorkerBusy, own_research_worker

_PERIODS = (5, 12)
_MAX_ROWS = 4000
_SOURCE = """//@version=6
strategy("Development EMA hypothesis")
period = input.int(5, "period")
average = ta.ema(close, period)
if ta.crossover(close, average)
    strategy.entry("L", strategy.long)
if ta.crossunder(close, average)
    strategy.close("L")
"""


def discover(lab, seed):
    job = lab.queue.status(seed)
    if not job or job["kind"] != "development":
        raise ValueError("known development seed required")
    plan = json.loads(lab.get(job["receipt_sha256"], max_bytes=512000))
    if (type(plan) is not dict or type(plan.get("study_bars")) is not int
            or not 1 <= plan["study_bars"] <= _MAX_ROWS):
        raise ValueError("development discovery row budget exceeded")
    receipt = plan.get("receipt")
    if (type(receipt) is not dict or receipt.get("provider") != "binance"
            or type(receipt.get("scope")) is not dict
            or receipt["scope"].get("market") != "spot"
            or receipt.get("price_basis") != "last_trade"):
        raise ValueError("discovery requires Binance Spot last-trade development data")
    with own_research_worker(lab):
        return _discover_owned(lab, seed)


def _discover_owned(lab, seed):
    results = []
    for period in _PERIODS:
        revision = lab.strategy_registry().freeze(
            f"generated-ema-v1-{period}", _SOURCE, {"period": period},
            author="local-discovery", engine_version="development-v1")
        identifier = lab.record_development_intent(revision["revision_sha256"], seed)[
            "experiment_sha256"]
        evidence = execute(lab, identifier)
        if read_report(lab, identifier) != evidence:
            raise ValueError("discovery evidence was not persisted")
        report = json.loads(evidence["body"])
        results.append({"period": period, "experiment_sha256": identifier,
                        "receipt_sha256": evidence["sha256"], "status": report["status"],
                        "backtest": None if report["backtest"] is None else
                        {k: report["backtest"][k] for k in ("bars", "fills", "closed_trades")}})
    return {"catalog_version": "ema-cross-development-v1", "scope": "development_only", "qualification": False,
            "paper_eligible": False, "candidates": results}


def main():
    from local_worker import LocalLab
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--root", required=True)
    parser.add_argument("seed")
    args = parser.parse_args()
    try:
        result = discover(LocalLab(args.root), args.seed)
    except ResearchWorkerBusy:
        parser.exit(2, "local research worker busy; retry after the running job finishes\n")
    print(json.dumps(result, sort_keys=True))


if __name__ == "__main__":
    main()
