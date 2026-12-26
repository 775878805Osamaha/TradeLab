"""Compare TradingView Pine Logs to PineRuntime for idle close-tick Stop amendments."""
from argparse import ArgumentParser
from dataclasses import asdict
from datetime import datetime, timezone
from decimal import Decimal as D, InvalidOperation
from hashlib import sha256
import json
from pathlib import Path
import csv
import io

from ict_historical_stage13 import BTC, MARKET_SHA, START, STEP, load_market
from pine_runtime import PineRuntime

WINDOW = 14
PROBE = Path(__file__).with_name("pine_stop_amendment_stage16_probe.pine")
FIELDS = ("close", "position_size", "entry_lane", "entry_price", "closed_count", "exit_price", "fees")


def rows(raw, *, tag="OMXSTOP16"):
    reader = csv.DictReader(io.StringIO(raw.decode("utf-8-sig"), newline=""))
    if reader.fieldnames != ["Date", "Message"]:
        raise ValueError("expected timestamped Pine Logs transcription")
    output = []
    for row in reader:
        lane = len(output)
        if set(row) != {"Date", "Message"} or not all(row.values()):
            raise ValueError("bad native row")
        expected = START + lane * STEP
        when = datetime.fromisoformat(row["Date"])
        if when.tzinfo is None or when != datetime.fromtimestamp(expected // 1000, timezone.utc):
            raise ValueError("native observation timestamp mismatch")
        data = row["Message"].split("|")
        if len(data) != 3 + len(FIELDS) or data[:3] != [tag, str(lane), str(expected)]:
            raise ValueError("bad case, lane, timestamp or fields")
        try:
            values = tuple(None if value == "NaN" else D(value) for value in data[3:])
        except InvalidOperation as exc:
            raise ValueError("expected decimal native values") from exc
        if any(x is not None and not x.is_finite() for x in values):
            raise ValueError("nonfinite native value")
        output.append(values)
    if len(output) != WINDOW:
        raise ValueError("incomplete or duplicate native capture")
    return output


def local_source(native):
    """Replace observation-only tail with host evaluation audit.

    The native opentrades/closedtrades getters in the observer are not all
    supported locally. The order logic is identical. Disabled native margin
    uses the local no-margin profile; the local broker is not afforded any
    margin behavior while reproducing this test.
    """
    marker = '    int entryLane = strategy.opentrades > 0 ? strategy.opentrades.entry_bar_index(0)-firstBar : na\n'
    if native.count(marker) != 1 or native.count(", margin_long=0, margin_short=0") != 1:
        raise ValueError("unexpected native source")
    prefix, observer = native.split(marker)
    if "strategy.entry(" in observer or "strategy.close(" in observer or "strategy.cancel(" in observer:
        raise ValueError("unexpected orders in observer")
    return prefix.replace(", margin_long=0, margin_short=0", "") + "plot(strategy.position_size,display=display.none)\n"


def compare_stop_probe(market, native, *, probe, tag, expected_fills, scope):
    if sha256(market).hexdigest() != MARKET_SHA:
        raise ValueError("market pin mismatch")
    chart = [b for b in load_market(market)[(BTC, "5")] if START <= b.time < START + WINDOW * STEP]
    if [b.time for b in chart] != [START + i * STEP for i in range(WINDOW)]:
        raise ValueError("missing independent candles")
    original = rows(native, tag=tag)
    script = probe.read_bytes()
    source = local_source(script.decode("utf-8"))
    runtime = PineRuntime(source, chart_symbol=BTC, chart_timeframe="5", symbol_mintick=.01, audit_strategy=True)
    diffs, local = [], []
    trade = None
    for lane, (tv, bar) in enumerate(zip(original, chart, strict=True)):
        runtime.step(bar)
        snap = runtime.last_strategy_receipt.evaluation
        if snap.new_closed:
            trade = snap.new_closed[-1]
        pos = snap.position
        seen = (D(str(bar.close)), pos.quantity_signed if pos else D(0),
                D(pos.entry_bar) if pos else None, pos.entry_price if pos else None, D(snap.closed_count),
                trade.exit_price if trade else None, trade.entry_fee + trade.exit_fee if trade else None)
        for i, (expected, received) in enumerate(zip(tv, seen, strict=True)):
            tolerance = D("0.00000001") if i in (3, 5, 6) else D(0)
            if expected != received and (expected is None or received is None or abs(expected-received) > tolerance):
                diffs.append(dict(lane=lane, field=FIELDS[i], native=expected, local=received))
        local.append(dict(time=bar.time, **dict(zip(FIELDS,seen,strict=True))))
    broker = runtime.broker
    fills = broker.fills
    shape = [(f.order_id, f.quantity, f.submitted_bar, f.filled_bar, f.phase) for f in fills] == expected_fills
    count = WINDOW * len(FIELDS)
    return dict(compared_rows=WINDOW, compared_fields=count, matching=count-len(diffs), differences=diffs,
                passes=not diffs and shape and len(broker.closed_trades) == 2 and not broker.pending_orders,
                fills=[asdict(f) for f in fills], trades=[asdict(t) for t in broker.closed_trades], local_rows=local,
                native_sha256=sha256(native).hexdigest(), source_sha256=sha256(script).hexdigest(),
                local_source_sha256=sha256(source.encode()).hexdigest(), market_sha256=MARKET_SHA,
                native_format="manually transcribed visible Pine Logs; timestamp and payload preserved",
                scope=scope)


def compare(market, native):
    return compare_stop_probe(
        market, native, probe=PROBE, tag="OMXSTOP16",
        expected_fills=[
            ("amend-buy", D("1.25"), 0, 2, "intrabar"), ("amend-buy", D("1.25"), 3, 3, "close"),
            ("amend-sell", D("1.25"), 5, 7, "intrabar"), ("amend-sell", D("1.25"), 8, 8, "close")],
        scope="historical single-entry, fixed qty, tick-grid idle close-tick Stop amendment and cancel",
    )


if __name__ == "__main__":
    parser = ArgumentParser(description=__doc__)
    parser.add_argument("market", type=Path)
    parser.add_argument("native", type=Path)
    args = parser.parse_args()
    result = compare(args.market.read_bytes(), args.native.read_bytes())
    print(json.dumps(result, indent=2, default=str))
    raise SystemExit(not result["passes"])
