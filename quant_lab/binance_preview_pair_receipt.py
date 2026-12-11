"""Compare two existing public Preview Spot receipts. Never sends a request."""
import argparse
from datetime import datetime, timedelta, timezone
import json
from math import isfinite
from pathlib import Path

from binance_preview_deadline_diagnostics import (
    DEADLINE_SECS, HOST, SYMBOLS, _restricted, _unique_items, deadline_budget, recovery_target_evidence,
)

_MAX_RECEIPT = 128 * 1024
_MAX_SEPARATION = timedelta(minutes=3)
_BASE = "independent_preview_requests"
_PAIR = "fixed_pair_control"
_CLASSES = {"fresh_under_target", "fresh_over_target", "connect_consumed_target",
            "unverified", "restriction_stop"}


# This is a diagnostic for reviewing existing observations, not proof of
# where along the proxy/upstream path the request spent its time.
_TIMERS = ("time_namelookup", "time_connect", "time_appconnect", "time_starttransfer", "time_total")
_STEPS = frozenset({
    "resolver_reported", "tcp_attempt_reported", "socket_connected_reported",
    "proxy_connect_request", "proxy_connect_response", "tls_client_hello_reported",
    "tls_negotiated_reported", "target_get_request", "target_http_headers", "curl_deadline_reported",
})
_HTTP_STEPS = {"proxy_connect_response": "connect_status", "target_http_headers": "http_status"}
_LIMIT_MS = DEADLINE_SECS * 1000 + 1000
_CLOCK_TOLERANCE_MS = 100


def _milliseconds(value, cap):
    return type(value) in (int, float) and 0 <= value <= cap and isfinite(value)


def _transport(wire, wall_ms):
    """Recompute milestone durations; don't trust the receipt's derived values."""
    if (type(wire.get("curl_exit")) is not int or not 0 <= wire["curl_exit"] <= 255
            or type(wire.get("retry_after_observed")) is not bool):
        raise ValueError("invalid receipt transport status")
    for field in _HTTP_STEPS.values():
        value = wire.get(field)
        if type(value) is not int or not (value == 0 or 100 <= value <= 599):
            raise ValueError("invalid receipt HTTP status")
    timers = wire.get("timing_ms", {})
    events = wire.get("phase_events")
    if type(timers) is not dict or type(events) is not list or len(events) > len(_STEPS):
        raise ValueError("invalid receipt timing")
    cap = min(wall_ms + _CLOCK_TOLERANCE_MS, _LIMIT_MS)
    if any(not _milliseconds(timers[k], cap) for k in _TIMERS if k in timers):
        raise ValueError("invalid receipt timing")
    observed = [timers[k] for k in _TIMERS if timers.get(k, 0) > 0]
    if any(b < a for a, b in zip(observed, observed[1:])):
        raise ValueError("invalid receipt timer chronology")
    marks, last = {}, 0
    for item in events:
        if type(item) is not dict:
            raise ValueError("invalid receipt milestone")
        label, offset = item.get("step"), item.get("offset_ms")
        if (type(label) is not str or label not in _STEPS or label in marks
                or not _milliseconds(offset, cap) or offset < last
                or offset > timers.get("time_total", cap) + _CLOCK_TOLERANCE_MS):
            raise ValueError("invalid receipt milestone chronology")
        if label in _HTTP_STEPS:
            status = item.get("status")
            if type(status) is not int or status != wire[_HTTP_STEPS[label]] or not status:
                raise ValueError("inconsistent receipt HTTP milestone")
        marks[label], last = offset, offset
    if "curl_deadline_reported" in marks and (
            wire["curl_exit"] != 28 or events[-1]["step"] != "curl_deadline_reported"):
        raise ValueError("inconsistent receipt deadline milestone")
    spans = {}
    for name, begin, end in (
            ("connect_reply", "proxy_connect_request", "proxy_connect_response"),
            ("tls_negotiation", "tls_client_hello_reported", "tls_negotiated_reported"),
            ("target_headers", "target_get_request", "target_http_headers")):
        if begin not in marks or end not in marks:
            spans[name] = None
            continue
        if marks[end] < marks[begin]:
            raise ValueError("inconsistent receipt phase boundaries")
        spans[name] = round(marks[end] - marks[begin], 3)
    tunnel = marks.get("proxy_connect_response")
    if (tunnel is not None and "tls_client_hello_reported" in marks
            and marks["tls_client_hello_reported"] < tunnel):
        # An HTTPS proxy can negotiate its own TLS before CONNECT. The
        # redacted trace retains only first milestones, so it cannot attribute
        # this TLS span to the origin or prove that only one handshake ran.
        spans["tls_negotiation"] = None
    if (tunnel is not None and "target_get_request" in marks
            and marks["target_get_request"] < tunnel):
        raise ValueError("inconsistent receipt phase boundaries")
    wire_events = events
    if ("proxy_connect_request" in marks and "tls_client_hello_reported" in marks
            and (tunnel is None or marks["tls_client_hello_reported"] < tunnel)):
        wire_events = [event for event in events if event["step"] not in
                       ("tls_client_hello_reported", "tls_negotiated_reported")]
    scored_wire = wire | {
        "phase_events": wire_events,
        "phase_durations_ms": {"proxy_connect_request_to_reply_ms": spans["connect_reply"]},
    }
    return scored_wire, spans


def _utc(value):
    if not isinstance(value, str) or len(value) > 40 or "T" not in value:
        raise ValueError("missing receipt timestamp")
    out = datetime.fromisoformat(value)
    if out.utcoffset() != timedelta(0):
        raise ValueError("receipt timestamps must be UTC")
    return out.astimezone(timezone.utc)


def _read_arm(receipt, mode):
    if (type(receipt) is not dict or type(receipt.get("schema")) is not int
            or receipt["schema"] != 1 or receipt.get("scope") != "public_preview_24h_spot_only"
            or receipt.get("host") != HOST or receipt.get("mode") != mode
            or type(receipt.get("deadline_seconds")) is not int
            or receipt["deadline_seconds"] != DEADLINE_SECS):
        raise ValueError("wrong receipt scope")
    rows = receipt.get("rows")
    if type(rows) is not list or len(rows) != (2 if mode == _BASE else 1):
        raise ValueError("incomplete comparison arm")
    groups, starts, ends, scores, phases = set(), [], [], {}, {}
    for row in rows:
        if type(row) is not dict or not isinstance(row.get("symbols"), (list, tuple)):
            raise ValueError("invalid receipt row")
        symbols = tuple(row["symbols"])
        if (symbols not in (((SYMBOLS[0],), (SYMBOLS[1],)) if mode == _BASE else (SYMBOLS,))
                or symbols in groups):
            raise ValueError("unexpected or duplicate ticker group")
        groups.add(symbols)
        start, end = _utc(row.get("started_utc")), _utc(row.get("finished_utc"))
        if end < start or end - start > timedelta(seconds=DEADLINE_SECS + 3):
            raise ValueError("invalid receipt request timeline")
        starts.append(start)
        ends.append(end)
        outcome, wire = row.get("outcome"), row.get("transport")
        if type(wire) is not dict and not (wire is None and outcome == "curl_not_completed"):
            raise ValueError("missing receipt transport")
        if outcome not in ("verified_fresh", "stale_or_future", "unverified_transport",
                           "restriction_observed_stop", "body_unavailable", "oversize",
                           "envelope_mismatch", "invalid_stats", "curl_not_completed"):
            raise ValueError("unrecognized receipt outcome")
        if outcome == "verified_fresh":
            ages = row.get("snapshot_age_ms")
            if (not isinstance(ages, dict) or set(ages) != set(symbols)
                    or any(type(v) is not int or not -5000 <= v <= 90000 for v in ages.values())
                    or wire.get("http_status") != 200 or wire.get("curl_exit") != 0):
                raise ValueError("inconsistent freshness evidence")
        try:
            if wire is not None and _restricted(wire) != (outcome == "restriction_observed_stop"):
                raise ValueError("inconsistent restriction evidence")
            wire, spans = (None, None) if wire is None else _transport(
                wire, (end - start).total_seconds() * 1000)
            budget = None if wire is None else deadline_budget(wire)
            score = recovery_target_evidence(outcome, wire, budget)["score"]
        except (KeyError, TypeError, AttributeError):
            raise ValueError("invalid receipt timing") from None
        if score not in _CLASSES:
            raise ValueError("invalid receipt score")
        scores.update({s: score for s in symbols})
        phases.update({s: {
            "completed_spans_ms": spans,
            "right_censored_wait": None if budget is None else budget["right_censored_wait"],
        } for s in symbols})
    return min(starts), max(ends), scores, phases


def compare(independent, pair):
    """Classify two serial arms without treating a network repeat as a guarantee."""
    a0, a1, a, a_phase = _read_arm(independent, _BASE)
    b0, b1, b, b_phase = _read_arm(pair, _PAIR)
    if min(a1, b1) > max(a0, b0) or max(a1, b1) - min(a0, b0) > _MAX_SEPARATION:
        raise ValueError("arms overlap or exceed the comparison window")
    stop = "restriction_stop" in (*a.values(), *b.values())
    both_fast = all(score == "fresh_under_target" for score in (*a.values(), *b.values()))
    return {
        "schema": 1, "scope": "public_preview_ticker_only_offline",
        "status": "restriction_observed_stop" if stop else
        "both_arms_observed_under_target" if both_fast else "target_unproved",
        "independent": a, "fixed_pair": b,
        "phase_observations": {"independent": a_phase, "fixed_pair": b_phase},
        "origin_fault_proved": False,
        "app_feed_recovery_proved": False, "same_network_route_proved": False,
    }


def _read(path):
    with path.open("rb") as f:
        raw = f.read(_MAX_RECEIPT + 1)
    if len(raw) > _MAX_RECEIPT:
        raise ValueError("receipt exceeds size limit")
    return json.loads(raw, object_pairs_hook=_unique_items)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("independent", type=Path)
    parser.add_argument("fixed_pair", type=Path)
    args = parser.parse_args()
    try:
        result = compare(_read(args.independent), _read(args.fixed_pair))
    except (OSError, ValueError, OverflowError, RecursionError):
        parser.exit(2, "invalid paired receipt; no comparison emitted\n")
    print(json.dumps(result, sort_keys=True))
    return 3 if result["status"] == "restriction_observed_stop" else 0


if __name__ == "__main__":
    raise SystemExit(main())
