"""Reproducible cold ABBA: typed statement batches vs the Stage48 native expression VM."""
import argparse
from contextlib import nullcontext
from hashlib import sha256
import json
from pathlib import Path
import statistics
from tempfile import TemporaryDirectory
from time import perf_counter, process_time

from pine_replay_checkpoint_codec import encode_graph
from pine_replay_session import PineReplaySession, ReplayScript
from pine_replay_tail_profile import TailProbe
from pine_runtime import Bar
from pine_scalar_experiment import native_scalar_experiment
from termux_native_tape import _compile

COMMON = """
ema = ta.ema(close, 12)
rsi = ta.rsi(close, 17)
signal = ta.crossover(close, ema)
if signal and bar_index % 13 == 0
    strategy.entry("long", strategy.long, qty=1)
if close < ema and bar_index % 7 == 0
    strategy.close("long")
plot(ema)
plot(rsi)
"""
WORKLOAD = """
float spread = ((high-low)*0.8 + (close-open)*0.21 - (high-close)*0.6)*0.53
float pressure = (((close-low)+(close-open)*-0.4 + (high-open)*0.2) * volume) - spread
int signed = (bar_index % 113) * 7 - (bar_index % 23) * 91 + 19
float rangeBlend = ((high - open) * 2.5 + (close - low) * 0.5 + spread * 2.1) + pressure * 0.1
float oscillator = ((rsi - 50) * 0.1 + (close - ema) * 2.5 + spread - signed * 0.01)*0.5
float muted = (rangeBlend + oscillator * 4) - pressure*0.02
float basis = (high + low + close) * 0.33333 + muted*0.01
float delta = (basis - close)*0.75 + (close - ema)*2.7
plot(spread)
plot(pressure)
plot(signed)
plot(rangeBlend)
plot(oscillator)
plot(delta)
"""
HEADER = '//@version={version}\nstrategy("Synthetic OHLC transforms", process_orders_on_close=true)\n'


def run(bars, source, module, use_native, instrument):
    with native_scalar_experiment(module, use_batches=use_native) as counters:
        probe = TailProbe()
        with probe.install(cold=True) if instrument else nullcontext():
            start, cpu = perf_counter(), process_time()
            with probe.measure() if instrument else nullcontext() as phases:
                session = PineReplaySession(bars, (ReplayScript("ARITH", source),), symbol="SYNTH",
                                            timeframe="1", max_checkpoints=0)
                frame = session.seek(len(bars))
            wall, cpu = perf_counter() - start, process_time() - cpu
    vm = session._engine[0][1]
    canon = encode_graph((frame.scripts, vm.broker, vm.ta))
    raw = json.dumps(canon, ensure_ascii=True, separators=(",", ":"), sort_keys=True)
    return {"wall_seconds": wall, "cpu_seconds": cpu, "sha256": sha256(raw.encode()).hexdigest(),
            "processed_bars": frame.processed_bars, "fills": len(vm.broker.fills),
            "native_scope": counters,
            **({"phases": phases["phases"]} if instrument else {})}


def main():
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument("--control", action="store_true", help="EMA/RSI/cross only; no compiled blocks")
    cli.add_argument("--profile", action="store_true", help="separate instrumented timing")
    cli.add_argument("--version", type=int, choices=(5, 6), default=6)
    cli.add_argument("--rows", type=int, default=6000)
    cli.add_argument("--pairs", type=int, default=2)
    a = cli.parse_args()
    bars = tuple(Bar(i * 60_000, (i + 1) * 60_000, 100., 114. + i % 3, 91. - i % 5,
                     100 + ((i * 11 + i // 20) % 21 - 10) / 2, float(15 + i % 111))
                 for i in range(a.rows))
    source = HEADER.format(version=a.version) + COMMON + ("" if a.control else WORKLOAD)
    results = []
    with TemporaryDirectory() as tmp:
        module = _compile(Path(__file__).with_name("native_pine_scalar.c"), Path(tmp),
                          host_smoke=True, module_name="_tl_pine_scalar")
        for variant in "ABBA" * a.pairs:
            trial = run(bars, source, module, variant == "B", a.profile)
            assert trial["processed_bars"] == a.rows
            assert not results or trial["sha256"] == results[0]["sha256"]
            if variant == "B":
                assert (trial["native_scope"]["native_batches"] == 0) is a.control
            results.append(dict(variant=variant, **trial))
            print(json.dumps(results[-1]), flush=True)
    print(json.dumps({
       "median_wall_seconds": {v: statistics.median(t["wall_seconds"] for t in results if t["variant"] == v)
                               for v in "AB"},
       "version": a.version, "control": a.control, "instrumented": a.profile}))


if __name__ == "__main__":
    main()
