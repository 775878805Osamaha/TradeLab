"""Compare the native and local historical drawing snapshots, not hidden mutations."""
import argparse
from decimal import Decimal
from hashlib import sha256
import json
from pathlib import Path
from time import perf_counter

from ict_historical_stage13 import BTC, ORIGIN, START, END, STEP, MARKET_SHA, _messages, load_market
from pine_runtime import PineRuntime
from pine_stage12_native_sources import PINE, _change

DRAWING_SHA = "23a6767736fcd8e39936a341276cff9f89afcf6ac1f7ab6fb67263abab502e61"


def source():
    original=_change((PINE/"fractal_capture.pine").read_text(encoding="utf-8"),[
        ("openSourceFractal","Fractal Stage13 Drawing Snapshots"),
        ("input.string('Neutral', 'Bias'","input.string('Bullish', 'Bias'"),
        ("input.bool(false, 'Enable Projections?'","input.bool(true, 'Enable Projections?'"),
    ])
    return original+(PINE/"conformance/fractal_drawing_observer_stage13.pine").read_text(encoding="utf-8")


def rows(messages):
    out={}
    for line in messages:
        fields=line.split("|")
        if len(fields)!=10 or fields[:4]!=["DRAW13",BTC,"5",str(ORIGIN)]:
            raise ValueError("invalid drawing origin/metadata")
        t,w=map(int,fields[4:6])
        if t in out or w!=t+STEP:
            raise ValueError("duplicate or invalid candle clock")
        counts=tuple(map(int,fields[6].split(",")))
        objects=[]
        for i, group in enumerate(fields[7:]):
            row=[]
            for item in group.split(";"):
                if not item: continue
                parts=item.split(",")
                if len(parts)!=(3 if i==2 else 4):
                    raise ValueError("truncated drawing tuple")
                xy=tuple(Decimal(x) for x in (parts[:2] if i==2 else parts))
                if any(not p.is_finite() for p in xy):
                    raise ValueError("invalid drawing coordinate")
                row.append(xy+(parts[2],) if i==2 else xy)
            objects.append(tuple(row))
        if counts!=tuple(map(len,objects)):
            raise ValueError("declared drawing count mismatch")
        out[t]=tuple(objects)
    if list(out)!=list(range(START,END,STEP)):
        raise ValueError("drawing window is not the full ordered capture")
    return out


def run(market,raw):
    if sha256(market).hexdigest()!=MARKET_SHA:
        raise ValueError("market fixture pin mismatch")
    if sha256(raw).hexdigest()!=DRAWING_SHA:
        raise ValueError("drawing fixture pin mismatch")
    ref=rows(_messages(raw))
    s=source()
    feeds=load_market(market)
    runtime=PineRuntime(s,feeds=feeds,allow_future=True,chart_symbol=BTC,chart_timeframe="5",
                        chart_standard=True,exchange_timezone="Etc/UTC")
    logs=[]
    started=perf_counter()
    for bar in feeds[(BTC,"5")]:
        logs.extend(runtime.step(bar,dataset_last=False).logs)
    got=rows(logs)
    equal=[sum(ref[t][i]==got[t][i] for t in ref) for i in range(3)]
    counts_equal=[sum(len(ref[t][i])==len(got[t][i]) for t in ref) for i in range(3)]
    first=next((t for t in ref if ref[t]!=got[t]),None)
    return {
        "aligned_bars":len(ref),"passed":first is None,"exact_kind_snapshots":dict(zip(("line","box","label"),equal)),
        "exact_kind_counts":dict(zip(("line","box","label"),counts_equal)),
        "all_kinds_exact_bars":sum(ref[t]==got[t] for t in ref),
        "native_objects":{name:sum(len(ref[t][i]) for t in ref) for i,name in enumerate(("line","box","label"))},
        "native_snapshot_sha256":sha256(raw).hexdigest(),"observer_sha256":sha256(s.encode()).hexdigest(),
        "first_differing_bar":None if first is None else {"open_ms":first,"reference":ref[first],"local":got[first]},
        "elapsed_seconds":round(perf_counter()-started,3),
        "scope":"ordered per-kind visible objects and coordinates/text; no intrabar or style claim"
    }


if __name__=="__main__":
    cli=argparse.ArgumentParser(description=__doc__)
    cli.add_argument("market",type=Path)
    cli.add_argument("drawings",type=Path)
    a=cli.parse_args()
    result=run(a.market.read_bytes(),a.drawings.read_bytes())
    print(json.dumps(result,indent=2,default=str))
    raise SystemExit(not result["passed"])
