"""ABBA cold synthetic benchmark; no data inputs, saved index or private paths.

From the repository root:
  PYTHONPATH=quant_lab python quant_lab/replay_lab/bench_stage45_broker_snapshot.py
  PYTHONPATH=quant_lab python quant_lab/replay_lab/bench_stage45_broker_snapshot.py --period 101
"""
import argparse
import hashlib
import json
from pathlib import Path
import statistics
import tempfile
from time import perf_counter, process_time

from pine_broker_snapshot_experiment import broker_snapshot_experiment
from pine_replay_checkpoint_codec import encode_graph
from pine_replay_session import PineReplaySession, ReplayScript
from pine_replay_tail_profile import TailProbe
from pine_runtime import Bar
from termux_native_tape import _compile

SCRIPT = """//@version=6
strategy("Stage45 synthetic broker", process_orders_on_close=true, commission_type=strategy.commission.percent, commission_value=0.25)
if bar_index % {period} == 0
    strategy.entry("L", strategy.long, qty=3)
if bar_index % {period} == {reversal}
    strategy.entry("S", strategy.short, qty=2)
plot(ta.sma(close, 20))
plot(strategy.position_size)
"""


def run(bars, source, reuse, native, *, profile, watched=False):
    def cold():
        session = PineReplaySession(bars, (ReplayScript("stage45", source),),
                                    symbol="SYNTH", timeframe="1", max_checkpoints=0)
        return session, session.seek(len(bars))

    counters = {}
    start, cpu = perf_counter(), process_time()
    with broker_snapshot_experiment(native, reuse_prefix=reuse, reuse_watched=watched,
                                    diagnostics=counters) as count:
        if profile:
            probe = TailProbe()
            with probe.install(cold=True), probe.measure() as phases:
                session, frame = cold()
        else:
            session, frame = cold()
    wall, cpu = perf_counter() - start, process_time() - cpu
    runtime = session._engine[0][1]
    value = encode_graph({"broker": runtime.broker, "output": frame.scripts, "cursor": frame.cursor})
    stable = json.dumps(value, ensure_ascii=True, separators=(",", ":"), sort_keys=True)
    result = dict(wall_seconds=wall, cpu_seconds=cpu,
                  exact_sha256=hashlib.sha256(stable.encode()).hexdigest(),
                  calls=count[0], rows=session.cursor, fills=len(runtime.broker.fills),
                  cache_coverage=counters,
                  closed=len(runtime.broker.closed_trades))
    if profile:
        result["instrumented_phases"] = phases["phases"]
    return result


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--rows", type=int, default=6000)
    parser.add_argument("--pairs", type=int, default=2)
    parser.add_argument("--period", type=int, default=19)
    parser.add_argument("--profile", action="store_true",
                        help="instrument phases; never mix with uninstrumented timing")
    parser.add_argument("--watched", action="store_true",
                        help="A = checked native prefix, B = CPython watched native prefix")
    args = parser.parse_args()
    if args.rows < 1 or args.pairs < 1 or args.period < 3:
        parser.error("positive rows and pairs; period must be at least three")
    source = SCRIPT.format(period=args.period, reversal=args.period // 2)
    bars = tuple(Bar(i * 60000, (i + 1) * 60000, 100, 110, 95, 100 + i % 8, 1)
                 for i in range(args.rows))
    with tempfile.TemporaryDirectory() as path:
        native = _compile(Path(__file__).with_name("native_broker_snapshot.c"),
                          Path(path), host_smoke=True, module_name="_tl_broker_snapshot")
        results = []
        if args.watched and not hasattr(native, "ledger_memo_watched"):
            raise RuntimeError("Watched benchmark requires GIL CPython 3.12+")
        for mode in "ABBA" * args.pairs:
            result = run(bars, source, args.watched or mode == "B", native,
                         profile=args.profile, watched=args.watched and mode == "B")
            assert result["rows"] == result["calls"] == args.rows, result
            assert not results or result["exact_sha256"] == results[0]["exact_sha256"], result
            results.append(dict(mode=mode, **result))
            print(json.dumps(results[-1]), flush=True)
        print(json.dumps({"instrumented": args.profile, "watched": args.watched, "median_wall_seconds": {
            mode: statistics.median(r["wall_seconds"] for r in results if r["mode"] == mode)
            for mode in "AB"}}))


if __name__ == "__main__":
    main()
