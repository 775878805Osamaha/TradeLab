"""Differential comparison of full-prefix vs checkpointed Replay on Linux.

Synthetic inputs only so this can be reproduced without private evidence.
Alternate full and incremental runs in separate processes for RSS comparability.
"""
import argparse
import hashlib
import json
from math import ceil
import resource
from statistics import median
import time

from pine_replay_session import PineReplaySession, ReplayScript
from pine_runtime import Bar, PineRuntime

from .contract import encode, to_wire


SOURCE = """
//@version=6
indicator("Stage 15 synthetic Replay bounds")
plot(ta.ema(close, 14), "ema")
plot(ta.rsi(close, 14), "rsi")
plot(ta.sma(close, 16), "sma")
""".lstrip()
MIN = 60_000


def percentile(values, p):
    return sorted(values)[ceil(len(values) * p) - 1]


def measure(size, count, implementation):
    bars = tuple(Bar(i*MIN, (i+1)*MIN, x, x+1, x-1, x, 1.0)
                 for i in range(size) for x in (100+(i*7)%29,))
    actions = list(range(size-64, size-64+count))
    actions.extend((size-96, size-95, size-32, size-300, size-299, size))
    session = None
    start = time.perf_counter_ns()
    if implementation == "incremental":
        session = PineReplaySession(bars, [ReplayScript("ema-rsi", SOURCE)], symbol="TEST:ONE", timeframe="1")
        session.seek(actions[0]-1)
    warm_ns = time.perf_counter_ns()-start
    latencies, steps, lines = [], 0, hashlib.sha256()
    for target in actions:
        t = time.perf_counter_ns()
        if session:
            frame = session.seek(target)
            out = frame.scripts[0][1]
            steps += frame.processed_bars
        else:
            engine = PineRuntime(SOURCE, chart_symbol="TEST:ONE", chart_timeframe="1")
            for i in range(target):
                out = engine.step(bars[i],mode="replay",dataset_last=i+1==len(bars))
            steps += target
        latencies.append(time.perf_counter_ns()-t)
        lines.update(encode(to_wire(out))+b"\n")
    return {"implementation":implementation, "size":size, "actions":len(actions),
            "warmup_ns":warm_ns, "processed_bars_per_actions":steps,
            "wall_ms":(time.perf_counter_ns()-start)/1e6, "median_ms":median(latencies)/1e6,
            "p95_ms":percentile(latencies,.95)/1e6, "p99_ms":percentile(latencies,.99)/1e6,
            "peak_rss_kib":resource.getrusage(resource.RUSAGE_SELF).ru_maxrss,
            "sha256":lines.hexdigest()}


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("implementation", choices=("full","incremental"))
    parser.add_argument("--bars",type=int,default=1500)
    parser.add_argument("--forward-actions",type=int,default=24)
    args = parser.parse_args()
    if not 512<=args.bars<=100000 or not 1<=args.forward_actions<=40:
        parser.error("bounded benchmark requires 512..100000 bars and 1..40 forward actions")
    print(json.dumps(measure(args.bars,args.forward_actions,args.implementation),sort_keys=True))
