"""Private Linux comparison of one existing market-on-close control."""
from decimal import Decimal as D
from hashlib import sha256
from importlib.metadata import version
import json
import resource
import sys
from time import perf_counter

from january_risk import development, PIN
from offline_engine_comparison import Candle, pine, RATE


def sample(archive):
    bars = development(archive)[:960]
    hourly = []
    for i in range(0,960,20):
        group = bars[i:i+20]
        hourly.append(Candle(int(group[0].time.timestamp()*1000),
            D(str(group[0].open)),D(str(max(b.high for b in group))),
            D(str(min(b.low for b in group))),D(str(group[-1].close)),
            sum(D(str(b.volume)) for b in group)))
    return hourly


def measure(engine, archive):
    bars = sample(archive)
    start = perf_counter()
    curve = None
    if engine == "pine_broker":
        trace = []
        pine(bars, "long", False, on_close=True, trace=trace)
        curve = [v for v,_ in trace]
        fills = [(f.filled_bar, "buy" if f.action=="entry" else "sell",
                  f.quantity,f.price,f.fee) for f in trace[-1][1]]
    elif engine == "nautilus":
        from offline_nautilus_ohlc import run
        report = run(bars)
        fills = [(f["i"],f["side"],f["qty"],f["px"],f["fee"]) for f in report["native_fills"]]
    elif engine == "vectorbt":
        if version("vectorbt") != "1.2.2":
            raise ValueError("wrong version")
        import vectorbt as vbt
        import numpy as np
        sizes = np.zeros(len(bars))
        sizes[1],sizes[-3] = 1,-1
        p = vbt.Portfolio.from_orders(np.array([float(b.close) for b in bars]),
            size=sizes, fees=float(RATE), init_cash=1000000, direction="longonly")
        fills = [(int(f["idx"]), "buy" if f["side"]==0 else "sell",
                  *[D(str(float(f[k]))) for k in ("size","price","fees")])
                 for f in p.orders.records_arr]
        curve = [D(str(float(v))) for v in p.value()]
    else:
        raise ValueError("unknown engine")
    cash,position,peak,dd = D(1000000),D(0),D(1000000),D(0)
    reconstructed = []
    for i,b in enumerate(bars):
        for idx,side,size,px,fee in fills:
            if idx == i:
                signed = size if side=="buy" else -size
                cash -= signed*px+fee
                position += signed
        value = cash+position*b.close
        reconstructed.append(value)
        peak = max(peak,value)
        dd = max(dd,1-value/peak)
    return dict(engine=engine, archive_sha256=PIN,
        bars_sha256=sha256(repr(bars).encode()).hexdigest(),
        signals=[1,len(bars)-3], start_ms=bars[0].time, fills=fills,
        cash=cash, position=position, reconstructed_net=reconstructed[-1]-1000000,
        reconstructed_drawdown=dd, reconstructed_equity=reconstructed, engine_equity=curve,
        elapsed_s_including_imports=perf_counter()-start,
        linux_process_peak_kib=resource.getrusage(resource.RUSAGE_SELF).ru_maxrss)


def first_difference(left,right):
    for k in ("archive_sha256","bars_sha256","signals","start_ms"):
        if left[k]!=right[k]:
            raise ValueError("incompatible control")
    # A late fee mismatch must not obscure an earlier mark divergence.
    def number(x):
        value = D(str(x))
        if not value.is_finite():
            raise ValueError("non-finite execution evidence")
        return value

    def differs(a,b):
        return abs(number(a)-number(b)) > D("1e-8")

    events = []
    for report in (left,right):
        previous = -1
        if not report["reconstructed_equity"]:
            raise ValueError("empty equity")
        for bar,side,size,price,fee in report["fills"]:
            if (type(bar) is not int or not 0 <= bar < len(report["reconstructed_equity"])
                    or bar < previous or side not in ("buy","sell")
                    or number(size) <= 0 or number(price) <= 0 or number(fee) < 0):
                raise ValueError("invalid execution history")
            previous = bar
        for key in ("reconstructed_equity","engine_equity"):
            if report[key] is not None:
                if len(report[key]) != len(report["reconstructed_equity"]):
                    raise ValueError("incomplete equity")
                for v in report[key]:
                    number(v)
    for i,(a,b) in enumerate(zip(left["fills"],right["fills"])):
        for j,name in enumerate(("bar","side","size","price","fee")):
            if (a[j] != b[j] if j < 2 else differs(a[j],b[j])):
                events.append(dict(bar=min(a[0],b[0]),fill=i,field=name,left=a[j],right=b[j]))
                break
    n,m = len(left["fills"]),len(right["fills"])
    if n != m:
        bar = (left if n > m else right)["fills"][min(n,m)][0]
        events.append(dict(bar=bar,field="fill_count",left=n,right=m))
    for key in ("reconstructed_equity","engine_equity"):
        if left[key] is None or right[key] is None:
            continue
        if len(left[key]) != len(right[key]):
            raise ValueError("incompatible curve lengths")
        for i,(a,b) in enumerate(zip(left[key],right[key])):
            if differs(a,b):
                events.append(dict(bar=i,field=key,left=a,right=b))
                break
    for key in ("cash","position","reconstructed_net","reconstructed_drawdown"):
        if key in left or key in right:
            if key not in left or key not in right:
                raise ValueError("incomplete settlement")
            if differs(left[key],right[key]):
                events.append(dict(bar=len(left["reconstructed_equity"])-1,
                                   field=key,left=left[key],right=right[key]))
    return min(events,key=lambda e:e["bar"],default=None)


def combine(paths):
    reports = []
    for path in paths:
        with open(path) as source:
            reports.append(json.load(source))
    if [r["engine"] for r in reports] != ["pine_broker","nautilus","vectorbt"]:
        raise ValueError("expected Pine, Nautilus, VectorBT")
    for r in reports:
        r['first_vs_pine']=first_difference(reports[0],r)
    strategy="48 hourly closes BTCUSDT Spot 2025-01-01 UTC, buy 1 at close index 1, sell 1 at close index 45, zero spread/slippage, 0.1% each side, 1000000 USDT, tick 0.01"
    return dict(control=strategy,strategy_sha256=sha256(strategy.encode()).hexdigest(),
     absolute_tolerance="1e-8",results=reports,excluded={"freqtrade":"next-open profile","native":"no independent trace for this cell"},
     limits="Fixed schedule, no independent signal discovery. Pine broker only. Nautilus curve reconstructed. Its measurement includes Pine cross-check. No stop, limit, funding or partial-fill claims.")


if __name__ == "__main__":
    result = combine(sys.argv[2:]) if sys.argv[1] == "combine" else measure(*sys.argv[1:])
    print(json.dumps(result, indent=2, default=str,allow_nan=False))
