"""Measure exact-match guarded v5 division bytecode versus current expression fallback."""
from argparse import ArgumentParser
from hashlib import sha256
import json
from pathlib import Path
from statistics import median
from tempfile import TemporaryDirectory
from time import perf_counter, process_time

from bench_stage49_native_batches import COMMON, HEADER
from pine_replay_checkpoint_binary import encode_binary
from pine_replay_checkpoint_codec import encode_graph
from pine_replay_session import PineReplaySession, ReplayScript
from pine_runtime import Bar
from pine_scalar_experiment import native_scalar_experiment
from termux_native_tape import _compile

PIPELINE = """
const int fixed = 7
int modulus = bar_index % 17
float literal = (-fixed / 4)*2 + close
float dynamic = (modulus / 4)*2 + open
float mixed = (fixed / 4.0)*2 + high
var float aggregate = 0
for i=0 to 3
    int fixed = i + modulus + 1
    float div = ((fixed / 5)*2 + open)*(i + 1)
    float contribution = (div / 2 + literal)*2 + dynamic
    aggregate := (aggregate + contribution + mixed) % 20000
plot(aggregate)
plot(literal)
plot(dynamic)
"""



def main():
    p = ArgumentParser(description=__doc__)
    p.add_argument("--bars", type=int, default=6000)
    p.add_argument("--pairs", type=int, default=2)
    args = p.parse_args()
    bars = tuple(Bar(i*60000, (i+1)*60000, 100., 114.+i%3, 91.-i%5,
                     100.+(((i*11+i//20)%21)-10)/2, float(15+i%111))
                 for i in range(args.bars))
    source = HEADER.format(version=5) + COMMON + PIPELINE
    results = []
    with TemporaryDirectory() as directory:
        module = _compile(Path(__file__).with_name("native_pine_scalar.c"), Path(directory),
                          host_smoke=True, module_name="_tl_pine_scalar")
        for case in "ABBA" * args.pairs:
            before, cpu = perf_counter(), process_time()
            with native_scalar_experiment(module, use_batches=True,
                                          use_control_flow=True,
                                          use_local_batches=True,
                                          use_v5_division=case == "B") as counts:
                session = PineReplaySession(bars, (ReplayScript("FLOW", source),), symbol="SYNTH",
                                            timeframe="1", max_checkpoints=0)
                frame = session.seek(args.bars)
            wall, process = perf_counter() - before, process_time() - cpu
            vm = session._engine[0][1]
            digest = sha256(encode_binary(encode_graph(
                (frame.scripts, vm.broker, vm.history, vm.ta)), 1 << 22)).hexdigest()
            assert frame.processed_bars == args.bars
            assert not results or digest == results[0]["sha256"]
            assert (counts.get("native_local_batches", 0) > 0) == (case == "B")
            results.append({"variant": case, "wall_seconds": wall, "cpu_seconds": process,
                            "sha256": digest, "processed_bars": args.bars,
                            "fills": len(vm.broker.fills), "native_scope": counts})
            print(json.dumps(results[-1]), flush=True)
    print(json.dumps({"version": 5, "bars": args.bars,
                      "median_wall_seconds": {case: median(r["wall_seconds"] for r in results
                                                           if r["variant"] == case)
                                              for case in "AB"}}))


if __name__ == "__main__":
    main()
