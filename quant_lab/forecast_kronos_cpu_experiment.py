"""Stage 9 synthetic sensitivity receipt. Requires an explicitly isolated local runner.

The host should mount just the audited quant_lab files, audited model files,
CPU dependencies, and checkpoints read-only; unshare network/user/PID, drop
capabilities and clear inherited environment. This script is not a sandbox.
"""
from hashlib import file_digest
from math import exp, sin, tau
from pathlib import Path
from random import Random
from statistics import median
from time import monotonic
import json
import resource
import tarfile

from quant_lab.forecast_experiment import Fixture, REGIMES, score_synthetic_forecasts
from quant_lab.kronos_grid_adapter import Candle, Freeze, load_offline_cpu_sampler

PINS = (
    "32f25a41c0afbb09200165b086b75b3c35146b373e1ea891f8662265fb972af7",
    "70daca2cb11e3a979dd6b8ac12ee08e2aace877acf28f5b8dfb4fe5609736201",
    "a7d5f37e2e9fbd9891f7d7d4f72574512dd1f704fee14223e0a8cd0fbf54197c",
    "0b30a443affb03e05a876a083857de9164f899feb7b4d261da02c485c9a3e3b6",
    "b97ec46b3b72160509e289183eaf7bdf5f0dac5bb9b49522f6d46638a99a8717",
)
SEEDS = (731, 1237, 1919, 2341, 4567)
CONTEXTS = (32, 96)
STEP = 300_000


def make_fixtures():
    config = ((.0006, .0003, .00025), (-.0006, .0003, .00025),
              (.0, .00035, .00025), (.0, .0035, .004))
    fixtures = []
    for j, (regime, (drift, amplitude, noise)) in enumerate(zip(REGIMES, config)):
        for lane in range(3):
            rng = Random(4913 + j * 137 + lane)
            origin = 1_767_225_600_000 + (j * 3 + lane) * 1000 * STEP
            phase, op = rng.random() * tau, 50000 + (j * 3 + lane) * 27
            bars = []
            for i in range(1 - max(CONTEXTS), 23):
                fluctuation = amplitude * sin(i / (2.8 + .2 * lane) + phase)
                close = round(op * exp(drift + fluctuation + rng.gauss(0, noise)), 6)
                volume = round(430 + 90 * rng.random(), 6)
                spread = round(op * (.0002 + abs(fluctuation)) + .2, 6)
                bars.append(Candle(origin + STEP * i, op, max(op,close) + spread,
                                   min(op,close) - spread, close, volume, volume * close))
                op = close
            fixtures.append(Fixture(regime, origin, tuple(bars)))
    return tuple(fixtures)


def verify_model_source(root):
    archive = root / "source.tar.gz"
    with archive.open("rb") as f:
        if file_digest(f, "sha256").hexdigest() != PINS[0]:
            raise ValueError("source archive pin mismatch")
    names = {"model/__init__.py", "model/kronos.py", "model/module.py"}
    local = root / "official"
    if set(p.relative_to(local).as_posix() for p in (local / "model").iterdir()) != names:
        raise ValueError("unexpected model source file inventory")
    with tarfile.open(archive, "r:*") as tar:
        if {m.name for m in tar.getmembers() if m.isfile()} != names:
            raise ValueError("unexpected archived model inventory")
        for name in names:
            p = local / name
            if p.is_symlink() or p.read_bytes() != tar.extractfile(name).read():
                raise ValueError("imported model bytes differ from pinned archive")


def main():
    import os
    import socket
    if (set(os.environ).intersection({"HF_TOKEN", "HTTP_PROXY", "HTTPS_PROXY"})
            or Path("/workspace").exists() or Path("/home/agent").exists()):
        raise RuntimeError("expected a narrowly mounted clean runtime")
    with socket.socket() as sock:
        sock.settimeout(.5)
        if sock.connect_ex(("192.0.2.1", 443)) != 101:
            raise RuntimeError("expected an isolated network namespace")
    root = Path("/run")
    verify_model_source(root)
    import torch
    import model
    from model import Kronos, KronosPredictor, KronosTokenizer
    if Path(model.__file__).resolve() != root / "official/model/__init__.py":
        raise RuntimeError("wrong official model package")
    if str(torch.__version__) != "2.10.0+cpu":
        raise RuntimeError("unexpected CPU runtime version")
    torch.set_num_threads(1)
    torch.set_num_interop_threads(1)
    torch.use_deterministic_algorithms(True)
    freezes = tuple(Freeze(*PINS, context=c, interval_ms=STEP, seeds=SEEDS) for c in CONTEXTS)
    start = monotonic()
    samplers = {}
    for f in freezes:
        samplers[f.context] = load_offline_cpu_sampler(
            freeze=f, source_archive=root / "source.tar.gz", model_directory=root / "mini",
            tokenizer_directory=root / "token", kronos_type=Kronos, tokenizer_type=KronosTokenizer,
            predictor_type=KronosPredictor)
    load_seconds = monotonic() - start

    def sample(context, *args, **kw):
        return samplers[context](*args, **kw)

    fixtures = make_fixtures()
    start = monotonic()
    evidence, samples = score_synthetic_forecasts(fixtures, freezes, sample, measure=monotonic,
                                                     close_only_diagnostic=True)
    forecast_seconds = monotonic() - start
    verification, _ = score_synthetic_forecasts(fixtures[::3], freezes, sample,
                                                close_only_diagnostic=True)
    originals = {(x["origin"], x["context"]): x for x in evidence["receipts"]}
    if any(x != originals[(x["origin"], x["context"])] for x in verification["receipts"]):
        raise RuntimeError("repeat draw receipt mismatch")
    print(json.dumps(dict(
        evidence=evidence, repeat_sampling_calls=verification["sampling_calls"],
        repeated_path_ensemble_receipts=len(verification["receipts"]),
        timing=dict(thread_count=torch.get_num_threads(), startup_seconds=load_seconds,
                    evaluation_seconds=forecast_seconds, median_ms=median(samples),
                    min_ms=min(samples), max_ms=max(samples),
                    peak_rss_kib=resource.getrusage(resource.RUSAGE_SELF).ru_maxrss)),
        allow_nan=False, sort_keys=True, indent=2))


if __name__ == "__main__":
    main()
