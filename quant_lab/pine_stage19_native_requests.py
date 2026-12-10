"""Compare confirmed TradingView Pine Logs to the Stage19 bounded request profile.

This tool reads only owner-provided logs. It does not access any account, network,
calendar-feed, Replay or realtime venue. The Pine probes log separate raw close
columns as well as the dynamic and nested outputs under test.
"""
import argparse
from decimal import Decimal
from hashlib import sha256
import json
from pathlib import Path

from pine_runtime import Bar, PineRuntime

PREFIX = "OMXDYN19|"
FIRST = 1796680800000
LAST_EXCLUSIVE = 1796695200000
CHART_MS = 300000
SPECS = (
    ("BINANCE:BTCUSDT", "5"), ("BINANCE:BTCUSDT", "15"),
    ("BINANCE:ETHUSDT", "5"), ("BINANCE:ETHUSDT", "15"),
    ("BINANCE:ETHUSDT", "30"),
)
OBSERVED_FIELDS = ("tickerId", "interval", "routed", "nested", "nestedId")
PROBES = Path(__file__).with_name("pine") / "probes"
SOURCE_HASHES = {
    5: "f153479ab09ff86b66a4fdf45790d1ca73e85da89dab5f0ea8a65b6447fa9ef0",
    6: "78d371ac65afd111b91c47b7a57a09d899a51de1bf9eb1d19e83dc9717ecfade",
}


def _parse(lines):
    rows = []
    for line in lines.splitlines():
        _, marker, payload = line.partition(PREFIX)
        if not marker:
            continue
        parts = payload.strip().split("|")
        if len(parts) != 16:
            raise ValueError("truncated or malformed native log row")
        rows.append((int(parts[0]), parts[1:6], parts[6:]))
    rows.sort()
    if [r[0] for r in rows] != list(range(FIRST, LAST_EXCLUSIVE, CHART_MS)):
        raise ValueError("capture must contain every chart candle exactly once")
    return rows


def _local_feed(rows):
    feeds = {k: [] for k in SPECS}
    for timestamp, _, prices in rows:
        for i, (symbol, frame) in enumerate(SPECS):
            opening, close = prices[2*i:2*i+2]
            if opening in ("NaN", "na"):
                if close not in ("NaN", "na"):
                    raise ValueError("missing native timestamp has a populated close")
                continue
            duration = int(frame) * 60000
            start = int(opening)
            if start % duration or start + duration != timestamp + CHART_MS:
                raise ValueError("unsealed or misaligned raw native field")
            close = float(Decimal(close))
            # The request expressions read only time and close. These records
            # are close-history vectors; repeated close is NOT observed OHLC.
            feeds[symbol,frame].append(Bar(start,start+duration,close,close,close,close,0))
    if any(not rows for rows in feeds.values()):
        raise ValueError("native capture did not provide all request feeds")
    return feeds


def compare(version, log_path):
    source = (PROBES / f"dynamic_stage19_v{version}.pine").read_bytes()
    if sha256(source).hexdigest() != SOURCE_HASHES[version]:
        raise ValueError("probe source differs from pinned native witness")
    raw = log_path.read_bytes()
    native = _parse(raw.decode("utf-8"))
    feeds = _local_feed(native)
    # This is precisely the captured price/time input. No expected results are
    # copied into evaluated series. Ignore first 6 rows as a declared warm-up
    # for gaps_off, whose carry value before the captured prefix is unavailable.
    engine = PineRuntime(source.decode("utf-8"),feeds=feeds,chart_symbol=SPECS[0][0],chart_timeframe="5")
    mismatches = []
    compared = 0
    for i,(bar, (stamp, expected, _)) in enumerate(zip(feeds[SPECS[0]],native,strict=True)):
        if bar.time != stamp:
            raise ValueError("native base feed and original logs have different chart keys")
        result = engine.step(bar).logs
        actual = _parse_row(result)
        if i < 6:
            continue
        for j,(observed, target) in enumerate(zip(actual[1:6],expected,strict=True)):
            if j in (2,3) and observed not in ("NaN", "na") and target not in ("NaN", "na"):
                equal = Decimal(observed) == Decimal(target)
            else:
                equal = observed == target
            compared += 1
            if not equal:
                mismatches.append({"time":stamp,"field":OBSERVED_FIELDS[j],"native":target,"local":observed})
    return {"version": version,"source_sha256":sha256(source).hexdigest(),"native_sha256":sha256(raw).hexdigest(),
            "captured_rows":len(native),"warmup_rows":6,"compared_rows":len(native)-6,
            "confirmed_historical":True,"series_verified":["time","close"],
            "fields_compared":compared,"fields_matched":compared-len(mismatches),"mismatches":mismatches}


def _parse_row(logs):
    if len(logs) != 1 or not logs[0].startswith(PREFIX):
        raise ValueError("missing local log record")
    return logs[0][len(PREFIX):].split("|")


def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--version",type=int,choices=(5,6),required=True)
    parser.add_argument("log",type=Path)
    cfg=parser.parse_args()
    summary=compare(cfg.version,cfg.log)
    print(json.dumps(summary,indent=2))
    return bool(summary["mismatches"])


if __name__=="__main__":
    raise SystemExit(main())
