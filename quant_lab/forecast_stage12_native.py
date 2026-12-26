"""Frozen CPU inference on synthetic fixtures only, in the narrow Stage 12 sandbox."""
from dataclasses import asdict
import json
import os
from pathlib import Path
import resource
import socket
from statistics import median
from time import monotonic

from quant_lab.forecast_kronos_cpu_experiment import (
    CONTEXTS, PINS, SEEDS, STEP, make_fixtures, verify_model_source,
)
from quant_lab.forecast_stage12 import audit_sample_stream, fingerprint
from quant_lab.kronos_grid_adapter import Freeze, load_offline_cpu_sampler


def main():
    if (set(os.environ).intersection({"HF_TOKEN", "HTTP_PROXY", "HTTPS_PROXY"})
            or Path("/workspace").exists() or Path("/home/agent").exists()):
        raise RuntimeError("expected narrowly mounted clean runtime")
    with socket.socket() as sock:
        sock.settimeout(.5)
        if sock.connect_ex(("192.0.2.1", 443)) != 101:
            raise RuntimeError("expected isolated network namespace")
    root = Path("/run")
    verify_model_source(root)
    import model
    import torch
    from model import Kronos, KronosPredictor, KronosTokenizer
    if (Path(model.__file__).resolve() != root / "official/model/__init__.py"
            or str(torch.__version__) != "2.10.0+cpu"):
        raise RuntimeError("unexpected pinned model or runtime")
    torch.set_num_threads(1)
    torch.set_num_interop_threads(1)
    torch.use_deterministic_algorithms(True)
    groups, durations = [], []
    fixtures = make_fixtures()
    for context in CONTEXTS:
        frozen = Freeze(*PINS, context=context, interval_ms=STEP, seeds=SEEDS)
        sample = load_offline_cpu_sampler(
            freeze=frozen, source_archive=root / "source.tar.gz", model_directory=root / "mini",
            tokenizer_directory=root / "token", kronos_type=Kronos, tokenizer_type=KronosTokenizer,
            predictor_type=KronosPredictor,
        )
        for f in fixtures:
            prefix = f.bars[max(CONTEXTS)-context:max(CONTEXTS)]
            times = tuple(f.origin + i * STEP for i in range(1, 23))
            draws = []

            def capture(seed, timestamps):
                started = monotonic()
                path = sample(prefix, timestamps, seed=seed, temperature=frozen.temperature,
                              top_k=frozen.top_k, top_p=frozen.top_p)
                durations.append((monotonic() - started) * 1000)
                draws.append({"seed": seed, "bars": [asdict(b) for b in path]})
                return path

            audit = audit_sample_stream(SEEDS, times, capture, minimum_valid=2, resample_budget=2)
            groups.append({"origin": f.origin, "context": context, "base_paths": 3,
                           "freeze_sha256": frozen.fingerprint(), "attempts": draws,
                           "audit": audit["attempts"]})
    receipt = {"scope": "stage12 native synthetic paths only", "pins": list(PINS),
               "seeds": list(SEEDS), "interval_ms": STEP, "base_paths": 3, "groups": groups}
    print(json.dumps({"receipt": receipt, "receipt_sha256": fingerprint(receipt),
                      "median_draw_ms": median(durations),
                      "p95_draw_ms": sorted(durations)[int(.95 * (len(durations)-1))],
                      "peak_rss_kib": resource.getrusage(resource.RUSAGE_SELF).ru_maxrss},
                     sort_keys=True, allow_nan=False))


if __name__ == "__main__":
    main()
