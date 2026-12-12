"""Scoped, exact TradingView close-limit verification on independent native bars."""
import argparse
from decimal import Decimal
import hashlib
import json
from pathlib import Path

from ict_historical_stage13 import BTC, START, STEP, MARKET_SHA, _messages, load_market
from pine_strategy import PineBroker, StrategyConfig

D = Decimal
PROBE_START = START
WINDOW = 13


def fields_from_native(raw):
    rows=[]
    for i, message in enumerate(_messages(raw)):
        fields = message.split("|")
        if len(fields) != 10 or fields[:3] != ["OMXCLOSE14",str(i),str(PROBE_START+i*STEP)]:
            raise ValueError("wrong native case, order, or clock")
        r=tuple(None if x == "NaN" else D(x) for x in fields[3:])
        if any(x is not None and not x.is_finite() for x in r):
            raise ValueError("invalid native value")
        rows.append(r)
    if len(rows)!=WINDOW:
        raise ValueError("incomplete or duplicate native capture")
    return rows


def run(market, native):
    if hashlib.sha256(market).hexdigest() != MARKET_SHA:
        raise ValueError("market pin mismatch")
    rows=fields_from_native(native)
    data=[b for b in load_market(market)[(BTC,"5")] if PROBE_START<=b.time<PROBE_START+WINDOW*STEP]
    if len(data)!=WINDOW or rows[0][0]!=D(str(data[0].close)):
        raise ValueError("missing independent candles")
    b=PineBroker(StrategyConfig(initial_capital=D(1_000_000),tick_size=D(".01"),
              commission_percent=D(".1"),slippage_ticks=3,process_orders_on_close=True))
    differences=[]
    for i, (bar, observed) in enumerate(zip(data,rows)):
        px=lambda v:D(str(v))
        o,h,l,c=map(px,(bar.open,bar.high,bar.low,bar.close))
        b.on_bar_open(i,o,high=h,low=l,close=c)
        b.mark_close(i,c)
        if i in (0,4,8):
            direction="short" if i==4 else "long"
            name={0:"close-buy",4:"close-sell",8:"must-cancel"}[i]
            b.entry(name,direction,1,limit=c+(D("-.20") if i==4 else D(".20")))
            if i==8: b.cancel(name)
        if i in (2,6):
            b.close("close-buy" if i==2 else "close-sell")
        snap=b.snapshot(0,0)
        p=snap.position
        t=snap.new_closed[-1] if snap.closed_count else None
        want=(c,p.quantity_signed if p else D(0),D(p.entry_bar) if p else None,
              p.entry_price if p else None,D(snap.closed_count),t.exit_price if t else None,
              t.entry_fee+t.exit_fee if t else None)
        for j,(a,z) in enumerate(zip(observed,want)):
            if a!=z:
                differences.append(dict(lane=i,column=j,native=str(a),local=str(z)))
        b.on_bar_close(i,c)
    return dict(symbol=BTC,timeframe="5",compared_rows=WINDOW,compared_fields=WINDOW*7,
                matched_count=WINDOW*7-len(differences),differences=differences,
                fills=len(b.fills),closed=len(b.closed_trades),
                passes=not differences and len(b.fills)==4 and len(b.closed_trades)==2,
                native_sha256=hashlib.sha256(native).hexdigest(),market_sha256=MARKET_SHA,
                scope="native prior-to-fill evaluation state; both-side marketable limit at close, later market exits and cancellation only")


if __name__=="__main__":
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("market",type=Path)
    p.add_argument("native",type=Path)
    a=p.parse_args()
    r=run(a.market.read_bytes(),a.native.read_bytes())
    print(json.dumps(r,indent=2))
    raise SystemExit(not r["passes"])
