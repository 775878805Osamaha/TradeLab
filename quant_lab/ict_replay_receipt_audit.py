"""Compare captured unoffset HTF reads against sealed and closed-child OHLC.

This offline comparison does not change Pine runtime semantics or establish what
TradingView Replay did. Decimal parsing retains the exact captured price text.
"""
from collections import Counter
from decimal import Decimal, InvalidOperation

from ict_replay_developing import compare_sealed, developing


COMPONENTS = {"open": 0, "high": 1, "low": 2, "close": 3}


def _price(value):
    try:
        result = Decimal(str(value))
    except InvalidOperation as exc:
        raise ValueError("invalid captured price") from exc
    if not result.is_finite():
        raise ValueError("non-finite captured price")
    return result


def audit(tape, children, sealed, *, symbol, frame, site, child_ms=300_000,
          parent_ms=3_600_000, components=("high", "low")):
    """Classify exactly one requested read per configured component per bar.

    Source coordinate and query options select one static request site. Repeated
    instances of that site fail rather than being collapsed. Every expected
    chart bar must exist; there is no forward-filling or silent skipping.
    """
    components = tuple(components)
    if (not components or len(set(components)) != len(components)
            or any(name not in COMPONENTS for name in components)):
        raise ValueError("invalid expected components")
    children = tuple(children)
    sealed = tuple(sealed)
    prefix = developing(children, child_ms, parent_ms)
    if compare_sealed(prefix, sealed, parent_ms):
        raise ValueError("sealed acquisition differs from final child aggregate")
    known = dict(zip((b.open_ms for b in children), prefix, strict=True))
    final = {b.open_ms: b for b in sealed}
    seen = set()
    counts = Counter()
    by_bar = Counter()
    first_difference = None
    for item in tape:
        time = item["bar_ms"]
        if (type(time) is not int or time not in known or time in seen
                or (seen and time != last + child_ms)):
            raise ValueError(f"unexpected, duplicate or disordered chart bar: {time}")
        if item["truncated"] is not False:
            raise ValueError(f"incomplete tape at {time}")
        seen.add(time)
        last = time
        partial = known[time]
        hour = final[partial.open_ms]
        at_bar = set()
        for row in item["requests"]:
            if (row["requested_symbol"] != symbol or row["requested_timeframe"] != frame
                    or tuple(row["site"]) != tuple(site) or row["offset"] != 0
                    or row["gaps"] != "off" or row["lookahead"] != "on"):
                continue
            component = row["component"]
            if component not in components or component in at_bar:
                raise ValueError(f"unexpected or duplicate read at {time}: {component}")
            if (row["chart_open_ms"] != time or row["chart_close_ms"] != partial.close_ms
                    or tuple(row["active_remote_window"] or ()) != (hour.open_ms, hour.close_ms)
                    or row["diagnostic_lookahead_enabled"] is not True):
                raise ValueError(f"wrong receipt clock/scope at {time}: {component}")
            at_bar.add(component)
            j = COMPONENTS[component]
            raw = _price(row["returned"])
            p, h = partial.ohlc[j], hour.ohlc[j]
            if p == h:
                label = "both" if raw == p else "neither"
            elif raw == h:
                label = "sealed_only"
            elif raw == p:
                label = "prefix_only"
            else:
                label = "neither"
            counts[label] += 1
            if label != "both":
                by_bar[time] += 1
                if first_difference is None:
                    first_difference = (time, component, label)
        if at_bar != set(components):
            raise ValueError(f"missing expected read at {time}")
    if seen != known.keys():
        raise ValueError("chart tape does not cover the expected feed")
    return {"bars": len(seen), "counts": dict(counts),
            "different_bars": len(by_bar), "first_difference": first_difference,
            "differences_by_bar": dict(by_bar)}
