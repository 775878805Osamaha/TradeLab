"""Compare same-ID limit amendment TradingView Pine Logs to local Pine execution.

The signed-position, entry-time, entry-price, closed-count, exit-price and fees
fields are read at the script's evaluation point before close-tick fills.
Requires the original, independent, fingerprinted Stage 13 candle capture.
"""
import argparse
from decimal import Decimal as D, InvalidOperation, ROUND_HALF_UP
from hashlib import sha256
import json
from pathlib import Path

from ict_historical_stage13 import BTC, MARKET_SHA, START, STEP, _messages, load_market
from pine_strategy import PineBroker, StrategyConfig

WINDOW = 14
PROBE = Path(__file__).with_name("pine_limit_amendment_stage15_probe.pine")


def rows(raw):
    result = []
    for message in _messages(raw):
        lane = len(result)
        fields = message.split("|")
        if len(fields) != 10 or fields[:3] != ["OMXAMEND15", str(lane), str(START+lane*STEP)]:
            raise ValueError("wrong case, index, or timestamp")
        try:
            values = tuple(None if value == "NaN" else D(value) for value in fields[3:])
        except InvalidOperation as exc:
            raise ValueError("expected decimal native values") from exc
        if any(value is not None and not value.is_finite() for value in values):
            raise ValueError("nonfinite native result")
        result.append(values)
    if len(result) != WINDOW:
        raise ValueError("incomplete or duplicate native capture")
    return result


def local(market):
    if sha256(market).hexdigest() != MARKET_SHA:
        raise ValueError("market pin mismatch")
    bars = [bar for bar in load_market(market)[(BTC, "5")] if START <= bar.time < START+WINDOW*STEP]
    if [bar.time for bar in bars] != [START+i*STEP for i in range(WINDOW)]:
        raise ValueError("missing independent candles")
    source = PROBE.read_bytes()
    broker = PineBroker(StrategyConfig(initial_capital=D(1_000_000), tick_size=D(".01"),
                                      commission_percent=D(".1"), slippage_ticks=3,
                                      process_orders_on_close=True))
    evaluated = []
    for lane, bar in enumerate(bars):
        o, h, l, c = (D(str(value)) for value in (bar.open, bar.high, bar.low, bar.close))
        broker.on_bar_open(lane, o, high=h, low=l, close=c)
        broker.mark_close(lane, c)
        if lane in (0, 5, 10):
            name = {0: "amend-buy", 5: "amend-sell", 10: "amend-cancel"}[lane]
            side, factor = ("short", D(2)) if lane == 5 else ("long", D(".5"))
            initial = (c*factor).quantize(D(".01"), rounding=ROUND_HALF_UP)
            broker.entry(name, side, 2, limit=initial)
        if lane in (1, 6, 11):
            name = {1: "amend-buy", 6: "amend-sell", 11: "amend-cancel"}[lane]
            side, offset = ("short", D("-.20")) if lane == 6 else ("long", D(".20"))
            broker.entry(name, side, D("1.25"), limit=c+offset)
            if lane == 11:
                broker.cancel(name)
        if lane in (3, 8):
            broker.close("amend-buy" if lane == 3 else "amend-sell")
        snap = broker.snapshot(0, 0)
        pos = snap.position
        trade = snap.new_closed[-1] if snap.closed_count else None
        evaluated.append((c, pos.quantity_signed if pos else D(0), D(pos.entry_bar) if pos else None,
                          pos.entry_price if pos else None, D(snap.closed_count),
                          trade.exit_price if trade else None,
                          trade.entry_fee+trade.exit_fee if trade else None))
        broker.on_bar_close(lane, c)
    return evaluated, broker, sha256(source).hexdigest()


def compare(market, native):
    original = rows(native)
    evaluated, broker, source_hash = local(market)
    differences = []
    for i, (native_row, local_row) in enumerate(zip(original, evaluated)):
        for j, (a, b) in enumerate(zip(native_row, local_row)):
            tolerance = D("0.00000001") if j in (3, 5, 6) else D(0)
            if a != b and (a is None or b is None or abs(a-b) > tolerance):
                differences.append(dict(lane=i, column=j, native=str(a), local=str(b)))
    fills = broker.fills
    exact_scenario = [(f.order_id, f.quantity, f.filled_bar, f.phase) for f in fills] == [
        ("amend-buy", D("1.25"), 1, "close"), ("amend-buy", D("1.25"), 3, "close"),
        ("amend-sell", D("1.25"), 6, "close"), ("amend-sell", D("1.25"), 8, "close")]
    return dict(compared_rows=WINDOW, compared_fields=WINDOW*7, differences=differences,
                matching=WINDOW*7-len(differences), fills=len(fills), closed=len(broker.closed_trades),
                native_sha256=sha256(native).hexdigest(), source_sha256=source_hash,
                market_sha256=MARKET_SHA, passes=not differences and exact_scenario,
                scope="both-side isolated same-ID limit close-tick amendment and canceled amendment")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("market", type=Path)
    parser.add_argument("native", type=Path)
    args = parser.parse_args()
    receipt = compare(args.market.read_bytes(), args.native.read_bytes())
    print(json.dumps(receipt, indent=2))
    raise SystemExit(not receipt["passes"])
