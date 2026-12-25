"""Offline structural research on a bounded, admitted BTCUSDT Spot 3m snapshot."""
import argparse
from dataclasses import replace
from hashlib import sha256
import json
from pathlib import Path

from market_data import Dataset, load_dataset
from scenario_history import aggregate
from scenario_study import structure_outcomes
from smart_scenarios import scan, validate


def observations(data, *, audit=False):
    """Derive only complete UTC-aligned 15m bars, including on a truncated prefix."""
    m = data.receipt
    if (
        (m["provider"], m["symbol"], m["price_basis"], m["timeframe"])
        != ("binance", "BTCUSDT", "last_trade", "3m")
        or not data.bars
        or data.bars[0].time.timestamp() % 900
    ):
        raise ValueError("BTCUSDT Spot 3m data starting on a UTC quarter hour required")
    validate(data)
    context = Dataset(
        tuple(aggregate(data.bars, 5)),
        dict(provider=m["provider"], symbol=m["symbol"], price_basis=m["price_basis"],
             timeframe="15m", provenance="derived_from_closed_3m"),
    )
    return scan(data, context, as_of=data.bars[-1].close_time, audit=audit)


def audit_history(data):
    n = len(data.bars)
    if not 150 <= n <= 2048:
        raise ValueError("audit requires 150 to 2048 consecutive three-minute candles")
    rows = observations(data, audit=True)
    # Independent restarts, including one inside an incomplete 15-minute bucket.
    lengths = (n // 2, n - 5 if (n - 5) % 5 else n - 4)
    for length in lengths:
        replayed = observations(replace(data, bars=data.bars[:length]))
        if replayed != rows[:length]:
            raise ValueError("scenario prefix changed")
    # Labels are evaluated only after the feature sequence is frozen.
    digest = sha256(json.dumps(rows, sort_keys=True, allow_nan=False).encode()).hexdigest()
    return dict(
        scope="offline_overlapping_plans_only",
        source_sha256=data.receipt["sha256"],
        first_open=data.bars[0].time.isoformat(),
        last_close_exclusive=data.bars[-1].close_time.isoformat(),
        chan_reference_matches=n,
        restarted_scenario_prefixes=lengths,
        snapshots_sha256=digest,
        center_visible_bars=sum(bool(row and row["chan"]["center"]) for row in rows),
        **structure_outcomes(data, rows),
    )


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("csv", type=Path)
    parser.add_argument("manifest", type=Path)
    args = parser.parse_args()
    report = audit_history(load_dataset(args.csv, args.manifest))
    print(json.dumps(report, indent=2, sort_keys=True, allow_nan=False))
