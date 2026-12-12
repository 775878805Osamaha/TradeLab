"""Use bounded, reproducible Kronos CPU paths in the synthetic 22x25 grid.

No dependency is imported until an explicitly requested real local loader.
Use that loader only in a dedicated offline process with audited model
source and immutable checkpoint directories. This file is not a sandbox.
"""
from dataclasses import asdict, dataclass, replace
from decimal import Decimal
from hashlib import sha256
import json
from math import isfinite
from pathlib import Path
from re import fullmatch
from statistics import median
from threading import RLock

from forecast_grid import HORIZONS
from forecast_grid_diagnostic import Opportunity, run_synthetic_pnl_grid

COLS = ("open", "high", "low", "close", "volume", "amount")
FILES = ("config.json", "model.safetensors")
_LOCK = RLock()


@dataclass(frozen=True)
class Candle:
    close_at_ms: int
    open: float
    high: float
    low: float
    close: float
    volume: float
    amount: float


@dataclass(frozen=True)
class Freeze:
    source_sha256: str
    model_config_sha256: str
    model_weights_sha256: str
    tokenizer_config_sha256: str
    tokenizer_weights_sha256: str
    context: int
    interval_ms: int
    seeds: tuple[int, ...]
    temperature: float = 1.0
    top_k: int = 0
    top_p: float = .9

    def fingerprint(self):
        pins = (self.source_sha256, self.model_config_sha256, self.model_weights_sha256,
                self.tokenizer_config_sha256, self.tokenizer_weights_sha256)
        if (not all(isinstance(p, str) and fullmatch(r"[0-9a-f]{64}", p) for p in pins)
                or type(self.context) is not int or not 2 <= self.context <= 2048
                or type(self.interval_ms) is not int or self.interval_ms <= 0
                or type(self.seeds) is not tuple or not 1 <= len(self.seeds) <= 128
                or any(type(s) is not int or not 0 <= s < 2**32 for s in self.seeds)
                or len(set(self.seeds)) != len(self.seeds)
                or not _number(self.temperature) or self.temperature <= 0
                or type(self.top_k) is not int or self.top_k < 0
                or not _number(self.top_p) or not 0 < self.top_p <= 1):
            raise ValueError("invalid forecast freeze, artifact hashes or sampling")
        return sha256(json.dumps(
            dict(asdict(self), horizon=max(HORIZONS), reducer="median"),
            sort_keys=True, separators=(",", ":"),
        ).encode()).hexdigest()


def _number(value):
    try:
        return type(value) in (int, float) and isfinite(value)
    except OverflowError:
        return False


def _valid_values(values):
    if len(values) != len(COLS) or not all(map(_number, values)):
        return False
    o, h, l, c, volume, amount = values
    return 0 < l <= min(o, c) <= max(o, c) <= h and volume >= 0 and amount >= 0


def _prefix(history, opportunity, freeze):
    prefix = tuple(history)
    if not isinstance(opportunity, Opportunity) or len(prefix) != freeze.context:
        raise ValueError("wrong causal context")
    for candle in prefix:
        if (type(candle) is not Candle or type(candle.close_at_ms) is not int
                or not _valid_values(tuple(getattr(candle, k) for k in COLS))):
            raise ValueError("invalid OHLCVA; source volume and amount are mandatory")
    if (type(opportunity.signal_at) is not int
            or prefix[-1].close_at_ms != opportunity.signal_at
            or any(b.close_at_ms-a.close_at_ms != freeze.interval_ms for a,b in zip(prefix,prefix[1:]))
            or Decimal(str(prefix[-1].close)) != opportunity.origin_price):
        raise ValueError("noncontiguous prefix or mismatch with signal origin")
    return prefix


def infer_synthetic_pnl_grid(contexts, opportunities, sampler, *, freeze, freeze_sha256,
                             capital=Decimal("10000"), commission_bps=5, slippage_bps=4):
    """Run exactly one 22-step inference per origin and seed in memory.

    Sampler takes only an immutable causal OHLCVA prefix, future timestamps
    and a seed (plus frozen sampling parameters). No realized trades, future
    OHLCVA or holdout file is passed to it. Callback isolation is external.
    Return a per-origin sample digest and per-horizon medians plus grid results.
    """
    if not isinstance(freeze, Freeze) or freeze.fingerprint() != freeze_sha256:
        raise ValueError("forecast freeze fingerprint mismatch")
    opportunities = tuple(opportunities)
    if (not opportunities or type(contexts) is not dict
            or any(type(o) is not Opportunity or type(o.signal_at) is not int for o in opportunities)
            or len(set(o.signal_at for o in opportunities)) != len(opportunities)
            or set(contexts) != {o.signal_at for o in opportunities}):
        raise ValueError("one complete unique context per declared opportunity is required")
    # Validate every context before making any call; missing rows cannot be skipped.
    prefixes = [(o, _prefix(contexts[o.signal_at], o, freeze)) for o in opportunities]
    updated, receipts = [], []
    for o, prefix in prefixes:
        times = tuple(o.signal_at + freeze.interval_ms * h for h in HORIZONS)
        draws = []
        for seed in freeze.seeds:
            candidates = tuple(sampler(prefix, times, seed=seed, temperature=freeze.temperature,
                                       top_k=freeze.top_k, top_p=freeze.top_p))
            if len(candidates) != len(times):
                raise ValueError("model returned incomplete horizon")
            for candle, stamp in zip(candidates, times):
                if (type(candle) is not Candle or type(candle.close_at_ms) is not int
                        or candle.close_at_ms != stamp
                        or not _valid_values(tuple(getattr(candle, k) for k in COLS))):
                    raise ValueError("model returned invalid OHLCVA path or timestamp")
            draws.append(candidates)
        levels = tuple(Decimal(str(median(c.close for c in at_horizon)))
                       for at_horizon in zip(*draws))
        if not all(x.is_finite() and x > 0 for x in levels):
            raise ValueError("nonfinite reduced forecast")
        digest = sha256(json.dumps(
            [[asdict(c) for c in sample] for sample in draws],
            sort_keys=True, separators=(",", ":"), allow_nan=False,
        ).encode()).hexdigest()
        updated.append(replace(o, model_levels=levels))
        receipts.append({"origin": o.signal_at, "seeds": list(freeze.seeds),
                         "path_sha256": digest, "median_close_levels": list(map(str, levels))})
    return {"freeze_sha256": freeze_sha256, "sampling_calls": len(prefixes) * len(freeze.seeds),
            "inference": receipts, "trade_evidence": False,
            "grid": run_synthetic_pnl_grid(updated, capital=capital,
                                           commission_bps=commission_bps, slippage_bps=slippage_bps)}


def _sha_file(path):
    with path.open("rb") as handle:
        return __import__("hashlib").file_digest(handle, "sha256").hexdigest()


def _checkpoint(directory, hashes, model_type, load_file):
    path = Path(directory)
    if path.is_symlink() or not path.is_dir():
        raise ValueError("expected a local checkpoint directory")
    files = tuple(path / name for name in FILES)
    if not all(f.is_file() and not f.is_symlink() for f in files):
        raise ValueError("only regular local checkpoint artifacts are accepted")
    if tuple(map(_sha_file, files)) != hashes:
        raise ValueError("checkpoint artifact hash mismatch")
    with files[0].open(encoding="utf-8") as f:
        config = json.load(f)
    model = model_type(**config)
    model.load_state_dict(load_file(str(files[1]), device="cpu"), strict=True)
    return model.eval()


def load_offline_cpu_sampler(*, freeze, source_archive, model_directory, tokenizer_directory,
                             kronos_type, tokenizer_type, predictor_type):
    """Load pinned local safetensors; trusted class/source binding is a caller precondition.

    Verified source_archive is a provenance pin; ensure it is the package
    actually imported in the clean offline process before constructing classes.
    Dedicated process should set torch thread counts and deterministic algorithms
    before loading. No remote APIs or pickle deserialization used here.
    """
    freeze.fingerprint()
    source = Path(source_archive)
    if source.is_symlink() or not source.is_file() or _sha_file(source) != freeze.source_sha256:
        raise ValueError("source archive hash mismatch")

    import pandas as pd
    import torch
    from safetensors.torch import load_file

    if not torch.are_deterministic_algorithms_enabled():
        raise ValueError("set deterministic torch algorithms in the isolated CPU process")
    model = _checkpoint(model_directory, (freeze.model_config_sha256, freeze.model_weights_sha256),
                        kronos_type, load_file)
    token = _checkpoint(tokenizer_directory, (freeze.tokenizer_config_sha256,
                                              freeze.tokenizer_weights_sha256), tokenizer_type, load_file)
    predictor = predictor_type(model, token, device="cpu", max_context=freeze.context)

    def sample(prefix, timestamps, *, seed, temperature, top_k, top_p):
        source_times = pd.Series(pd.to_datetime([c.close_at_ms for c in prefix], unit="ms", utc=True))
        future = pd.Series(pd.to_datetime(timestamps, unit="ms", utc=True))
        data = pd.DataFrame([{k: getattr(c,k) for k in COLS} for c in prefix], columns=list(COLS))
        with _LOCK, torch.random.fork_rng(devices=[]), torch.inference_mode():
            torch.random.default_generator.manual_seed(seed)
            output = predictor.predict(data, source_times, future, len(timestamps), T=temperature,
                                       top_k=top_k, top_p=top_p, sample_count=1, verbose=False)
        if not output.index.equals(pd.DatetimeIndex(future)) or any(k not in output for k in COLS):
            raise ValueError("Kronos returned a mismatched forecast grid")
        return tuple(Candle(t, *map(float, row))
                     for t,row in zip(timestamps, output.loc[:, list(COLS)].itertuples(index=False, name=None)))

    return sample
