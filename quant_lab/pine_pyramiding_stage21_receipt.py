"""Compare archived native market-only pyramid FIFO logs against PineRuntime."""
from argparse import ArgumentParser
import csv
from dataclasses import asdict
from datetime import datetime, timezone
from decimal import Decimal as D
from hashlib import sha256
import io
import json
from pathlib import Path

from ict_historical_stage13 import BTC, MARKET_SHA, START, STEP, load_market
from pine_runtime import PineRuntime


WINDOW = 17
PROBE = Path(__file__).with_name("pine_pyramiding_stage21_probe.pine")
TRADE_FIELDS = ("entry_id", "exit_id", "signed_qty", "entry_lane", "exit_lane",
                "entry_price", "exit_price", "fees")


def native_rows(raw):
    reader = csv.DictReader(io.StringIO(raw.decode("utf-8-sig"), newline=""))
    if reader.fieldnames != ["Date", "Message"]:
        raise ValueError("expected timestamped native Pine Logs transcription")
    rows = []
    for data in reader:
        i = len(rows)
        if set(data) != {"Date", "Message"} or not all(data.values()):
            raise ValueError("invalid native row")
        stamp = START+i*STEP
        when = datetime.fromisoformat(data["Date"])
        if when.tzinfo is None or when != datetime.fromtimestamp(stamp//1000,timezone.utc):
            raise ValueError("native observation timestamp mismatch")
        parts = data["Message"].split("|")
        if len(parts) != 9 or parts[:3] != ["OMXFIFO21",str(i),str(stamp)]:
            raise ValueError("invalid native case, index, timestamp or fields")
        values = tuple(_finite(x) for x in parts[3:7])
        trades = []
        for word in parts[7:]:
            if word == "none":
                trades.append(None)
            else:
                fields = word.split(":")
                if len(fields) != 8 or not all(fields[:2]):
                    raise ValueError("invalid native trade record")
                trades.append(tuple(fields[:2])+tuple(_finite(x) for x in fields[2:]))
        count = values[3]
        if count < 0 or int(count) != count or [t is not None for t in trades] != [count>=2,count>=1]:
            raise ValueError("native trade presence does not agree with count")
        rows.append((values,trades))
    if len(rows) != WINDOW:
        raise ValueError("missing or duplicate native rows")
    return rows


def _finite(text):
    from decimal import InvalidOperation
    try:
        value = D(text)
    except InvalidOperation as exc:
        raise ValueError("expected finite numeric field") from exc
    if not value.is_finite():
        raise ValueError("expected finite numeric field")
    return value


def local_source(native):
    """Preserve the source's order statements; strip only the native observer."""
    begin = "tradeRow(int n, int origin) =>\n"
    gate = "if barstate.isconfirmed"
    tail = "    int last = strategy.closedtrades-1\n"
    margin = ", margin_long=0, margin_short=0"
    if any(native.count(text) != 1 for text in (begin,gate,tail,margin)):
        raise ValueError("unexpected probe structure")
    start,blocks = native.split(begin)
    helper,remaining = blocks.split(gate)
    orders,observer = remaining.split(tail)
    if any(f"strategy.{fn}(" in helper+observer for fn in ("entry","order","exit","close","close_all","cancel","cancel_all")):
        raise ValueError("unexpected orders in observer-only code")
    # Native explicit zero margin maps to the no-margin broker.
    return start.replace(margin,"")+gate+orders+"plot(strategy.opentrades,display=display.none)\n"


def _closed_tuple(trade):
    # Normalize only the display alias for strategy.close(id). Named limit
    # exits must retain their exact user-supplied order ID.
    if trade.exit_reason=="close":
        exit_id=f"Close entry(s) order {trade.exit_id}"
    elif trade.exit_reason=="close_all":
        exit_id="Close position order"
    else:
        exit_id=trade.exit_id
    return (trade.entry_id,exit_id,trade.quantity*(1 if trade.direction=="long" else -1),
            D(trade.entry_bar),D(trade.exit_bar),trade.entry_price,trade.exit_price,
            trade.entry_fee+trade.exit_fee)


def compare(market,native):
    if sha256(market).hexdigest() != MARKET_SHA:
        raise ValueError("market pin mismatch")
    chart = [b for b in load_market(market)[(BTC,"5")] if START<=b.time<START+WINDOW*STEP]
    if [b.time for b in chart] != [START+i*STEP for i in range(WINDOW)]:
        raise ValueError("missing independent candles")
    original = native_rows(native)
    probe = PROBE.read_bytes()
    source = local_source(probe.decode("utf-8"))
    runtime = PineRuntime(source,chart_symbol=BTC,chart_timeframe="5",symbol_mintick=.01,audit_strategy=True)
    changes,closed,records = [],[],[]
    count_fields = 0

    def check(i,name,a,b):
        nonlocal count_fields
        count_fields += 1
        if a!=b and (not isinstance(a,D) or not isinstance(b,D)
                     or abs(a-b) > (D(".00000001") if name.endswith(("_price",".fees")) else D(0))):
            changes.append(dict(lane=i,field=name,native=a,local=b))

    for i,(bar,(native_values,native_trades)) in enumerate(zip(chart,original,strict=True)):
        tick=runtime.step(bar)
        snap = runtime.last_strategy_receipt.evaluation
        closed.extend(snap.new_closed)
        values = (D(str(bar.close)),snap.position.quantity_signed if snap.position else D(0),
                  D(tick.plots[0][1]),D(snap.closed_count))
        trades = ([None]*2+list(map(_closed_tuple,closed)))[-2:]
        for name,a,b in zip(("close","position_size","open_count","closed_count"),native_values,values,strict=True):
            check(i,name,a,b)
        for j,(left,right) in enumerate(zip(native_trades,trades,strict=True)):
            check(i,f"trade_{j}.present",left is not None,right is not None)
            if left is not None and right is not None:
                for name,a,b in zip(TRADE_FIELDS,left,right,strict=True):
                    check(i,f"trade_{j}.{name}",a,b)
        records.append(dict(time=bar.time, position_size=values[1], closed_count=snap.closed_count,
                            latest_trades=trades,pending_local=[asdict(p) for p in snap.pending]))
    broker = runtime.broker
    expected_lots = ["L-old","L-link","L-link","L-last","S-same","S-other","S-other","S-same"]
    valid = (not changes and len(broker.fills)==10 and not broker.pending_orders and
             [t.entry_id for t in broker.closed_trades]==expected_lots and broker.position_size==0)
    return dict(passes=valid,compared_rows=WINDOW,compared_fields=count_fields,
                matching=count_fields-len(changes),differences=changes,native_sha256=sha256(native).hexdigest(),
                native_format="manually transcribed visible Pine Logs, original timestamps/payload",
                source_sha256=sha256(probe).hexdigest(),local_source_sha256=sha256(source.encode()).hexdigest(),
                market_sha256=MARKET_SHA,local_rows=records, fills=[asdict(f) for f in broker.fills],
                trades=[asdict(t) for t in broker.closed_trades],
                scope="historical single-market-command same-direction pyramiding and FIFO close attribution")


if __name__ == "__main__":
    parser = ArgumentParser(description=__doc__)
    parser.add_argument("market",type=Path)
    parser.add_argument("native",type=Path)
    args = parser.parse_args()
    receipt = compare(args.market.read_bytes(),args.native.read_bytes())
    print(json.dumps(receipt,indent=2,default=str))
    raise SystemExit(not receipt["passes"])
