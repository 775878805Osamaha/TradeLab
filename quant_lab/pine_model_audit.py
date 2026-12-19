"""Run checked-in observer scripts against user-supplied private evidence ZIPs.

No dataset is bundled, uploaded, or written. Lookahead is enabled for parity
diagnostics only; neither outputs nor timing authorize investment research.
"""
import argparse
import csv
from collections import Counter
from datetime import datetime, timezone
from decimal import Decimal
import hashlib
import io
import json
from pathlib import Path
import time
import zipfile

from pine_runtime import Bar, PineRuntime


EXPECTED_BARS={"BTCUSDT_5m":4608,"BTCUSDT_1h":384,"ETHUSDT_1h":384}
OBSERVER_FILES={"Forever":"forever_model_capture.pine","Fractal":"fractal_capture_pine_logs.pine"}
OBSERVED_NAMES={"Fractal":"Fractal","Bias":"Bias","History":"History","Manual Pair 1":"Manual Pair 1",
                "OB Projections":"OB Projections","Auto Detect SMT Pair":"Auto SMT","2nd SMT Pair":"Second SMT",
                "OB Invalidation":"OB Invalidation","Inverse?":"Inverse","Timeframe Alignment":"Timeframe Alignment",
                "Early CISD":"Early CISD","Enable Projections?":"Projections"}


def read(archive,name):
    file=archive.getinfo(name)
    if file.file_size>5*1024*1024:
        raise ValueError("private fixture member exceeds size limit")
    return archive.read(file)


def bars(archive,name):
    def stamp(s):
        return int(datetime.fromisoformat(s).timestamp()*1000)
    items=csv.DictReader(io.StringIO(read(archive,f"TradingView_{name}_OHLCV.csv").decode()))
    rows=[Bar(stamp(x["open_utc"]),stamp(x.get("close_utc",x.get("close_utc_exclusive"))),
              *(float(x[k]) for k in ("open","high","low","close","volume"))) for x in items]
    if len(rows)!=EXPECTED_BARS[name] or any(a.time_close!=b.time for a,b in zip(rows,rows[1:])):
        raise ValueError("incomplete tested archive grid")
    return rows


def overrides(source,observed,project=False):
    taken={}
    for index,line in enumerate(source.splitlines(),1):
        if "input." not in line:
            continue
        slot=f"{index}:{line.index('input.')+1}"
        if "Write historical Pine Logs" in line and "input.bool(" in line:
            taken[slot]=True
        for title,key in OBSERVED_NAMES.items():
            if key not in observed or not any(q+title+q in line for q in ("'",'"')):
                continue
            if title in {"Timeframe Alignment","Bias"} and "input.bool" in line:
                continue
            if title=="Early CISD" and "input.bool" not in line:
                continue
            taken[slot]=True if project and key=="Projections" else observed[key]
    return taken


def log_rows(messages):
    result={}
    for msg in messages:
        if not msg.startswith(("OMXICT1|","OMXICTX1|")):
            continue
        a=msg.split("|")
        if len(a)!=(9 if a[0]=="OMXICTX1" else 7):
            raise ValueError("bad observer receipt schema")
        k=(int(a[4]),a[0])
        if k in result or int(a[5])-k[0]!=300000:
            raise ValueError("duplicate or invalid observer candle")
        if a[0]=="OMXICTX1" and a[7]!="0":
            raise ValueError("observer reported incomplete capture")
        result[k]=[(p[0],p[1],int(p[2]),Decimal(p[3]),Decimal(p[4]))
                   for word in a[-1].split(";") if word for p in [word.split(",")]]
    return result


def compare(ref,local):
    both=ref.keys()&local.keys()
    differences=sorted(k for k in both if Counter(ref[k])!=Counter(local[k]))
    order_only=sum(Counter(ref[k])==Counter(local[k]) and ref[k]!=local[k] for k in both)
    first=None
    if differences:
        key=differences[0]
        first={"bar_open_utc":datetime.fromtimestamp(key[0]/1000,timezone.utc).isoformat(),"channel":key[1],
               "reference_only_types":sorted(item[0] for item in (Counter(ref[key])-Counter(local[key])).elements()),
               "local_only_types":sorted(item[0] for item in (Counter(local[key])-Counter(ref[key])).elements())}
    return {"reference_rows":len(ref),"local_rows":len(local),"shared_rows":len(both),
            "reference_candles":len({t for t,_ in ref}),"local_candles":len({t for t,_ in local}),
            "different_candles":len({t for t,_ in differences}),"different_rows":len(differences),"order_only_rows":order_only,
            "exact_matching_events":sum(sum((Counter(ref[k])&Counter(local[k])).values()) for k in both),
            "reference_event_counts":dict(Counter(e[0] for v in ref.values() for e in v)),
            "local_event_counts":dict(Counter(e[0] for v in local.values() for e in v)),"first_difference":first}


def run(baseline,supplement,model,projection=False,budget=10000):
    if projection and model!="Fractal":
        raise ValueError("projection receipt only exists for Fractal")
    p=Path(__file__).parent/"pine"/OBSERVER_FILES[model]
    raw=p.read_bytes()
    source=raw.decode()
    with zipfile.ZipFile(baseline) as archive,zipfile.ZipFile(supplement) as extra:
        btc5=bars(extra,"BTCUSDT_5m")
        feeds={("BINANCE:BTCUSDT","5"):btc5,
               ("BINANCE:BTCUSDT","60"):bars(archive,"BTCUSDT_1h"),
               ("BINANCE:ETHUSDT","60"):bars(archive,"ETHUSDT_1h")}
        observed=json.loads(read(archive,f"{model}_Inputs_Observed.json"))
        reference=(read(extra,"Fractal_Model_Pine_Logs_Projections.csv") if projection
                   else read(archive,f"{model}_Model_Pine_Logs_Repeat.csv"))
    engine=PineRuntime(source,feeds=feeds,allow_future=True,chart_symbol="BINANCE:BTCUSDT",
                       chart_timeframe="5",chart_standard=True,symbol_mintick=.01,
                       symbol_pointvalue=1,exchange_timezone="UTC",inputs=overrides(source,observed,projection),
                       statement_budget=budget)
    started=time.perf_counter()
    logs=[]
    n=0
    error=None
    for i,bar in enumerate(btc5):
        try:
            result=engine.step(bar,mode="replay",dataset_last=i==len(btc5)-1)
        except (ValueError,TypeError,KeyError) as exc:
            error=str(exc)
            break
        logs.extend(result.logs)
        n+=1
    expected=[r["Message"] for r in csv.DictReader(io.StringIO(reference.decode()))]
    return {"model":model,"projections":projection,"committed_bars":n,"runtime_error":error,
            "observer_sha256":hashlib.sha256(raw).hexdigest(),"reference_sha256":hashlib.sha256(reference).hexdigest(),
            "statement_budget":budget,"elapsed_seconds":round(time.perf_counter()-started,3),"historical_lookahead_for_diagnostics":True,
            **compare(log_rows(expected),log_rows(logs))}


def main():
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("baseline",type=Path)
    p.add_argument("supplement",type=Path)
    p.add_argument("model",choices=OBSERVER_FILES)
    p.add_argument("--projections",action="store_true")
    p.add_argument("--statement-budget",type=int,default=10000)
    args=p.parse_args()
    result=run(args.baseline,args.supplement,args.model,args.projections,args.statement_budget)
    print(json.dumps(result,indent=2))
    if result["runtime_error"] or result["shared_rows"]!=result["reference_rows"] or result["local_rows"]!=result["reference_rows"] or result["different_rows"] or result["order_only_rows"]:
        raise SystemExit(1)


if __name__=="__main__":
    main()
