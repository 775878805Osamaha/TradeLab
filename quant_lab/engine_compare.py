"""Compare strictly scoped backtest event traces, not profits or live orders.

This is an interoperability contract. A matching trace proves only agreement
on its supplied events, not engine independence, identical omitted settings,
or complete compatibility with a third-party platform.
"""
from __future__ import annotations

import argparse
import hashlib
import json
import re
from datetime import datetime, timezone
from decimal import Decimal, InvalidOperation, localcontext
from pathlib import Path


SCHEMA = "tradelab.engine_trace.v1"
MAX_JSON_BYTES = 64 * 1024 * 1024
_SHA = re.compile(r"[0-9a-f]{64}\Z")
_TOKEN = re.compile(r"[A-Za-z0-9][A-Za-z0-9_.:@/+-]{0,127}\Z")
_MAX_DECIMAL_CHARS = 96
_NUMBER = re.compile(r"[+-]?(?:\d+(?:\.\d*)?|\.\d+)(?:[eE][+-]?\d+)?\Z")
_STAMP = re.compile(r"\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(?:\.\d{1,6})?(?:Z|[+-]\d{2}:\d{2})\Z")
_STAGES = {
    "bar": ("open", "high", "low", "close", "volume"),
    "calculation": ("name", "value"),
    "signal": ("name", "active"),
    "entry": ("price", "quantity", "execution_cost"),
    "exit": ("price", "quantity", "execution_cost", "round_trip_cost", "net"),
}


class TraceError(ValueError):
    """An incomplete, unsupported, ambiguous or invalid comparison trace."""


def _mapping(value, fields, label):
    if not isinstance(value, dict) or set(value) != set(fields):
        raise TraceError(f"{label} must contain exactly: {', '.join(fields)}")
    return value


def _token(value, label):
    if not isinstance(value, str) or not _TOKEN.fullmatch(value):
        raise TraceError(f"invalid {label}")
    return value


def _sha(value, label):
    if not isinstance(value, str) or not _SHA.fullmatch(value):
        raise TraceError(f"{label} must be a lowercase SHA-256")
    return value


def _decimal(value, label, *, positive=False, nonnegative=False):
    if isinstance(value, bool) or not isinstance(value, (int, float, Decimal, str)):
        raise TraceError(f"{label} must be a finite number")
    try:
        text = str(value)
        if len(text) > _MAX_DECIMAL_CHARS or not _NUMBER.fullmatch(text):
            raise TraceError(f"{label} must be a finite number")
        d = Decimal(text)
    except (InvalidOperation, ValueError, OverflowError) as exc:
        raise TraceError(f"invalid {label}") from exc
    if d and not -50 <= d.adjusted() <= 50:
        raise TraceError(f"{label} outside supported numeric magnitude")
    if (positive and d <= 0) or (nonnegative and d < 0):
        raise TraceError(f"invalid sign for {label}")
    if not d:
        return "0"
    # Strip trailing fractional zeroes without Decimal.normalize's context
    # rounding; preserve exact input precision for the first-error report.
    result = format(d, "f")
    fixed = result.rstrip("0").rstrip(".") if "." in result else result
    if len(fixed) <= _MAX_DECIMAL_CHARS:
        return fixed

    # A compact admitted lexeme can expand beyond the same field's bound.
    # Use an exact, deterministic exponent representation so a trace emitted
    # here can be validated again without widening the input field limit.
    raw = d.as_tuple()
    digits = "".join(map(str, raw.digits))
    trimmed = digits.rstrip("0")
    exponent = raw.exponent + len(digits) - len(trimmed)
    sign = "-" if raw.sign else ""
    best = fixed
    for point in range(len(trimmed) + 1):
        mantissa = (trimmed if point == len(trimmed)
                    else f"{trimmed[:point]}.{trimmed[point:]}")
        scale = exponent + len(trimmed) - point
        candidate = f"{sign}{mantissa}e{scale}" if scale else f"{sign}{mantissa}"
        if (len(candidate), candidate) < (len(best), best):
            best = candidate
    if len(best) > _MAX_DECIMAL_CHARS:
        raise TraceError(f"{label} cannot be represented within the decimal field bound")
    return best


def _utc(value, label):
    if not isinstance(value, str) or not _STAMP.fullmatch(value) or value.endswith("-00:00"):
        raise TraceError(f"{label} must be ISO 8601 with a known timezone")
    try:
        dt = datetime.fromisoformat(value.replace("Z", "+00:00")).astimezone(timezone.utc)
    except (ValueError, OverflowError) as exc:
        raise TraceError(f"invalid {label}") from exc
    return dt.isoformat(timespec="microseconds").replace("+00:00", "Z")


def _canonical(value):
    return json.dumps(value, allow_nan=False, sort_keys=True, separators=(",", ":")).encode()


def _digest(value):
    return hashlib.sha256(_canonical(value)).hexdigest()


def _source(source):
    keys = ("provider", "symbol", "timeframe", "scope", "price_basis")
    _mapping(source, keys, "source")
    result = {k: _token(source[k], f"source.{k}") for k in keys}
    provider, scope, basis = (result[k] for k in ("provider", "scope", "price_basis"))
    if provider == "binance":
        if scope != "spot" or basis != "trade":
            raise TraceError("Binance trace source requires spot scope and trade prices")
    elif provider == "ctrader":
        if scope == "spot" or basis not in ("bid", "ask", "mid"):
            raise TraceError("cTrader requires pseudonymous broker scope and bid/ask/mid")
    else:
        raise TraceError("provider must be binance or ctrader")
    return result


def _execution(execution):
    keys = ("fill_model", "fee_bps", "spread_bps", "slippage_bps", "initial_cash",
            "quote_currency", "size_model_sha256", "risk_policy_sha256", "contract_sha256")
    _mapping(execution, keys, "execution")
    result = {k: _token(execution[k], f"execution.{k}") for k in ("fill_model", "quote_currency")}
    for k in ("size_model_sha256", "risk_policy_sha256", "contract_sha256"):
        result[k] = _sha(execution[k], f"execution.{k}")
    result["initial_cash"] = _decimal(execution["initial_cash"], "initial_cash", positive=True)
    for k in ("fee_bps", "spread_bps", "slippage_bps"):
        result[k] = _decimal(execution[k], k, nonnegative=True)
    if sum(Decimal(result[k]) for k in ("fee_bps", "spread_bps", "slippage_bps")) >= 10000:
        raise TraceError("combined execution costs must be below 10,000 bps")
    return result


def _events(events, start, end):
    if not isinstance(events, (list, tuple)):
        raise TraceError("events must be a sequence")
    result = []
    previous = start
    for ix, event in enumerate(events):
        if not isinstance(event, dict) or not isinstance(event.get("type"), str):
            raise TraceError(f"event {ix} has no stage")
        stage = event["type"]
        if stage not in _STAGES:
            raise TraceError(f"unsupported event stage {stage}")
        _mapping(event, ("at", "type", *_STAGES[stage]), f"event {ix}")
        stamp = _utc(event["at"], f"event {ix} time")
        # This window includes its last candle close; candle opens themselves
        # must precede that close. Same-time event precedence is array order.
        if stamp < previous or stamp > end or (stage == "bar" and stamp == end):
            raise TraceError(f"event {ix} is reordered or outside the trace window")
        previous = stamp
        row = {"at": stamp, "type": stage}
        for k in _STAGES[stage]:
            if k == "name":
                row[k] = _token(event[k], f"event {ix} calculation/signal name")
            elif k == "active":
                if not isinstance(event[k], bool):
                    raise TraceError(f"event {ix} signal must be boolean")
                row[k] = event[k]
            else:
                row[k] = _decimal(event[k], f"event {ix}.{k}",
                                  positive=k in ("open", "high", "low", "close", "price", "quantity"),
                                  nonnegative=k in ("volume", "execution_cost", "round_trip_cost"))
        if stage == "bar":
            o, h, low, c = (Decimal(row[k]) for k in ("open", "high", "low", "close"))
            if not low <= min(o, c) <= max(o, c) <= h:
                raise TraceError(f"event {ix} has invalid OHLC")
        if stage == "exit" and Decimal(row["round_trip_cost"]) < Decimal(row["execution_cost"]):
            raise TraceError(f"event {ix} has inconsistent costs")
        result.append(row)
    return result


def make_trace(*, engine, data_sha256, strategy_sha256, source, window, execution, events):
    """Normalize a trace: provide actual engine version, raw data, and frozen settings hashes.

    Use source-specific, non-secret scope; cTrader uses a pseudonymous symbol
    mapping/account scope. Contract/sizing/risk hashes must describe exact inputs.
    Emit every relevant calculation and fill if assessing those stages.
    """
    _mapping(engine, ("name", "version"), "engine")
    identity = {k: _token(engine[k], f"engine.{k}") for k in ("name", "version")}
    _mapping(window, ("start", "end"), "window")
    start, end = (_utc(window[k], f"window.{k}") for k in ("start", "end"))
    if start >= end:
        raise TraceError("window must have start < end")
    settings = {"data_sha256": _sha(data_sha256, "data_sha256"),
                "strategy_sha256": _sha(strategy_sha256, "strategy_sha256"),
                "source": _source(source), "window": {"start": start, "end": end},
                "execution": _execution(execution)}
    normalized = {"schema": SCHEMA, "engine": identity, **settings,
                  "rules_sha256": _digest(settings), "events": _events(events, start, end)}
    return {**normalized, "trace_sha256": _digest(normalized)}


def _validated(value):
    args = ("engine", "data_sha256", "strategy_sha256", "source", "window", "execution", "events")
    _mapping(value, ("schema", *args, "trace_sha256", "rules_sha256"), "trace")
    if value["schema"] != SCHEMA:
        raise TraceError("unsupported trace schema")
    current = make_trace(**{k: value[k] for k in args})
    for k in ("rules_sha256", "trace_sha256"):
        if value[k] != current[k]:
            raise TraceError(f"{k} mismatch")
    return current


def _first_metadata(left, right):
    for field in ("data_sha256", "strategy_sha256", "source", "window", "execution"):
        a, b = left[field], right[field]
        if isinstance(a, dict):
            for key in sorted(a):
                if a[key] != b[key]:
                    return {"stage": "metadata", "field": f"{field}.{key}", "left": a[key], "right": b[key]}
        elif a != b:
            return {"stage": "metadata", "field": field, "left": a, "right": b}
    return None


def compare(left, right, *, abs_tol="0.000000001", rel_tol="0"):
    """Return a receipt for the first metadata/event divergence or observed match.

    Numeric comparisons use symmetric max(absolute, relative * max magnitude).
    Relative tolerance defaults to zero, so large nominal prices do not acquire
    an implicitly looser allowed error. Mismatched timings/counts are exact.
    """
    return _compare_validated(_validated(left), _validated(right),
                              abs_tol=abs_tol, rel_tol=rel_tol)


def _compare_validated(a, b, *, abs_tol="0.000000001", rel_tol="0"):
    """Internal path for callers that already verified both trace identities."""
    abst = _decimal(abs_tol, "absolute tolerance", nonnegative=True)
    relt = _decimal(rel_tol, "relative tolerance", nonnegative=True)
    if Decimal(relt) >= 1:
        raise TraceError("relative tolerance must be a fraction below 1")
    report = {"left_engine": a["engine"], "right_engine": b["engine"],
              "left_trace_sha256": a["trace_sha256"], "right_trace_sha256": b["trace_sha256"],
              "abs_tol": abst, "rel_tol": relt, "events_compared": 0,
              "observed_stages": [], "first_divergence": None}
    stages = set()

    def finish(status, diff=None):
        report.update(status=status, first_divergence=diff, observed_stages=sorted(stages))
        return report

    metadata = _first_metadata(a, b)
    if metadata:
        return finish("incompatible_metadata", metadata)
    report["rules_sha256"] = a["rules_sha256"]
    if a["engine"] == b["engine"]:
        return finish("inconclusive_same_engine_identity")
    ae, be = a["events"], b["events"]
    with localcontext() as ctx:
        ctx.prec = 250
        for ix in range(max(len(ae), len(be))):
            x = ae[ix] if ix < len(ae) else None
            y = be[ix] if ix < len(be) else None
            if x is None or y is None or x["at"] != y["at"] or x["type"] != y["type"]:
                fields = "event_count" if x is None or y is None else "at" if x["at"] != y["at"] else "type"
                probe = min((item for item in (x, y) if item is not None), key=lambda row: row["at"])
                return finish("divergent", {"index": ix, "at": probe["at"], "stage": probe["type"],
                                            "field": fields, "left": x, "right": y})
            for field in _STAGES[x["type"]]:
                lv, rv = x[field], y[field]
                if lv == rv:
                    continue
                detail = {"index": ix, "at": x["at"], "stage": x["type"],
                          "field": field, "left": lv, "right": rv}
                if field not in ("name", "active"):
                    ld, rd = Decimal(lv), Decimal(rv)
                    delta = abs(ld - rd)
                    allowed = max(Decimal(abst), Decimal(relt) * max(abs(ld), abs(rd)))
                    if delta <= allowed:
                        continue
                    detail.update(delta=format(delta, "f"), allowed=format(allowed, "f"))
                return finish("divergent", detail)
            stages.add(x["type"])
            report["events_compared"] += 1
    return finish("matched_observed_events" if stages else "inconclusive_empty")


def _unique_pairs(pairs):
    result = {}
    for key, value in pairs:
        if key in result:
            raise TraceError("duplicate JSON key")
        result[key] = value
    return result


def _nonfinite(_):
    raise TraceError("invalid non-finite JSON number")


def read_trace(path):
    with Path(path).open("rb") as stream:
        data = stream.read(MAX_JSON_BYTES + 1)
    if len(data) > MAX_JSON_BYTES:
        raise TraceError("trace exceeds local comparison size limit")
    try:
        return json.loads(data, object_pairs_hook=_unique_pairs, parse_float=Decimal,
                          parse_constant=_nonfinite)
    except (ValueError, RecursionError) as exc:
        raise TraceError(str(exc)) from exc


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("left")
    parser.add_argument("right")
    parser.add_argument("--abs-tol", default="0.000000001")
    parser.add_argument("--rel-tol", default="0")
    args = parser.parse_args(argv)
    try:
        receipt = compare(read_trace(args.left), read_trace(args.right),
                          abs_tol=args.abs_tol, rel_tol=args.rel_tol)
    except (OSError, TraceError) as exc:
        print(json.dumps({"status": "invalid_trace", "error": str(exc)}))
        return 2
    print(json.dumps(receipt, indent=2, allow_nan=False))
    return 0 if receipt["status"] == "matched_observed_events" else 1


if __name__ == "__main__":
    raise SystemExit(main())
