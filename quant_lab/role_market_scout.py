"""Descriptive, closed-bar market evidence; no signals, funding or order-flow claims."""
import json
from math import isfinite, log
from statistics import fmean, pstdev

from experiment_identity import read_record
from pipeline import canonical

_SCHEMA = "tradelab.quant.market-scout.v1"
_WINDOW = 256
_PERIOD = 14


def profile(lab, identifier, data):
    """Use the bounded tail of the already admitted, contiguous development input."""
    rows = data.bars[-_WINDOW:]
    changes = [log(b.close) - log(a.close) for a, b in zip(rows, rows[1:])]
    true_ranges = [max(b.high - b.low, abs(b.high - a.close),
                       abs(b.low - a.close)) for a, b in zip(rows, rows[1:])]
    recent, prior = rows[-1].volume, fmean(row.volume for row in rows[-21:-1])
    metrics = {
        "mean_log_return_bps": fmean(changes) * 10_000,
        "population_log_return_volatility_bps": pstdev(changes) * 10_000,
        "atr14_simple_price_units": fmean(true_ranges[-_PERIOD:]),
        "relative_volume_previous_20": recent / prior if prior > 0 else None,
    }
    if not all(value is None or isfinite(value) for value in metrics.values()):
        raise ValueError("nonfinite market profile")
    payload = {
        "schema": _SCHEMA,
        "experiment_sha256": identifier,
        "data_sha256": data.receipt["sha256"],
        "scope": "local_binance_spot_development_only",
        "symbol": data.receipt["symbol"],
        "timeframe": data.receipt["timeframe"],
        "closed_bars": len(rows),
        "return_observations": len(changes),
        "open": rows[0].time.isoformat(),
        "close_exclusive": rows[-1].close_time.isoformat(),
        "metrics": metrics,
        "order_flow_available": False,
        "qualification": False,
        "paper_eligible": False,
    }
    return lab.put(canonical(payload).encode())


def read_profile(lab, identifier, *, include_witness=False):
    from role_runtime import read

    result = read(lab, identifier)
    stage = next((item for item in result["stages"] if item["role"] == "market_scout"), None)
    if stage is None:
        return None
    witness_body = lab.get(stage["evidence_sha256"], max_bytes=32768).decode()
    witness = json.loads(witness_body)
    digest = witness.get("market_profile_sha256")
    if digest is None:  # Preserve the prior observed-only report.
        return None
    body = lab.get(digest, max_bytes=32768).decode()
    payload = json.loads(body)
    intent = read_record(lab, identifier)
    if (type(payload) is not dict or any(payload.get(key) != value for key, value in {
        "schema": _SCHEMA,
        "scope": result["scope"],
        "experiment_sha256": identifier,
        "data_sha256": intent["development_data_sha256"],
        "closed_bars": _WINDOW,
        "return_observations": _WINDOW - 1,
        "close_exclusive": witness["close"],
    }.items()) or any(payload.get(key) is not False for key in
                       ("order_flow_available", "qualification", "paper_eligible"))):
        raise ValueError("market profile does not match its scout checkpoint")
    return {"body": body, "sha256": digest,
            **({"witness": witness_body} if include_witness else {})}
