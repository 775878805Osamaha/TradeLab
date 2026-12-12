"""Scoped BTC/ETH Bearish projection comparison against private native logs."""
import argparse
from collections import Counter
import csv
import hashlib
import io
import json
from pathlib import Path
from zipfile import ZipFile

from pine_model_audit import bars, log_rows, compare
from pine_runtime import Bar, PineRuntime

START = 1764547200000
END = START + 8 * 3600000
PINE_FILE = Path(__file__).parent/"pine"/"fractal_capture_pine_logs.pine"


def observed(data, asset):
    msgs = [row["Message"] for row in csv.DictReader(io.StringIO(data.decode("utf-8-sig")))]
    for msg in msgs:
        x = msg.split("|")
        if x[:4] != [x[0], "fractal", asset, "5m"]:
            raise ValueError("wrong native model, asset or chart timeframe")
    rows = log_rows(msgs)
    keys = {(t,c) for t in range(START,END,300000) for c in ("OMXICT1","OMXICTX1")}
    if rows.keys() != keys:
        raise ValueError("reference is not the complete two-channel 96-bar window")
    origins = {int(m.split("|")[6]) for m in msgs if m.startswith("OMXICTX1|")}
    if len(origins) != 1:
        raise ValueError("inconsistent first-loaded origin")
    return rows, origins.pop()


def tool(asset, native, supplement, baseline, eth5):
    raw=PINE_FILE.read_bytes()
    source=raw.decode().replace('input.bool(false, "Write historical Pine Logs"', 'input.bool(true, "Write historical Pine Logs"').replace(
        '03 Dec 2025 00:00 +0000','01 Dec 2025 08:00 +0000').replace(
        "input.string('Neutral', 'Bias'","input.string('Bearish', 'Bias'").replace(
        "input.bool(false, 'Enable Projections?'","input.bool(true, 'Enable Projections?'")
    if source==raw.decode():
        raise ValueError("could not bind native diagnostic inputs")
    with ZipFile(supplement) as extra, ZipFile(baseline) as ref:
        hourly=bars(ref, asset[8:]+ "_1h")
        if asset=="BINANCE:BTCUSDT":
            five=bars(extra,"BTCUSDT_5m")
        else:
            with eth5.open() as f:
                # The validated ETH feed stores OHLC only. Fractal does not use
                # volume; use a placeholder for the engine's required row type.
                five=[Bar(int(x[0]),int(x[0])+300000,*map(float,x[1:5]),0) for x in csv.reader(f)]
    if len(five)!=4608 or any(a.time_close!=b.time for a,b in zip(five,five[1:])):
        raise ValueError("incomplete local OHLC fixture")
    ref, origin=observed(native.read_bytes(),asset)
    eng=PineRuntime(source,chart_symbol=asset,chart_timeframe="5",chart_standard=True,allow_future=True,
                    exchange_timezone="UTC",feeds={(asset,"60"):hourly,(asset,"5"):five})
    msgs=[]
    for candle in five:
        if candle.time>=END:
            break
        msgs.extend(eng.step(candle,mode="historical",dataset_last=candle.time_close==END).logs)
    local=log_rows(msgs)
    return {"native_source_sha256":hashlib.sha256(source.encode()).hexdigest(),
            "native_export_sha256":hashlib.sha256(native.read_bytes()).hexdigest(),
            "symbol":asset,"native_origin_ms":origin,"local_origin_ms":five[0].time,
            "strict_origin_identical":origin==five[0].time,
            "native_features":dict(Counter(e[0] for row in ref.values() for e in row)),
            "comparison":compare(ref,local)}


if __name__=="__main__":
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("asset",choices=("BINANCE:BTCUSDT","BINANCE:ETHUSDT"))
    for name in ("native","supplement","baseline","eth5"):
        p.add_argument(name,type=Path)
    a=p.parse_args()
    print(json.dumps(tool(a.asset,a.native,a.supplement,a.baseline,a.eth5),indent=2))
