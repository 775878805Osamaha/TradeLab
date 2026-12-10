"""Instrument unchanged upstream calls inside the Stage 10 isolated synthetic probe."""
from collections import Counter
from dataclasses import asdict
from hashlib import sha256
from pathlib import Path
import json
import resource
from statistics import median
from time import monotonic

from quant_lab.forecast_kronos_cpu_experiment import (
    CONTEXTS, PINS, SEEDS, STEP, make_fixtures, verify_model_source,
)
from quant_lab.forecast_ohlc_geometry import audit_ohlc_geometry
from quant_lab.kronos_grid_adapter import COLS, Candle, Freeze, load_offline_cpu_sampler


def main():
    import os
    import socket
    if (set(os.environ).intersection({"HF_TOKEN", "HTTP_PROXY", "HTTPS_PROXY"})
            or Path("/workspace").exists() or Path("/home/agent").exists()):
        raise RuntimeError("expected narrowly mounted clean runtime")
    with socket.socket() as sock:
        sock.settimeout(.5)
        if sock.connect_ex(("192.0.2.1", 443)) != 101:
            raise RuntimeError("expected isolated network namespace")
    root = Path("/run")
    verify_model_source(root)
    import numpy as np
    import model
    import torch
    from model import Kronos, KronosPredictor, KronosTokenizer
    if (Path(model.__file__).resolve() != root / "official/model/__init__.py"
            or str(torch.__version__) != "2.10.0+cpu"):
        raise RuntimeError("unexpected pinned model or runtime")
    torch.set_num_threads(1)
    torch.set_num_interop_threads(1)
    torch.use_deterministic_algorithms(True)
    capture = {}

    class TracePredictor(KronosPredictor):
        def generate(self, *args, **kwargs):
            # Returning the untouched native array is essential for attribution.
            generated = super().generate(*args, **kwargs)
            capture["normalized_decoder"] = generated.copy()
            return generated

        def predict(self, df, *args, **kwargs):
            observed = super().predict(df, *args, **kwargs)
            data = df.loc[:, list(COLS)].values.astype(np.float32)
            capture["mean"] = np.mean(data, axis=0)
            capture["scale"] = np.std(data, axis=0) + 1e-5
            capture["native_df"] = observed.copy()
            return observed

    traces, durations, gaps, counters = [], [], [], Counter()
    seeds = SEEDS[:3]
    fixtures = make_fixtures()
    for context in CONTEXTS:
        f = Freeze(*PINS, context=context, interval_ms=STEP, seeds=seeds)
        sample = load_offline_cpu_sampler(
            freeze=f, source_archive=root / "source.tar.gz", model_directory=root / "mini",
            tokenizer_directory=root / "token", kronos_type=Kronos,
            tokenizer_type=KronosTokenizer, predictor_type=TracePredictor,
        )
        for fixture in fixtures:
            train = fixture.bars[:max(CONTEXTS)]
            prefix = train[-context:]
            times = tuple(fixture.origin + i * STEP for i in range(1, 23))
            for seed in seeds:
                capture.clear()
                start = monotonic()
                converted = sample(prefix, times, seed=seed, temperature=f.temperature,
                                   top_k=f.top_k, top_p=f.top_p)
                durations.append((monotonic() - start) * 1000)
                native = capture["native_df"]
                reported_times = tuple(int(stamp.value // 1_000_000) for stamp in native.index)
                if reported_times != times or tuple(native.columns) != COLS:
                    raise RuntimeError("upstream native timestamp or channel order differs")
                df_values = native.to_numpy()
                transform = (capture["normalized_decoder"].squeeze(0) *
                             capture["scale"] + capture["mean"])
                if not np.array_equal(transform, df_values):
                    raise RuntimeError("decoder and independently reconstructed values differ")
                if not np.array_equal(df_values, np.asarray([
                    tuple(getattr(b, k) for k in COLS) for b in converted
                ])):
                    raise RuntimeError("official native data and adapter values differ")
                report = audit_ohlc_geometry(converted, times, project_for_diagnostics=True)
                report["projection"].pop("breadcrumbs")
                # Recreate just the display projection to assert its geometry.
                projected = tuple(Candle(b.close_at_ms, b.open, max(b.high, b.open, b.close),
                                         min(b.low, b.open, b.close), b.close, b.volume, b.amount)
                                  for b in converted)
                projection_check = audit_ohlc_geometry(projected, times)
                if (projection_check["violations"] or
                        projection_check["raw_sha256"] != report["projection"]["sha256"]):
                    raise RuntimeError("audit projection did not yield a sound display envelope")
                counters.update(report["violation_counts"])
                for b in converted:
                    if b.high < max(b.open, b.close):
                        gaps.append(max(b.open, b.close) - b.high)
                    if b.low > min(b.open, b.close):
                        gaps.append(b.low - min(b.open, b.close))
                traces.append({
                    "freeze_sha256": f.fingerprint(), "origin": fixture.origin,
                    "regime": fixture.regime, "context": context, "seed": seed,
                    "inverse_transform_equal": True, "native_matches_adapter": True,
                    "means": capture["mean"].tolist(), "scales": capture["scale"].tolist(),
                    "decoder_channels": capture["normalized_decoder"].squeeze(0).tolist(),
                    "native_raw": [asdict(b) for b in converted], "geometry": report,
                })
    data = dict(
        scope="synthetic single-path CPU diagnostics only", channel_order=COLS,
        holdout_opened=False, eligible_for_trade_simulation=False,
        draws=len(traces), candles=sum(t["geometry"]["observations"] for t in traces),
        malformed_candles=sum(len(t["geometry"]["violations"]) for t in traces),
        malformed_draws=sum(bool(t["geometry"]["violations"]) for t in traces),
        adapter_value_checks=sum(len(COLS) * len(t["native_raw"]) for t in traces),
        violation_counts=dict(counters),
        median_body_gap=median(gaps) if gaps else None, max_body_gap=max(gaps, default=None),
        traces=traces,
    )
    digest = sha256(json.dumps(data, sort_keys=True, allow_nan=False,
                               separators=(",", ":")).encode()).hexdigest()
    print(json.dumps({
        "diagnostic": data, "sha256": digest, "median_draw_ms": median(durations),
        "peak_rss_kib": resource.getrusage(resource.RUSAGE_SELF).ru_maxrss,
    }, sort_keys=True, allow_nan=False, separators=(",", ":")))


if __name__ == "__main__":
    main()
