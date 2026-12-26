"""Create isolated native TVC:GOLD 60m limit-verification A/B probes.

Load chosen order inputs from a private case file; no restricted historical
bars, derived levels, or native receipts are embedded. The Stage 12 script
is imported read-only and never overwritten.
"""
from dataclasses import dataclass, asdict
from pathlib import Path
import argparse
from decimal import Decimal as D
from hashlib import sha256
import json


@dataclass(frozen=True)
class GoldCase:
    side: str
    start_ms: int
    limit_distance: int
    limit: str

    def __post_init__(self):
        if self.side not in ("long", "short"):
            raise ValueError("choose long or short")
        if type(self.start_ms) is not int or not 0 < self.start_ms <= 10**16:
            raise ValueError("expected a positive epoch millisecond")
        if type(self.limit_distance) is not int or not 1 <= self.limit_distance <= 1_000_000:
            raise ValueError("expected a bounded positive limit distance in ticks")
        try:
            exact = D(self.limit)
        except (ArithmeticError, TypeError, ValueError) as err:
            raise ValueError("invalid case limit") from err
        if (not isinstance(self.limit, str) or len(self.limit) > 48
                or not exact.is_finite() or exact <= 0 or abs(exact.adjusted()) > 15
                or exact % D(".001")):
            raise ValueError("expected case limit on the positive Gold tick grid")


def _treatment(verify):
    if type(verify) is not int or verify not in (0, 1):
        raise ValueError("choose verification 0 or 1")


def build_gold_probe(base_source: str, *, case: GoldCase, verify: int):
    _treatment(verify)
    replacements = {
        'TradeLab Stage 12 isolated price-order receipt': 'TradeLab Stage 13 Gold limit receipt',
        'backtest_fill_limits_assumption=0)': f'backtest_fill_limits_assumption={verify})',
        'input.time(0, "Submission bar open': f'input.time({case.start_ms}, "Submission bar open',
        'input.string("long", "Direction"': f'input.string("{case.side}", "Direction"',
        'input.int(200, "Limit distance': f'input.int({case.limit_distance}, "Limit distance',
        'input.int(12, "Subsequent bars"': 'input.int(2, "Subsequent bars"',
        'input.float(0.01, "Fixed quantity"': 'input.float(1.0, "Fixed quantity"',
        '    strategy.entry("P12",': f'    log.info("P13LIMIT|VERIFY|{verify}")\n    strategy.entry("P12",',
    }
    for old, new in replacements.items():
        if base_source.count(old) != 1:
            raise ValueError(f"base probe pattern mismatch: {old}")
        base_source = base_source.replace(old, new)
    return base_source


def compare_gold(run_bytes: bytes, *, case: GoldCase, verify: int, bars, expected_sha256=None,
                 marker_format="declared-v1"):
    """Compare archived prices and native records using a private predeclared case."""
    import csv
    import io
    from pine_price_entry_native_receipt_stage12 import ProbeInputs, compare_native

    _treatment(verify)
    bars = tuple(bars)
    _case_prices(case, bars)
    expected = ProbeInputs("TVC:GOLD", "60", D(".001"), D(1), "limit", case.side, D(1), limit=D(case.limit))
    # The declared treatment is necessary but not proof of the effective
    # Properties. An archived screenshot/metadata of those is required too.
    lines = csv.DictReader(io.StringIO(run_bytes.decode("utf-8-sig"), newline=""))
    rows = [row.get("Message") or "" for row in lines]
    records = [msg for msg in rows if msg.startswith(("P13LIMIT|", "P12ORDER|"))]
    labels = {"declared-v1": f"P13LIMIT|VERIFY|{verify}", "compact-v1": f"P13LIMIT|{verify}"}
    if marker_format not in labels:
        raise ValueError("unknown pinned treatment marker format")
    if (len(records) < 2 or records[0] != labels[marker_format]
            or not records[1].startswith("P12ORDER|SUB|")
            or any(msg.startswith("P13LIMIT|") for msg in records[1:])):
        raise ValueError("missing or inconsistent declared verification treatment marker")
    return compare_native(run_bytes, expected=expected, bars=bars, expected_sha256=expected_sha256,
                          limit_verification_ticks=verify)


def _case_prices(case, bars):
    hour = 3_600_000
    ms = case.start_ms
    if tuple((b.time_ms, b.close_ms) for b in bars) != tuple(
        (ms + index * hour, ms + (index + 1) * hour) for index in range(3)
    ):
        raise ValueError("independent chart window differs from the 3 predeclared hourly candles")
    init, touch, penetration = (b.prices for b in bars)
    tick, level = D(".001"), D(case.limit)
    sign = 1 if case.side == "long" else -1
    if init.close - sign * case.limit_distance * tick != level:
        raise ValueError("independent evaluation close does not imply the declared limit")
    if (case.side == "long" and not
        (min(touch.open, penetration.open) > level and touch.low == level and penetration.low <= level - tick)
            or case.side == "short" and not
            (max(touch.open, penetration.open) < level and touch.high == level and penetration.high >= level + tick)):
        raise ValueError("predeclared touch/penetration not present in independently supplied chart")


def archived_gold_window(raw: bytes, *, case: GoldCase):
    """Read the older independent Stage 10 60m file, never the price-probe log."""
    from ahv10_native_extension import FILES
    from pine_context_archive import read_native_batch
    from pine_price_entry_native_receipt_stage12 import ChartBar
    from pine_price_orders import HistoricalBar

    capture = Path(__file__).with_name("ahv10_native_extension.pine").read_bytes()
    source_hash = sha256(capture).hexdigest()
    batch = read_native_batch(raw, source_sha256=source_hash, expected_raw_sha256=FILES["Gold"])
    symbol, period, _, _, tick, point = batch.metadata
    if (symbol, period, D(tick), D(point)) != ("TVC:GOLD", "60", D(".001"), D(1)):
        raise ValueError("unexpected independent Gold feed properties")
    hour = 3_600_000
    candles = tuple(b for b in batch.chart if case.start_ms <= b.start < case.start_ms + 3 * hour)
    out = tuple(ChartBar(b.start, b.end, HistoricalBar(i, b.open, b.high, b.low, b.close))
                for i, b in enumerate(candles))
    _case_prices(case, out)
    return out


def run_gold_local(raw: bytes, *, case: GoldCase, verify: int):
    """Execute a local-only A/B scenario on the independently pinned OHLC."""
    from pine_runtime import Bar, PineRuntime

    _treatment(verify)
    r = PineRuntime(f"""//@version=6
strategy("Stage 13 scoped local counterpart", initial_capital=100000000, commission_value=0.25, slippage=2,
         backtest_fill_limits_assumption={verify})
if bar_index == 0
    strategy.entry("P12", strategy.{case.side}, qty=1, limit={D(case.limit):f})
plot(strategy.position_size)
""", symbol_mintick=.001, symbol_pointvalue=1, audit_strategy=True)
    bars = archived_gold_window(raw, case=case)
    for chart in bars:
        b = chart.prices
        r.step(Bar(chart.time_ms, chart.close_ms, float(b.open), float(b.high),
                   float(b.low), float(b.close), 0))
    return {
        "local_only": True, "side": case.side, "verification_ticks": verify,
        "archive_sha256": sha256(raw).hexdigest(), "fills": [asdict(f) for f in r.broker.fills],
        "fill_candle_open_ms": [bars[f.filled_bar].time_ms for f in r.broker.fills],
    }


def read_cases(path):
    rows = tuple(GoldCase(**row) for row in json.loads(path.read_text(encoding="utf-8")))
    if not 1 <= len(rows) <= 2 or len({r.side for r in rows}) != len(rows):
        raise ValueError("supply one distinct scenario per side")
    return rows


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("output", type=Path, help="new directory for standalone scripts")
    p.add_argument("--cases", type=Path, required=True, help="private predeclared order scenarios JSON")
    a = p.parse_args()
    base = Path(__file__).with_name("pine_price_entry_stage12_probe.pine").read_text(encoding="utf-8")
    cases = read_cases(a.cases)
    a.output.mkdir(exist_ok=False)
    receipt = {}
    for case in cases:
        for verify in (0, 1):
            filename = f"Gold_{case.side}_verify_{verify}.pine"
            raw = build_gold_probe(base, case=case, verify=verify).encode()
            (a.output / filename).write_bytes(raw)
            receipt[filename] = sha256(raw).hexdigest()
    print(json.dumps(receipt, sort_keys=True, indent=2))


if __name__ == "__main__":
    main()
