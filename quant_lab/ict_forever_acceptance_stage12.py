"""Permanent offline gate using archived private fixtures and explicit Replay routing."""
import argparse
from collections import Counter
import csv
import hashlib
import io
import json
from pathlib import Path
from time import perf_counter
from zipfile import ZipFile

from pine_feed_context import FeedAvailability, FeedIdentity, RequestContext
from pine_model_audit import OBSERVER_FILES, bars, log_rows, overrides, read
from pine_runtime import PineRuntime

SOURCE_SHA = "0b6994007d46d7c76bda86bd88efd715aad5afeef9a0ba2c77581958d4373e33"
REFERENCE_SHA = "fc326b9ca95f41b82f2019d4d3ca01c227183565bfbf4c0c167e557c6f99f5a9"


def assert_parity(reference, local, executed):
    if executed!=4608 or len(reference)!=576 or reference.keys()!=local.keys():
        raise ValueError("Forever acceptance requires 4,608 bars and exact 576-bar event grid")
    for key in sorted(reference):
        if reference[key]!=local[key]:
            raise ValueError(f"first differing Forever bar or ordered tuple: {key[0]}")
    features=Counter(e[0] for row in reference.values() for e in row)
    if features!={"FVG":17,"LIQUIDITY_SWEEP":140}:
        raise ValueError("unexpected archived native Forever event cardinalities")
    return {"executed":executed,"compared":576,"matched_events":157,
            "missing":0,"extra":0,"ordered_match":True,"native_features":dict(features)}


def run(baseline, supplement, *, graph_journal=False):
    p=Path(__file__).parent/"pine"/OBSERVER_FILES["Forever"]
    source=p.read_bytes()
    if hashlib.sha256(source).hexdigest()!=SOURCE_SHA:
        raise ValueError("pinned Forever observer changed")
    script=source.decode()
    with ZipFile(baseline) as ref,ZipFile(supplement) as extra:
        samples=bars(extra,"BTCUSDT_5m")
        peer=FeedIdentity("BINANCE:ETHUSDT",3600000)
        feeds={("BINANCE:BTCUSDT","5"):samples,
               ("BINANCE:BTCUSDT","60"):bars(ref,"BTCUSDT_1h"),
               (peer.symbol,"60"):bars(ref,"ETHUSDT_1h")}
        inputs=json.loads(read(ref,"Forever_Inputs_Observed.json"))
        expected=read(ref,"Forever_Model_Pine_Logs_Repeat.csv")
    if hashlib.sha256(expected).hexdigest()!=REFERENCE_SHA:
        raise ValueError("pinned Forever reference changed")
    ctx=RequestContext("replay","archived-forever-receipt","offline-chart",
        {peer:(FeedAvailability(samples[0].time,samples[-1].time_close,"unavailable"),)})
    runtime=PineRuntime(script,feeds=feeds,allow_future=True,chart_symbol="BINANCE:BTCUSDT",
        chart_timeframe="5", chart_standard=True, symbol_mintick=.01,symbol_pointvalue=1,
        exchange_timezone="UTC",inputs=overrides(script,inputs),statement_budget=50_000,
        object_mutation_journal=graph_journal)
    messages=[]
    start=perf_counter()
    for i,b in enumerate(samples):
        messages.extend(runtime.step(b,mode="replay",dataset_last=i==len(samples)-1,request_context=ctx).logs)
    got=log_rows(messages)
    reference=log_rows(r["Message"] for r in csv.DictReader(io.StringIO(expected.decode())))
    return {**assert_parity(reference,got,runtime.count),"elapsed_seconds":round(perf_counter()-start,3),
            "reference_sha256":REFERENCE_SHA,"source_sha256":SOURCE_SHA,
            "source_archives_sha256":[hashlib.sha256(f.read_bytes()).hexdigest() for f in (baseline,supplement)],
            "local_log_sha256":hashlib.sha256("\n".join(messages).encode()).hexdigest(),
            "scope":"pinned archived source and explicit single peer outage; unaffected default history"}


if __name__=="__main__":
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("baseline",type=Path)
    p.add_argument("supplement",type=Path)
    p.add_argument("--graph-journal",action="store_true")
    a=p.parse_args()
    print(json.dumps(run(a.baseline,a.supplement,graph_journal=a.graph_journal),indent=2))
