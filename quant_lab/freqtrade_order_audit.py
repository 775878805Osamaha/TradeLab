"""Fail-closed historical order-event evidence, not an execution adapter."""
from __future__ import annotations

import hashlib
import re
from decimal import Decimal
from pathlib import Path

from freqtrade_lab_export import _decode, _read
from freqtrade_parity import _dec, _iso, _ts

# Native OHLC backtests must not be represented as volume-constrained fills
# or price impact. A discretionary position reduction is not a partial fill.
CAPABILITIES = (
    ("nonzero_market_slippage", "not_native",
     "Native backtest fills at the requested price within candle bounds; custom limit pricing is not slippage."),
    ("pending_limit", "fixture_comparable",
     "Compare placement and fill/timeout separately; closed-trade export alone omits some pending orders."),
    ("volume_constrained_partial_fill", "not_native",
     "Position adjustment creates separate orders, not exchange queue/liquidity partial fills."),
    ("stop", "fixture_comparable",
     "Compare observed stop execution price and reason, including a separate gap case."),
    ("minimum_order", "fixture_comparable",
     "Compare explicit refusal or resized order against the frozen limit; today's limits aren't historical limits."),
)
_CASES = {
    "pending_limit": (("placed", "filled"), ("placed", "cancelled")),
    "stop": (("placed", "filled"),),
    "minimum_order": (("rejected",), ("placed", "filled")),
}
_FIELDS = ("at_ms", "state", "side", "price", "quantity", "reason")


def _digest(path, expected):
    if not isinstance(expected, str) or not re.fullmatch(r"[a-f0-9]{64}", expected):
        raise ValueError("expected lowercase SHA-256")
    raw = _read(Path(path))
    if hashlib.sha256(raw).hexdigest() != expected:
        raise ValueError("order evidence SHA-256 mismatch")
    return _decode(raw)


def _normalize(rows, case):
    if not isinstance(rows, list) or not 1 <= len(rows) <= 2:
        raise ValueError("scenario needs explicit placement and outcome, or explicit refusal")
    events = []
    for row in rows:
        if not isinstance(row, dict) or set(row) != set(_FIELDS):
            raise ValueError("unexpected order event fields")
        _ts(row["at_ms"])
        if (row["state"] not in {"placed", "filled", "cancelled", "rejected"}
                or row["side"] not in {"buy", "sell"}
                or not isinstance(row["reason"], str)
                or not re.fullmatch(r"[a-z][a-z0-9_]{0,63}", row["reason"])):
            raise ValueError("invalid event identity")
        value = dict(row)
        for field in ("price", "quantity"):
            value[field] = _dec(value[field]) if value[field] is not None else None
            if value[field] is not None and value[field] <= 0:
                raise ValueError("zero price or quantity")
        if row["state"] in {"placed", "filled"} and any(value[x] is None for x in ("price", "quantity")):
            raise ValueError("priced quantity required for placement or fill")
        if events and (row["at_ms"] < events[-1]["at_ms"] or row["side"] != events[-1]["side"]):
            raise ValueError("inconsistent event sequence")
        events.append(value)
    if tuple(row["state"] for row in events) not in _CASES[case]:
        raise ValueError("case is missing its explicit outcome")
    if len(events) == 2 and events[1]["state"] == "filled" and events[1]["quantity"] != events[0]["quantity"]:
        raise ValueError("partial fills are outside this comparable historical case")
    if case == "pending_limit" and events[0]["at_ms"] == events[-1]["at_ms"]:
        raise ValueError("pending orders must survive beyond the placement candle")
    return events


def compare_order_fixture(case, expected_events, external_path, *, external_sha256):
    """Compare a single stated order fixture; never certify broader parity.

    The external artifact is a normalized projection of observed, instrumented
    historical events. The digest binds bytes, not authenticity. Keep the raw
    engine log/export and normalization method to independently audit it.
    """
    capabilities = {name: state for name, state, _ in CAPABILITIES}
    if case not in capabilities:
        raise ValueError("unknown order scenario")
    if case not in _CASES:
        return {"case": case, "status": capabilities[case], "first_difference": None,
                "matched_events": 0, "full_parity_certified": False}
    expected = _normalize(expected_events, case)
    observed = _normalize(_digest(external_path, external_sha256), case)
    diff = None
    matched = 0
    for i, (left, right) in enumerate(zip(expected, observed)):
        key = next((x for x in _FIELDS if left[x] != right[x]), None)
        if key:
            diff = {"event_index": i, "field": key,
                    "expected": str(left[key]) if isinstance(left[key], Decimal) else left[key],
                    "observed": str(right[key]) if isinstance(right[key], Decimal) else right[key],
                    "expected_at": _iso(_ts(left["at_ms"])), "observed_at": _iso(_ts(right["at_ms"]))}
            break
        matched += 1
    if diff is None and len(expected) != len(observed):
        diff = {"event_index": matched, "field": "event_count",
                "expected": len(expected), "observed": len(observed)}
    return {"case": case, "status": "fixture_match" if diff is None else "divergent",
            "matched_events": matched, "first_difference": diff, "external_sha256": external_sha256,
            "full_parity_certified": False, "paper_or_live_activation": False}


def conservative_long_stop_price(bar, stop):
    """Reference fixture model: a triggered long stop cannot fill above a gap open.

    Compares two historical candle assumptions, not any guarantee of execution.
    This is separate from the TradeLab paper and risk engines.
    """
    opening, low, high, stop = map(_dec, (bar.open, bar.low, bar.high, stop))
    if not 0 < low <= opening <= high or stop <= 0:
        raise ValueError("invalid reference stop/candle")
    return min(opening, stop) if low <= stop else None


def reference_pending_buy(bars, *, placement_ms, expires_ms, price, quantity):
    """Fixed-expiry historical limit test; bounds-only, not a liquidity model."""
    start, expiry = _ts(placement_ms), _ts(expires_ms)
    p, q = _dec(price), _dec(quantity)
    if not start < expiry or min(p, q) <= 0:
        raise ValueError("invalid pending order")
    events = [{"at_ms": placement_ms, "state": "placed", "side": "buy",
               "price": p, "quantity": q, "reason": "limit"}]
    previous = None
    for bar in bars:
        t = bar.time
        if previous is not None and t != previous.close_time:
            raise ValueError("pending fixture needs contiguous candle coverage")
        previous = bar
        if t < start:
            continue
        if t >= expiry:
            if t != expiry:
                raise ValueError("missing explicit expiry candle")
            return events + [{"at_ms": expires_ms, "state": "cancelled", "side": "buy",
                              "price": None, "quantity": None, "reason": "timeout"}]
        if _dec(bar.low) <= p <= _dec(bar.high):
            return events + [{"at_ms": (t - _ts(0)) // (_ts(1) - _ts(0)),
                              "state": "filled", "side": "buy", "price": p,
                              "quantity": q, "reason": "limit"}]
    raise ValueError("missing explicit pending order outcome")
