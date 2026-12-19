"""Host-only cold-start/throughput comparison for Pine stdio and CPython embedding."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import platform
import shlex
import shutil
from statistics import median
import subprocess
import sys
import tempfile
import time

from .contract import encode

SOURCE = """//@version=6
indicator("Runtime boundary probe")
period = input.int(14, "Period")
var int count = 0
count += 1
plot(ta.ema(close, period))
plot(count)
"""


def example(bars, mode, response="summary"):
    rows = []
    for i in range(bars):
        start = i * 60_000
        price = 100 + i % 7
        if mode == "realtime":
            rows.append([start, start + 60_000, 100, 106, 98, price - 1, 11, False])
        rows.append([start, start + 60_000, 100, 106, 98, price, 12, True])
    return dict(version=1, context=dict(symbol="SYNTHETIC:PROBE", timeframe="1",
                                        mode=mode, statement_budget=10000),
                script=SOURCE, updates=rows, inputs={"Period": 14}, response=response)


def environment():
    return {**os.environ, "PYTHONPATH": str(Path(__file__).resolve().parent.parent),
            "PYTHONDONTWRITEBYTECODE": "1", "PYTHONNOUSERSITE": "1"}


def build_embedded(folder):
    if not (shutil.which("cc") and shutil.which("python3-config")):
        raise RuntimeError("cc and python3-config are required")
    config = str(Path(sys.executable).parent / "python3-config")
    if not os.path.isfile(config):
        config = shutil.which("python3-config")
    libdir = subprocess.check_output([config, "--prefix"], text=True, timeout=5).strip() + "/lib"
    cflags = shlex.split(subprocess.check_output([config, "--embed", "--cflags"], text=True, timeout=5))
    ldflags = shlex.split(subprocess.check_output([config, "--embed", "--ldflags"], text=True, timeout=5))
    binary = Path(folder) / "pine_embed"
    subprocess.run(["cc", *cflags, str(Path(__file__).with_name("embedded.c")), "-o", str(binary),
                    "-Wl,-rpath," + libdir, *ldflags], check=True, timeout=60)
    return binary


def call(command, payload, timeout):
    start = time.perf_counter_ns()
    cpu_start = os.times()
    reply = subprocess.run(command, input=payload, env=environment(), capture_output=True,
                           check=True, timeout=timeout)
    cpu_end = os.times()
    wall = time.perf_counter_ns() - start
    result = json.loads(reply.stdout)
    if not result["ok"]:
        raise RuntimeError(result["error"])
    return {**result["timing"], "wall_ns": wall, "child_cpu_seconds":
            round(cpu_end.children_user - cpu_start.children_user + cpu_end.children_system - cpu_start.children_system, 6),
            "peak_rss_kib": result["host_peak_rss_kib"], "output_sha256": result["output_sha256"]}


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("--bars", type=int, nargs="+", default=[100, 5000])
    p.add_argument("--repeats", type=int, default=3)
    p.add_argument("--timeout", type=int, default=60)
    p.add_argument("--no-embed", action="store_true")
    a = p.parse_args()
    if not (1 <= a.timeout <= 300 and 1 <= a.repeats <= 10 and all(1 <= n <= 50_000 for n in a.bars)):
        p.error("timeout [1,300], repeats [1,10], bars [1,50000]")
    with tempfile.TemporaryDirectory(prefix="tradelab-runtime-probe-") as work:
        variants = {"host_python_stdio": [sys.executable, "-m", "runtime_probe.worker"]}
        if not a.no_embed:
            variants["host_cpython_embedding"] = [str(build_embedded(work))]
        report = {
            "system": platform.system(), "machine": platform.machine(), "python": sys.version.split()[0],
            "runtimes": {name: {"launcher_bytes": Path(cmd[0]).stat().st_size}
                         for name, cmd in variants.items()},
            "measurement_scope": "synthetic Pine host-only; cold process wall includes startup and JSON, "
                                 "step latency excludes serialization, executable size excludes dependent libraries",
            "records": [],
        }
        for bars in sorted(set([1, *a.bars])):
            for mode in ("historical", "replay", "realtime"):
                request = encode(example(bars, mode)) + b"\n"
                samples = {name: [] for name in variants}
                for repeat in range(a.repeats):
                    # Alternate order to reduce sequential runtime bias.
                    for name in list(variants)[::(-1 if repeat % 2 else 1)]:
                        samples[name].append(call(variants[name], request, a.timeout))
                check = {r["output_sha256"] for seq in samples.values() for r in seq}
                if len(check) != 1:
                    raise RuntimeError(f"runtime output mismatch: {bars} {mode}")
                result = {"bars": bars, "mode": mode,
                          "updates": bars * (2 if mode == "realtime" else 1),
                          "request_sha256": hashlib.sha256(request).hexdigest(),
                          "output_sha256": check.pop(), "runtime_results": {}}
                for name, seq in samples.items():
                    keys = seq[0].keys() - {"output_sha256"}
                    result["runtime_results"][name] = {"samples": seq,
                        "median": {k: median([row[k] for row in seq]) for k in sorted(keys)}}
                report["records"].append(result)
        print(json.dumps(report, indent=2, sort_keys=True))


if __name__ == "__main__":
    main()
