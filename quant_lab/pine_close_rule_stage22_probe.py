"""Generate market-only native Pine probes and verify timestamped Pine Logs.

Never emits an alleged native result without an explicit original Pine Logs
file. The pre-existing sealed BTC input remains private. Reproducible local
semantics and source fingerprints are available without exporting raw bars.
"""
from argparse import ArgumentParser
import csv
from datetime import datetime, timezone
from decimal import Decimal as D
from hashlib import sha256
import io
import json
from pathlib import Path

from pine_runtime import Bar, PineRuntime, valid_bar


MARKET_SHA = "ae871feb1631e0f36ebed0982e4f9ae6bb0b1ce63dca72ed96311f003793fd09"
SYMBOL = "BINANCE:BTCUSDT"
START = 1796688000000
STEP = 300_000
PREFIX = "OMXCLOSE22"


def source(version, cap, rule):
    if type(version) is not int or version not in (5, 6) or type(cap) is not int or not 2 <= cap <= 8:
        raise ValueError("invalid dialect or pyramiding probe cap")
    if rule not in ("FIFO", "ANY"):
        raise ValueError("expected FIFO or ANY")
    s = f"""//@version={version}
strategy("TradeLab Stage 22 | {version}/{cap}/{rule}", initial_capital=1000000, pyramiding={cap}, process_orders_on_close=true, commission_type=strategy.commission.percent, commission_value=0.1, close_entries_rule="{rule}")
fmt(float n) => str.tostring(n, "0.########")
int lane = int((time-{START})/{STEP})
var int firstBar = na
var int seen = 0
if barstate.isconfirmed and time >= {START} and lane < {2*cap+8}
    if na(firstBar)
        firstBar := bar_index
    log.info("{PREFIX}|{version}|{cap}|{rule}|B|" + str.tostring(time, "#") + "|" + fmt(open) + "|" + fmt(high) + "|" + fmt(low) + "|" + fmt(close) + "|" + fmt(volume) + "|" + fmt(strategy.position_size) + "|" + fmt(strategy.opentrades) + "|" + fmt(strategy.closedtrades))
    if strategy.closedtrades > seen
        for n = seen to strategy.closedtrades - 1
            log.info("{PREFIX}|{version}|{cap}|{rule}|T|" + str.tostring(time, "#") + "|" + fmt(n) + "|" + strategy.closedtrades.entry_id(n) + "|" + fmt(strategy.closedtrades.size(n)) + "|" + fmt(strategy.closedtrades.entry_bar_index(n)-firstBar) + "|" + fmt(strategy.closedtrades.exit_bar_index(n)-firstBar) + "|" + fmt(strategy.closedtrades.entry_price(n)) + "|" + fmt(strategy.closedtrades.exit_price(n)) + "|" + fmt(strategy.closedtrades.commission(n)))
        seen := strategy.closedtrades
"""
    for side, name, start in (("long","L",0),("short","S",cap+4)):
        for i in range(cap+1):
            s += (f'    if lane == {start+i}\n'
                  f'        strategy.entry("{name}{i}", strategy.{side}, qty=0.25)\n')
        s += (f'    if lane == {start+cap+1}\n'
              f'        strategy.close("{name}{cap-1}", qty=0.125)\n'
              f'    if lane == {start+cap+2}\n'
              f'        strategy.close_all()\n')
    return s+'plot(strategy.position_size, display=display.none)\n'


def load(raw, cap):
    if sha256(raw).hexdigest() != MARKET_SHA:
        raise ValueError("sealed market digest mismatch")
    chart = json.loads(raw)
    if chart["market_symbol"] != SYMBOL or chart["resolution_minutes"] != 5:
        raise ValueError("wrong market context")
    bars = [Bar(row[0],row[1],*map(float,row[2:])) for row in chart["rows"]
            if START <= row[0] < START + (2*cap+8)*STEP]
    if [x.time for x in bars] != [START + STEP*i for i in range(2*cap+8)] or not all(map(valid_bar,bars)):
        raise ValueError("missing or malformed candles")
    return bars


def _row(message, ident):
    words = message.split("|")
    if words[:4] != [PREFIX,*map(str,ident)] or len(words) < 6:
        raise ValueError("wrong probe identity")
    kind, stamp = words[4], int(words[5])
    widths = {"B": 14, "T": 14}
    if kind not in widths or len(words) != widths[kind]:
        raise ValueError("unexpected probe fields")
    values = tuple(x if kind=="T" and i==1 else D(x) for i,x in enumerate(words[6:]))
    if any(isinstance(x,D) and not x.is_finite() for x in values):
        raise ValueError("nonfinite probe field")
    return kind,stamp,*values


def local(raw, ident):
    version,cap,rule = ident
    script = source(*ident)
    r = PineRuntime(script, chart_symbol=SYMBOL, chart_timeframe="5", symbol_mintick=.01)
    rows = [_row(line,ident) for bar in load(raw,cap) for line in r.step(bar).logs]
    t = r.broker.closed_trades
    if r.broker.position_size or len(r.broker.fills)!=2*cap+4 or len(t)!=2*cap+2:
        raise ValueError("unexpected fills, closed lots or remaining positions")
    # Independent rule-specific oracle for every historical closed lot.
    order = [i for i in range(cap)]
    for side,start in (("L",0),("S",cap+4)):
        batch = [x for x in t if x.entry_id.startswith(side)]
        named = cap-1
        first = 0 if rule=="FIFO" else named
        expectation = [(first,D(".125"),start+cap+1)]
        expectation.extend((i,D(".125") if i==first else D(".25"),start+cap+2) for i in order)
        if [(x.entry_id,x.quantity,x.exit_bar) for x in batch] != [
                (side+str(lot),qty,at) for lot,qty,at in expectation]:
            raise ValueError("closed lot attribution disagrees with independent oracle")
    return dict(version=version,pyramiding=cap,rule=rule,script_sha256=sha256(script.encode()).hexdigest(),
                local_bar_rows=sum(x[0]=="B" for x in rows),local_trade_rows=sum(x[0]=="T" for x in rows),
                closed_lots=len(t),fills=len(r.broker.fills),result_sha256=_digest(rows)),rows


def _digest(rows):
    return sha256(json.dumps(rows, default=str, separators=(",",":")).encode()).hexdigest()


def compare(raw, native, ident):
    result,expected = local(raw,ident)
    reader = csv.DictReader(io.StringIO(native.decode("utf-8-sig"), newline=""))
    if reader.fieldnames != ["Date","Message"]:
        raise ValueError("expected timestamped original Pine Logs")
    actual = []
    for data in reader:
        if set(data)!={"Date","Message"} or not all(data.values()):
            raise ValueError("bad native CSV record")
        row = _row(data["Message"],ident)
        stamp = datetime.fromisoformat(data["Date"])
        if stamp.tzinfo is None or stamp != datetime.fromtimestamp(row[1]//1000,timezone.utc):
            raise ValueError("native log timestamp mismatch")
        actual.append(row)
    if len(actual)!=len(expected):
        raise ValueError("native log is incomplete or contains duplicate records")
    failures = []
    count = 0
    for n,(observed,reference) in enumerate(zip(actual,expected,strict=True)):
        for i,(a,b) in enumerate(zip(observed,reference,strict=True)):
            count += 1
            # Source emits 8 decimal places; only fees permit a one-digit
            # last-place rounding difference. Context, labels and size exact.
            if a!=b and not (observed[0]==reference[0]=="T" and i==9
                             and type(a) is type(b) is D and abs(a-b)<=D("1e-8")):
                failures.append(dict(row=n,column=i,native=a,local=b))
    return dict(result,passes=not failures,compared_fields=count,matched_fields=count-len(failures),
                native_sha256=sha256(native).hexdigest(),differences=failures)


def main():
    parser = ArgumentParser(description=__doc__)
    parser.add_argument("--version", type=int, choices=(5,6), default=6)
    parser.add_argument("--cap", type=int, choices=range(2,9), default=2)
    parser.add_argument("--rule", choices=("FIFO","ANY"), default="ANY")
    parser.add_argument("--market",type=Path)
    parser.add_argument("--native",type=Path)
    parser.add_argument("--all-local",action="store_true")
    args=parser.parse_args()
    ident=(args.version,args.cap,args.rule)
    if not args.market:
        if args.native or args.all_local:
            parser.error("--market is required for comparison")
        print(source(*ident),end="")
    elif args.all_local:
        if args.native:
            parser.error("--all-local does not consume native logs")
        raw=args.market.read_bytes()
        results=[local(raw,(v,c,r))[0] for v in (5,6) for c in range(2,9) for r in ("FIFO","ANY")]
        print(json.dumps(dict(source="local independent ledger oracle", native_execution=False,
                              market_sha256=MARKET_SHA, cases=results),indent=2))
    else:
        raw=args.market.read_bytes()
        result=compare(raw,args.native.read_bytes(),ident) if args.native else local(raw,ident)[0]
        print(json.dumps(result,indent=2,default=str))
        return not result.get("passes",True)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
