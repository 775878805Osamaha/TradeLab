"""Compare two fully observed drawing mutation tapes with stable ancestry.

Native and local drawing IDs can differ. Creation order binds each ID to its
canonical lineage, including the source of a copy. Reject truncated tapes and
references whose creation was outside capture instead of guessing identity.
This does not claim TV exposes every mutation or automatic collection.
"""
from collections import Counter
from math import isfinite
from decimal import Decimal


KINDS = {"line", "box", "label"}
ACTIONS = {"new", "copy", "set", "delete", "gc"}


def _scalar(value):
    if isinstance(value, float):
        if not isfinite(value):
            raise ValueError("nonfinite drawing value")
        return Decimal(str(value))
    if isinstance(value, Decimal):
        if not value.is_finite():
            raise ValueError("nonfinite drawing value")
        return value
    if type(value) in (str, int, bool) or value is None:
        return value
    raise ValueError("unsupported drawing value")


def _normalize(tape, grid):
    if set(tape) != {"truncated", "events"} or tape["truncated"] is not False:
        raise ValueError("drawing tape does not guarantee complete coverage")
    normalized = {t: [] for t in grid}
    counts = Counter()
    active = {}
    ever = set()
    last = -1
    for event in tape["events"]:
        if set(event) != {"action", "kind", "id", "bar_index", "values"}:
            raise ValueError("wrong drawing event schema")
        action, kind, raw = event["action"], event["kind"], event["id"]
        pos, values = event["bar_index"], event["values"]
        if (action not in ACTIONS or kind not in KINDS or type(raw) not in (str, int)
                or raw == "" or type(pos) is not int or not last <= pos < len(grid)
                or pos < 0 or not isinstance(values, dict)
                or any(not isinstance(name, str) for name in values)):
            raise ValueError("invalid or disordered drawing event")
        last = pos
        key = (kind, raw)
        if action == "copy":
            raw_parent = values.get("source_id")
            if type(raw_parent) not in (str, int) or (kind, raw_parent) not in active:
                raise ValueError("copy source creation missing from observation")
            parent = active[(kind, raw_parent)]
        else:
            if "source_id" in values:
                raise ValueError("source_id only valid for copy")
            parent = None
        if action in {"new", "copy"}:
            if key in ever:
                raise ValueError("ambiguous duplicate drawing id creation")
            ever.add(key)
            counts[kind] += 1
            active[key] = counts[kind]
        if key not in active:
            raise ValueError("drawing mutation without a live creation")
        ident = active[key]
        for_delete = action in {"delete", "gc"}
        if for_delete and values:
            raise ValueError("unexpected terminal mutation payload")
        if for_delete:
            del active[key]
        payload = tuple((name, None if values[name] is None else
                         (type(values[name]) is bool, _scalar(values[name])))
                        for name in sorted(values) if name != "source_id")
        normalized[grid[pos]].append((action, kind, ident, parent, payload))
    return normalized


def compare_drawings(reference, candidate, *, opened_times):
    """Compare normalized mutations in original order, including empty bars."""
    grid = tuple(opened_times)
    if (not grid or any(type(t) is not int or t < 0 for t in grid)
            or any(a >= b for a, b in zip(grid, grid[1:]))):
        raise ValueError("invalid candle clock grid")
    ref, cand = _normalize(reference, grid), _normalize(candidate, grid)
    counts = Counter()
    first = None
    for opened, a in ref.items():
        b = cand[opened]
        if a == b:
            continue
        counts["different_bars"] += 1
        if Counter(a) == Counter(b):
            counts["order_only_bars"] += 1
        if first is None:
            from itertools import zip_longest
            for index, (x, y) in enumerate(zip_longest(a, b)):
                if x != y:
                    first = (opened, index, x, y)
                    break
    return {"candles": len(grid), "reference_mutations": sum(map(len, ref.values())),
            "candidate_mutations": sum(map(len, cand.values())),
            "different_bars": counts["different_bars"],
            "order_only_bars": counts["order_only_bars"], "first_difference": first}
