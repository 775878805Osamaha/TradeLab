"""Local synthetic throughput probe, not a market backtest or TradingView parity test."""
import argparse
import json
import time
import tracemalloc

from pine_runtime import Bar, PineRuntime

SAMPLE = """//@version=6
indicator("Synthetic performance probe")
type State
    int bars
    array<float> values
var state = State.new(0, array.new<float>())
state.bars += 1
state.values.push(close)
if state.values.size() > 16
    state.values.shift()
float smoothing = ta.ema(close, 14)
plot(smoothing)
plot(state.bars)
"""


def bar(i):
    close = 100 + i % 7
    return Bar(i * 60_000, (i + 1) * 60_000, 100, 106, 98, close, 12)


def closed(n, mode, memory=False):
    if memory:
        tracemalloc.start()
    before = time.perf_counter()
    engine = PineRuntime(SAMPLE)
    parsed = time.perf_counter()
    for i in range(n):
        output = engine.step(bar(i), mode=mode)
    elapsed = time.perf_counter() - parsed
    assert output.plots[1][1] == n
    stats = dict(mode=mode, bars=n, seconds=elapsed, bars_per_second=n/elapsed,
                 compile_ms=(parsed-before)*1000)
    if memory:
        _, peak = tracemalloc.get_traced_memory()
        tracemalloc.stop()
        stats["traced_python_peak_bytes"] = peak
    return stats


def live(n):
    engine = PineRuntime(SAMPLE)
    updates = 3
    before = time.perf_counter()
    for i in range(n):
        for update in range(updates):
            output = engine.step(bar(i), mode="realtime", confirmed=update==updates-1)
    elapsed = time.perf_counter()-before
    assert output.plots[1][1] == n
    return dict(mode="realtime", bars=n, updates=n*updates, seconds=elapsed,
                updates_per_second=n*updates/elapsed)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--bars", type=int, nargs="+", default=[5000,50000,100000])
    args=parser.parse_args()
    if any(not 1 <= n <= 100000 for n in args.bars):
        parser.error("expected bar count in [1, 100000]")
    for n in args.bars:
        print(json.dumps(closed(n,"historical")),flush=True)
    print(json.dumps(closed(max(args.bars),"replay")),flush=True)
    print(json.dumps(live(min(args.bars))),flush=True)
    print(json.dumps(closed(min(args.bars),"historical",memory=True)),flush=True)


if __name__ == "__main__":
    main()
