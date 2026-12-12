"""Raw forecast audit and opt-in body-envelope diagnostics; never an execution feed."""
from collections import Counter
from dataclasses import asdict, replace
from hashlib import sha256
from json import dumps
from math import isfinite
from statistics import median

from quant_lab.kronos_grid_adapter import COLS, Candle


def _number(value):
    try:
        return type(value) in (float, int) and isfinite(value)
    except OverflowError:
        return False


def _fingerprint(bars):
    return sha256(dumps([asdict(b) for b in bars], sort_keys=True, allow_nan=False,
                        separators=(",", ":")).encode()).hexdigest()


def _raw_rows(raw, stamps):
    raw, stamps = tuple(raw), tuple(stamps)
    if (not raw or len(raw) != len(stamps) or any(type(t) is not int for t in stamps)
            or any(a >= b for a, b in zip(stamps, stamps[1:]))):
        raise ValueError("expected identical, strictly increasing timestamp grid")
    for b, t in zip(raw, stamps):
        if type(b) is not Candle or type(b.close_at_ms) is not int or b.close_at_ms != t:
            raise ValueError("forecast timestamp mismatch")
        if not all(_number(getattr(b, k)) for k in COLS):
            raise ValueError("non-finite/non-numeric forecast field")
    return raw


def audit_ohlc_geometry(raw, timestamps, *, project_for_diagnostics=False):
    """Return raw digest, exact violations and optional OHLC body-envelope projection.

    The projection can only raise high/lower low to contain open and close.
    It leaves all other fields, original data and native/default paths unchanged.
    Invalid timestamp or number always rejects; invalid price/volume signs can
    be audited but never projected. Output is not approved for any simulation.
    """
    if type(project_for_diagnostics) is not bool:
        raise ValueError("invalid diagnostic option")
    raw = _raw_rows(raw, timestamps)
    violations, gaps, projection = [], [], []
    bad_sign = False
    for index, b in enumerate(raw):
        body_top = max(b.open, b.close)
        body_bottom = min(b.open, b.close)
        flags = []
        if min(b.open, b.high, b.low, b.close) <= 0:
            flags.append("nonpositive_price")
            bad_sign = True
        if min(b.volume, b.amount) < 0:
            flags.append("negative_activity")
            bad_sign = True
        if b.high < b.low:
            flags.append("inverted_high_low")
        if b.high < body_top:
            flags.append("high_below_body")
            gaps.append(body_top - b.high)
        if b.low > body_bottom:
            flags.append("low_above_body")
            gaps.append(b.low - body_bottom)
        if flags:
            violations.append({"index": index, "timestamp_ms": b.close_at_ms, "flags": flags})
        if project_for_diagnostics:
            projection.append(replace(b, high=max(b.high, body_top), low=min(b.low, body_bottom)))
    if bad_sign and project_for_diagnostics:
        raise ValueError("cannot project nonpositive prices or negative activity")
    return {
        "raw_sha256": _fingerprint(raw),
        "observations": len(raw),
        "violations": violations,
        "violation_counts": dict(Counter(k for v in violations for k in v["flags"])),
        "body_gap_median": median(gaps) if gaps else None,
        "body_gap_max": max(gaps, default=None),
        "projection": (
            {"kind": "body_envelope_diagnostic_only", "sha256": _fingerprint(projection),
             "breadcrumbs": [asdict(b) for b in projection]} if project_for_diagnostics else None
        ),
        "eligible_for_trade_simulation": False,
    }
