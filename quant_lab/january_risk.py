"""Offline, owner-authorized January development prefix only. No strategy run."""
import csv
import hashlib
import io
import json
from datetime import datetime, timezone, timedelta
from itertools import islice
from pathlib import Path
import resource
import sys
from time import perf_counter
from zipfile import ZipFile

from conditional_risk import evaluate_development
from market_data import MarketBar

PIN = "ed3cebe2573d1249a306c43a7a9fe0e895787698004e6f0a1e1e02b3461a64b3"


def development(archive):
    data = Path(archive).read_bytes()
    if hashlib.sha256(data).hexdigest() != PIN:
        raise ValueError("unapproved archive")
    bars = []
    with ZipFile(io.BytesIO(data)) as z, z.open("BTCUSDT-3m-2025-01.csv") as stream:
        for row in islice(csv.reader(io.TextIOWrapper(stream)), 11904):
            t = datetime(2025,1,1,tzinfo=timezone.utc)+timedelta(minutes=3*len(bars))
            if int(row[0]) != int(t.timestamp())*1000000 or int(row[6])-int(row[0]) != 179999999:
                raise ValueError("timestamp grid")
            bars.append(MarketBar(t,*map(float,row[1:6]),t+timedelta(minutes=3)))
    return bars


def matrix(bars):
    from closed_intelligence import confluence
    from market_data import Dataset
    datasets = []
    for frame,width in (("3m",1),("15m",5),("30m",10),("1h",20)):
        rows = []
        for i in range(0,len(bars)-width+1,width):
            chunk = bars[i:i+width]
            if any(b.time!=chunk[0].time+timedelta(minutes=j*3) or
                   b.close_time-b.time!=timedelta(minutes=3) for j,b in enumerate(chunk)):
                raise ValueError("gap in source")
            if int(chunk[0].time.timestamp())%(180*width):
                raise ValueError("unaligned bucket")
            rows.append(MarketBar(chunk[0].time,chunk[0].open,max(b.high for b in chunk),
                min(b.low for b in chunk),chunk[-1].close,sum(b.volume for b in chunk),
                chunk[-1].close_time))
        datasets.append(Dataset(tuple(rows),dict(provider="binance",symbol="BTCUSDT",
            timeframe=frame,price_basis="spot",provenance=PIN)))
    return confluence(datasets,as_of=bars[-1].close_time)


if __name__ == "__main__":
    start = perf_counter()
    bars = development(sys.argv[1])
    report = evaluate_development(bars, planned_bars=14880, embargo=3)
    rows = report.pop("validation_posteriors", [])
    if rows:
        import numpy as np
        states = np.argmax(rows, axis=1)
        changes = np.zeros((3,3), dtype=int)
        np.add.at(changes,(states[:-1], states[1:]),1)
        report["validation"] = dict(filtered_counts=np.bincount(states,minlength=3).tolist(),
            observed_transitions=changes.tolist(), last_posterior=rows[-1],
            mean_max_posterior=float(np.max(rows,axis=1).mean()))
    print(json.dumps(dict(report, confluence=matrix(bars), archive_sha256=PIN, instrument="BINANCE:BTCUSDT spot 3m",
        through_exclusive=bars[-1].close_time.isoformat(), platform="Linux",
        seconds=perf_counter()-start, peak_kib=resource.getrusage(resource.RUSAGE_SELF).ru_maxrss),
        indent=2, allow_nan=False))
