"""Read-only Backtesting.py vs Pine broker acceptance cells; no strategy inference."""
from __future__ import annotations

import argparse
from dataclasses import dataclass
from decimal import Decimal as D
from hashlib import sha256
from importlib.metadata import version
from io import BytesIO
import csv
import json
from pathlib import Path
from time import perf_counter
import zipfile

from pine_strategy import PineBroker, StrategyConfig

RATE = D(".001")
SIZE = 1
TICK = D(".01")
JAN25_SHA256 = "e7f2aaa5396a8062a57ab29ce9fab2d76b2c84ec58815d4ab7b3fe16f78c7118"

@dataclass(frozen=True)
class Candle:
    time: int
    opening: D
    high: D
    low: D
    close: D
    volume: D = D(1)

    def __post_init__(self):
        px = (self.opening, self.high, self.low, self.close)
        if (type(self.time) is not int or self.time < 0 or
                any(not p.is_finite() or p <= 0 or p % TICK for p in px) or
                self.high < max(self.opening, self.close, self.low) or
                self.low > min(self.opening, self.close) or
                not self.volume.is_finite() or self.volume < 0):
            raise ValueError("invalid candle")


def synthetic(side):
    points = [(100, 102, 98, 100)] * 3
    points += [(90, 93, 89, 92)] if side == "long" else [(110, 111, 109, 110)]
    points += [(100, 102, 98, 100)] * 4
    return tuple(Candle(i * 3_600_000, *map(D, row)) for i,row in enumerate(points))


def public_binance(path, checksum):
    """First 48 contiguous bars of a specifically named public archive."""
    path = Path(path)
    name = "BTCUSDT-1h-2025-01.csv"
    expected = Path(checksum).read_text().split()
    raw = path.read_bytes()
    if (path.name != name[:-4] + ".zip" or len(expected) != 2 or
            expected[1] != path.name or expected[0] != JAN25_SHA256 or
            sha256(raw).hexdigest() != JAN25_SHA256):
        raise ValueError("Binance archive checksum/name mismatch")
    with zipfile.ZipFile(BytesIO(raw)) as z:
        if z.namelist() != [name] or z.getinfo(name).file_size > 2_000_000:
            raise ValueError("unexpected zipped archive shape")
        rows = tuple(csv.reader(z.read(name).decode("ascii").splitlines()))[:48]
    bars = tuple(Candle(int(row[0])//1000,*map(D, row[1:6])) for row in rows)
    if len(bars) != 48 or any(b.time-a.time != 3_600_000 for a,b in zip(bars,bars[1:])):
        raise ValueError("incomplete hourly development slice")
    return bars, expected[0]


def params(side, with_stop):
    if side not in {"long", "short"}:
        raise ValueError("expected long/short")
    return (D(95) if side == "long" else D(105)) if with_stop else None


def pine(bars, side, with_stop, *, on_close, trace=None):
    stop = params(side, with_stop)
    e = PineBroker(StrategyConfig(initial_capital=D(1_000_000), default_qty=D(SIZE),
                                 tick_size=TICK, commission_percent=RATE*100,
                                 process_orders_on_close=on_close))
    for i, b in enumerate(bars):
        e.on_bar_open(i,b.opening,high=b.high,low=b.low,close=b.close)
        e.mark_close(i,b.close)
        if i == 1:
            e.entry("entry", side)
            if stop is not None:
                e.exit("protective", "entry", stop=stop)
        if i == len(bars)-3 and not with_stop:
            e.close("entry")
        e.on_bar_close(i,b.close)
        if trace is not None:
            trace.append((e.equity, tuple(e.fills)))
    return [dict(entry=x.entry_bar, exit=x.exit_bar, quantity=x.quantity, side=x.direction,
                 entry_px=x.entry_price, exit_px=x.exit_price, fees=x.entry_fee+x.exit_fee,
                 net=x.net_profit) for x in e.closed_trades]


def backtesting(bars, side, with_stop, *, on_close):
    if version("backtesting") != "0.6.6":
        raise RuntimeError("comparison pinned to Backtesting.py 0.6.6")
    import pandas as pd
    from backtesting import Backtest, Strategy

    class Probe(Strategy):
        def init(self):
            pass

        def next(self):
            i=len(self.data)-1
            if i == 1:
                submit=self.buy if side == "long" else self.sell
                submit(size=SIZE, sl=float(stop) if stop is not None else None)
            if i == len(bars)-3 and not with_stop:
                self.position.close()

    stop=params(side,with_stop)
    frame=pd.DataFrame([(float(b.opening),float(b.high),float(b.low),float(b.close),
                         float(b.volume)) for b in bars], columns=["Open","High","Low","Close","Volume"],
                       index=pd.to_datetime([b.time for b in bars],unit="ms",utc=True))
    stats=Backtest(frame,Probe,cash=1_000_000,commission=float(RATE),trade_on_close=on_close,
                   finalize_trades=False).run()
    return [dict(entry=int(x.EntryBar),exit=int(x.ExitBar),quantity=D(abs(int(x.Size))),
                 side="long" if x.Size>0 else "short",entry_px=D(str(x.EntryPrice)),
                 exit_px=D(str(x.ExitPrice)),fees=D(str(x.Commission)),net=D(str(x.PnL)))
            for x in stats["_trades"].itertuples(index=False)]


def compare(a, b, times=None):
    if len(a)!=len(b):
        return {"count":[len(a),len(b)]}
    diffs={}
    for i,(x,y) in enumerate(zip(a,b),1):
        if x.keys()!=y.keys():
            raise ValueError("ledger field mismatch")
        for key in x:
            if key in {"net","fees"}:
                same=abs(D(x[key])-D(y[key]))<=D(".00000001")
            else:
                same=x[key]==y[key]
            if not same:
                diffs[f"{i}.{key}"]=[x[key],y[key]]
                if key in {"entry","exit"} and times is not None:
                    diffs[f"{i}.{key}_time_ms"]=[times[x[key]],times[y[key]]]
    return diffs


def run(archive=None, checksum=None):
    if bool(archive)!=bool(checksum):
        raise ValueError("provide both public archive and checksum, or neither")
    cases=[(f"synthetic_{side}_{case}", synthetic(side), side, case=="gap", case=="close")
           for side in ("long","short") for case in ("market","close","gap")]
    identity={"scope":"synthetic execution mechanics; not performance or broker equivalence"}
    if archive:
        sample, digest=public_binance(archive,checksum)
        cases += [(f"public_binance_{side}_{mode}", sample, side, False, mode=="close")
                  for side in ("long","short") for mode in ("next_open","close")]
        identity.update(public_archive_sha256=digest,public_first_bar_ms=sample[0].time,
                        public_last_bar_ms=sample[-1].time,public_bars=len(sample))
    start=perf_counter()
    outcomes=[]
    for label,bars,side,stop,on_close in cases:
        a,b=pine(bars,side,stop,on_close=on_close),backtesting(bars,side,stop,on_close=on_close)
        if len(a)!=1 or len(b)!=1:
            raise RuntimeError(f"expected one closed trade per engine: {label}")
        outcomes.append(dict(case=label,pine=a,backtesting=b,
                             differences=compare(a,b,[x.time for x in bars])))
    return identity | {"paired_cases":len(outcomes),"cases":outcomes,
                       "seconds_including_imports":perf_counter()-start,
                       "paper_or_live_activation":False}


def main():
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("--archive")
    p.add_argument("--checksum")
    a=p.parse_args()
    # Guard Python-level networking. Run in a network namespace when executing
    # external engine extensions; that OS boundary also covers native code.
    import sys
    def deny(event, args):
        if event in {"socket.connect","socket.getaddrinfo","socket.sendto"}:
            raise RuntimeError("network prohibited in the offline probe")
    sys.addaudithook(deny)
    print(json.dumps(run(a.archive,a.checksum),default=str,indent=2,sort_keys=True))


if __name__=="__main__":
    main()
