"""Compare two existing public Preview Spot receipts. Never sends a request."""
import argparse
from datetime import datetime, timedelta, timezone
import json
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
    groups, starts, ends, scores = set(), [], [], {}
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
            budget = None if wire is None else deadline_budget(wire)
            score = recovery_target_evidence(outcome, wire, budget)["score"]
        except (KeyError, TypeError, AttributeError):
            raise ValueError("invalid receipt timing") from None
        if score not in _CLASSES:
            raise ValueError("invalid receipt score")
        scores.update({s: score for s in symbols})
    return min(starts), max(ends), scores


def compare(independent, pair):
    """Classify two serial arms without treating a network repeat as a guarantee."""
    a0, a1, a = _read_arm(independent, _BASE)
    b0, b1, b = _read_arm(pair, _PAIR)
    if min(a1, b1) > max(a0, b0) or max(a1, b1) - min(a0, b0) > _MAX_SEPARATION:
        raise ValueError("arms overlap or exceed the comparison window")
    stop = "restriction_stop" in (*a.values(), *b.values())
    both_fast = all(score == "fresh_under_target" for score in (*a.values(), *b.values()))
    return {
        "schema": 1, "scope": "public_preview_ticker_only_offline",
        "status": "restriction_observed_stop" if stop else
        "both_arms_observed_under_target" if both_fast else "target_unproved",
        "independent": a, "fixed_pair": b,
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
