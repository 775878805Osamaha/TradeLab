"""Verify scoped event agreement against a reviewed, pinned Pine export."""
from __future__ import annotations

import argparse
from decimal import Decimal
from hashlib import sha256
import json
from pathlib import Path

from engine_compare import (
    MAX_JSON_BYTES, TraceError, _decimal, _mapping, _nonfinite, _sha,
    _token, _unique_pairs, _utc,
)

PINS = {
    "forever": ("5a4121170f4cc09512728acc3eb1e120b101eff9", "foreverModel.pine",
                ("FVG", "SMT", "ORDER_BLOCK", "LIQUIDITY_SWEEP")),
    "fractal": ("1bb53262deba9456f2b1a85d15c6ac5a5e880cf7", "openSourceFractal.pine",
                ("LIQUIDITY_SWEEP", "CISD")),
}
SCHEMA = "tradelab.ict-pine-events.v1"


def _read(path, expected_sha=None):
    with Path(path).open("rb") as handle:
        raw = handle.read(MAX_JSON_BYTES + 1)
    if len(raw) > MAX_JSON_BYTES:
        raise TraceError("trace exceeds size limit")
    if expected_sha is not None and sha256(raw).hexdigest() != _sha(expected_sha, "reviewed digest"):
        raise TraceError("reference digest does not match independently reviewed export")
    return json.loads(raw, object_pairs_hook=_unique_pairs, parse_constant=_nonfinite,
                      parse_float=Decimal)


def _checked(trace, *, reference):
    _mapping(trace, ("schema", "origin", "model", "script_commit", "script",
                     "symbol", "timeframe", "settings_sha256", "inputs_sha256",
                     "features", "candles"), "trace")
    if trace["schema"] != SCHEMA:
        raise TraceError("unsupported event trace schema")
    origin = "tradingview_pine_export" if reference else "tradelab_pine_port"
    if trace["origin"] != origin:
        raise TraceError(f"expected {origin}; independent research and synthetic data are not eligible")
    if not isinstance(trace["model"], str) or trace["model"] not in PINS:
        raise TraceError("unknown CantoLab model")
    commit, script, supported = PINS[trace["model"]]
    if (trace["script_commit"], trace["script"]) != (commit, script):
        raise TraceError("trace is not pinned to the audited indicator")
    for key in ("symbol", "timeframe"):
        _token(trace[key], key)
    for key in ("settings_sha256", "inputs_sha256"):
        _sha(trace[key], key)
    features = trace["features"]
    if (not isinstance(features, list) or not features
            or features != [x for x in supported if x in features]):
        raise TraceError("select canonical, supported source-event features")
    if not isinstance(trace["candles"], list) or not trace["candles"]:
        raise TraceError("nonempty dense candle grid required")
    rows = []
    covered = set()
    last_open = last_close = None
    for bar in trace["candles"]:
        _mapping(bar, ("open", "close", "events"), "candle")
        opened, closed = _utc(bar["open"], "open"), _utc(bar["close"], "close")
        if closed <= opened or (last_close is not None and opened < last_close):
            raise TraceError("candle grid must be strictly ordered, nonoverlapping")
        if last_open is not None and opened <= last_open:
            raise TraceError("duplicate candle")
        last_open, last_close = opened, closed
        if not isinstance(bar["events"], list):
            raise TraceError("each candle must explicitly include its events")
        events = []
        for event in bar["events"]:
            _mapping(event, ("feature", "direction", "confirmed_at", "anchor_at",
                             "low", "high"), "event")
            name, direction = event["feature"], event["direction"]
            if name not in features or direction not in ("bullish", "bearish"):
                raise TraceError("unexpected feature or direction")
            known, anchor = (_utc(event[key], key) for key in ("confirmed_at", "anchor_at"))
            if not anchor <= known == closed:
                raise TraceError("record an event on its confirmation candle, never its visual anchor")
            low, high = (_decimal(event[key], key, positive=True) for key in ("low", "high"))
            if Decimal(high) < Decimal(low):
                raise TraceError("event price bounds are reversed")
            covered.add((name, direction))
            events.append((name, direction, known, anchor, low, high))
        if len(events) != len(set(events)):
            raise TraceError("duplicate event on a candle")
        rows.append((opened, closed, tuple(sorted(events))))
    return rows, covered


def compare_files(reference, candidate, *, reviewed_reference_sha256):
    """Return a first exact difference or agreement restricted to the reviewed scope.

    The out-of-band digest binds reviewed bytes but cannot prove their origin.
    The reviewer must verify export instrumentation, the full market candle
    grid (including empty-event rows), settings/inputs, and TradingView origin.
    """
    left, right = _read(reference, reviewed_reference_sha256), _read(candidate)
    ref_rows, coverage = _checked(left, reference=True)
    test_rows, _ = _checked(right, reference=False)
    for key in left:
        if key not in ("origin", "candles") and left[key] != right[key]:
            return {"status": "different", "field": key}
    # Index-by-index alignment never drops a candidate-only event/candle.
    for i in range(max(len(ref_rows), len(test_rows))):
        ref = ref_rows[i] if i < len(ref_rows) else None
        test = test_rows[i] if i < len(test_rows) else None
        if ref == test:
            continue
        field = "candle_grid"
        if ref is not None and test is not None and ref[:2] == test[:2]:
            field = "events"
        return {"status": "different", "first_candle": i, "field": field,
                "reference": ref, "candidate": test}
    unobserved = [f for f in left["features"] if not any(f == name for name, _ in coverage)]
    if unobserved or not any(not row[2] for row in ref_rows):
        return {"status": "insufficient_coverage", "unobserved_features": unobserved,
                "has_empty_event_candle": any(not row[2] for row in ref_rows)}
    return {"status": "scoped_agreement", "candles": len(ref_rows),
            "events": sum(len(row[2]) for row in ref_rows), "coverage": sorted(coverage),
            "features": left["features"], "reference_sha256": reviewed_reference_sha256,
            "execution_parity": False, "full_platform_parity": False}


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("reference", type=Path)
    parser.add_argument("candidate", type=Path)
    parser.add_argument("--reviewed-reference-sha256", required=True)
    args = parser.parse_args(argv)
    try:
        result = compare_files(args.reference, args.candidate,
                               reviewed_reference_sha256=args.reviewed_reference_sha256)
    except (TraceError, OSError, ValueError) as exc:
        parser.error(str(exc))
    print(json.dumps(result, default=str))
    return 0 if result["status"] == "scoped_agreement" else 1


if __name__ == "__main__":
    raise SystemExit(main())
