"""ABBA cold synthetic Pine benchmark: only the TA evaluator dispatch differs."""
import argparse
import ast
from contextlib import nullcontext
from hashlib import sha256
import json
import statistics
from pathlib import Path
import subprocess
from time import perf_counter, process_time
from unittest.mock import patch

import pine_runtime
from pine_replay_checkpoint_codec import encode_graph
from pine_replay_session import PineReplaySession, ReplayScript
from pine_replay_tail_profile import TailProbe
from pine_runtime import Bar

HEAVY = """
f1 = ta.sma(close, 8)
f2 = ta.sma(close, 34)
f3 = ta.ema(close, 17)
f4 = ta.rsi(close, 13)
f5 = ta.atr(21)
f6 = ta.highest(high, 12)
f7 = ta.lowest(low, 31)
p = ta.crossover(f1, f3)
g = ta.barssince(p)
h = ta.valuewhen(p, close, 2)
f8 = math.sum(volume, 22)
if p
    strategy.entry("long", strategy.long, qty=1)
if not p and close < f3
    strategy.close("long")
plot(f2)
plot(f4)
plot(f5)
plot(f6)
plot(f7)
plot(g)
plot(h)
plot(f8)
"""
CONTROL = """
if bar_index % 100 == 0
    strategy.entry("long", strategy.long, qty=1)
if bar_index % 100 == 50
    strategy.close("long")
plot(close)
"""
HEADER = '//@version=6\nstrategy("Synthetic TA transaction", process_orders_on_close=true)\n'


def run(bars, source, implementation, instrument):
    with patch.object(pine_runtime.PineRuntime, "step", implementation):
        probe = TailProbe()
        with probe.install(cold=True) if instrument else nullcontext():
            start, cpu = perf_counter(), process_time()
            with probe.measure() if instrument else nullcontext() as phases:
                session = PineReplaySession(bars, (ReplayScript("TA", source),),
                                            symbol="SYNTH", timeframe="1", max_checkpoints=0)
                frame = session.seek(len(bars))
            wall, cpu = perf_counter() - start, process_time() - cpu
    vm = session._engine[0][1]
    canon = encode_graph((frame.scripts, vm.broker, vm.ta))
    raw = json.dumps(canon, ensure_ascii=True, separators=(",", ":"), sort_keys=True)
    return {"wall_seconds": wall, "cpu_seconds": cpu, "sha256": sha256(raw.encode()).hexdigest(),
            "processed_bars": frame.processed_bars, "fills": len(vm.broker.fills),
            "ta_callsites": len(vm.ta), **({"phases": phases["phases"]} if instrument else {})}


def baseline_step():
    repo = Path(__file__).resolve().parents[2]
    source = subprocess.check_output(
        ["git", "show", "6454467f23d56f1d8d049cd44ccb37e101f3b752:quant_lab/pine_runtime.py"],
        cwd=repo, text=True)
    tree = ast.parse(source)
    runtime = next(node for node in tree.body if isinstance(node, ast.ClassDef)
                   and node.name == "PineRuntime")
    method = next(node for node in runtime.body if isinstance(node, ast.FunctionDef)
                  and node.name == "step")
    output = {}
    exec(compile(ast.Module(body=[method], type_ignores=[]), "stage45-baseline", "exec"),
         vars(pine_runtime), output)
    return output["step"]


def main():
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument("--control", action="store_true", help="no TA; measure common-mode noise")
    cli.add_argument("--profile", action="store_true", help="diagnostic overhead; separate results")
    cli.add_argument("--rows", type=int, default=6000)
    cli.add_argument("--pairs", type=int, default=2)
    a = cli.parse_args()
    bars = tuple(Bar(i * 60_000, (i + 1) * 60_000, 100, 114, 91,
                     100 + ((i * 11 + i // 20) % 21 - 10) / 2, 15 + i % 111)
                 for i in range(a.rows))
    source = HEADER + (CONTROL if a.control else HEAVY)
    results = []
    old, new = baseline_step(), pine_runtime.PineRuntime.step
    for variant in "ABBA" * a.pairs:
        trial = run(bars, source, old if variant == "A" else new, a.profile)
        assert trial["processed_bars"] == a.rows
        assert not results or trial["sha256"] == results[0]["sha256"]
        results.append(dict(variant=variant, **trial))
        print(json.dumps(results[-1]), flush=True)
    print(json.dumps({
        "median_wall_seconds": {v: statistics.median(t["wall_seconds"] for t in results if t["variant"] == v)
                                for v in "AB"},
        "control": a.control, "instrumented": a.profile}))


if __name__ == "__main__":
    main()
