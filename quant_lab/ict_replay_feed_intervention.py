"""Private-fixture causal diagnostic, not a Pine or execution-policy change.

Run the checked-in observer verbatim twice. The treatment changes only the
explicit peer feed to an empty, valid fixed-grid series. This tests a uniform
peer outage over the loaded archive, not a reconstruction of native Replay.
"""
import argparse
from collections import Counter
import csv
import hashlib
import io
import json
from pathlib import Path
import time
import zipfile

from pine_model_audit import OBSERVER_FILES, bars, compare, log_rows, overrides, read
from pine_mtf import FixedTimeframeFeed
from pine_runtime import PineRuntime

PEER = ("BINANCE:ETHUSDT", "60")
PEER_PERIOD = 3_600_000


def summarize_effect(reference, baseline, treatment):
    if reference.keys() != baseline.keys() or baseline.keys() != treatment.keys():
        raise ValueError("the event receipt grids must match for every compared candle")
    added = Counter()
    removed = Counter()
    extras_removed = Counter()
    original_reference_removed = Counter()
    for key, initial in baseline.items():
        a, b, r = Counter(initial), Counter(treatment[key]), Counter(reference[key])
        for event, count in (a-b).items():
            kind = event[0]
            removed[kind] += count
            extras_removed[kind] += min(count, (a-r)[event])
            original_reference_removed[kind] += (a&r)[event] - (b&r)[event]
        for event, count in (b-a).items():
            added[event[0]] += count
    return {
        "baseline": compare(reference, baseline),
        "empty_peer_treatment": compare(reference, treatment),
        "events_removed": dict(removed), "events_added": dict(added),
        "baseline_exact_reference_removed": dict(+original_reference_removed),
        "baseline_extras_removed": dict(+extras_removed),
    }


def run(baseline_archive, supplement_archive):
    source = (Path(__file__).parent / "pine" / OBSERVER_FILES["Forever"]).read_bytes()
    script = source.decode()
    with zipfile.ZipFile(baseline_archive) as archive, zipfile.ZipFile(supplement_archive) as extra:
        candles = bars(extra, "BTCUSDT_5m")
        feeds = {("BINANCE:BTCUSDT", "5"): candles,
                 ("BINANCE:BTCUSDT", "60"): bars(archive, "BTCUSDT_1h"),
                 PEER: bars(archive, "ETHUSDT_1h")}
        observed = json.loads(read(archive, "Forever_Inputs_Observed.json"))
        ref = read(archive, "Forever_Model_Pine_Logs_Repeat.csv")
    reference = log_rows(r["Message"] for r in csv.DictReader(io.StringIO(ref.decode())))
    out = []
    seconds = []
    for empty in (False, True):
        engine = PineRuntime(script, feeds=feeds, allow_future=True,
                             chart_symbol="BINANCE:BTCUSDT", chart_timeframe="5",
                             chart_standard=True, symbol_mintick=.01, symbol_pointvalue=1,
                             exchange_timezone="UTC", inputs=overrides(script, observed),
                             statement_budget=50_000)
        if empty:
            # Explicit experimental input only; PineRuntime's public feed
            # validation still refuses an absent feed in normal use.
            engine.feeds[(PEER[0], PEER_PERIOD)] = FixedTimeframeFeed(PEER_PERIOD, ())
        started = time.perf_counter()
        logs = []
        for i, candle in enumerate(candles):
            logs.extend(engine.step(candle, mode="replay", dataset_last=i == len(candles)-1).logs)
        out.append(log_rows(logs))
        seconds.append(round(time.perf_counter()-started, 3))
    return {**summarize_effect(reference, *out),
            "observer_sha256": hashlib.sha256(source).hexdigest(),
            "reference_sha256": hashlib.sha256(ref).hexdigest(),
            "candles_per_run": len(candles), "execution_seconds": seconds,
            "scope": "uniform explicit peer series outage; offline diagnostic, not native Replay parity"}


if __name__ == "__main__":
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("baseline", type=Path)
    p.add_argument("supplement", type=Path)
    args = p.parse_args()
    print(json.dumps(run(args.baseline, args.supplement), indent=2))
