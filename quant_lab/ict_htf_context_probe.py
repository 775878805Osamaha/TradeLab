"""Strict reader and grid comparator for OMXHTF1 diagnostic observations.

Operator mode labels are not proof of Native Replay. Feed values and logs should
be pinned and independently reviewed; this comparator makes no causal claims.
"""
from collections import Counter
from dataclasses import dataclass
from decimal import Decimal, InvalidOperation

PROBE = "OMXHTF1"
MODES = ("reload", "native-replay", "live")
QUERY = ("lookahead_on", "lookahead_off", "gaps_on_lookahead_on",
         "gaps_on_lookahead_off", "previous_confirmed", "source_child")
STEP = 300_000


@dataclass(frozen=True)
class Observation:
    opened: int
    closed: int
    revision: int
    historical: bool
    realtime: bool
    confirmed: bool
    reads: tuple


def _ints(parts):
    if any(not x.isascii() or not x.isdecimal() for x in parts):
        raise ValueError("expected unsigned integer timestamps/counters")
    return tuple(map(int, parts))


def _read(part):
    fields = part.split(",")
    if len(fields) != 3:
        raise ValueError("invalid request tuple")
    if all(x.lower() in {"na", "nan"} for x in fields):
        return None
    opened, = _ints(fields[:1])
    try:
        high, low = map(Decimal, fields[1:])
    except InvalidOperation as error:
        raise ValueError("invalid request values") from error
    if not high.is_finite() or not low.is_finite() or not 0 < low <= high:
        raise ValueError("invalid request levels")
    return opened, high, low


def capture(messages, *, mode, chart, pair, start, end, step=STEP):
    """Return all revisions by candle; reject missing closes and duplicate ticks."""
    if mode not in MODES or type(step) is not int or step <= 0 or step % 60_000:
        raise ValueError("invalid observation mode or interval")
    if not 0 <= start < end or start % step or end % step:
        raise ValueError("invalid observation grid")
    expected = range(start, end, step)
    if len(expected) > 10_000:
        raise ValueError("observation exceeds log limit; split the export")
    loaded = last = None
    bars = {}
    for msg in messages:
        if not msg.startswith(PROBE + "|"):
            continue
        fields = msg.split("|")
        if len(fields) != 16 or tuple(fields[1:5]) != (mode, chart, pair, str(step // 60_000)):
            raise ValueError("wrong probe scope")
        first, opened, closed, revision = _ints(fields[5:9])
        if first > start or (loaded is not None and first != loaded):
            raise ValueError("first loaded candle is missing or changed")
        loaded = first
        if opened not in expected or closed != opened + step or (last is not None and opened < last):
            raise ValueError("unexpected/disordered candle")
        group = bars.setdefault(opened, [])
        if revision != len(group) + 1 or (group and group[-1].confirmed):
            raise ValueError("missing/duplicate revision or update after confirmed close")
        flags = fields[9].split(",")
        if len(flags) != 3 or any(x not in ("true", "false") for x in flags):
            raise ValueError("invalid bar flags")
        h, rt, confirmed = (x == "true" for x in flags)
        if (h and rt) or (h and not confirmed):
            raise ValueError("inconsistent bar flags")
        group.append(Observation(opened, closed, revision, h, rt, confirmed,
                                 tuple(map(_read, fields[10:]))))
        last = opened
    if bars.keys() != set(expected) or any(not v[-1].confirmed for v in bars.values()):
        raise ValueError("incomplete confirmed observation grid")
    return loaded, bars


def compare(left, right):
    """Compare confirmed reads at each query, retaining exact source clocks."""
    a_first, a = left
    b_first, b = right
    if a_first != b_first or a.keys() != b.keys():
        raise ValueError("warm-up or observation grid differs")
    counts = Counter()
    first = None
    for opened in sorted(a):
        for name, x, y in zip(QUERY, a[opened][-1].reads, b[opened][-1].reads, strict=True):
            if x != y:
                counts[name] += 1
                if first is None:
                    first = (opened, name, x, y)
    return {"bars": len(a), "differences_by_query": dict(counts),
            "first_difference": first, "causality_established": False}


def compare_with_feed(captured, children, sealed):
    """Classify the unoffset lookahead-on pair, with exact ETH child clocks.

    The confirmed prior-hour and same-timeframe request are controls. A local
    OHLC reconstruction merely provides candidates, not native execution proof.
    """
    from ict_replay_developing import compare_sealed, developing

    children = tuple(children)
    sealed = tuple(sealed)
    partials = developing(children)
    if compare_sealed(partials, sealed):
        raise ValueError("sealed feed differs from independent child aggregation")
    by_open = {b.open_ms: (b, p) for b, p in zip(children, partials, strict=True)}
    final = {b.open_ms: (b.open_ms, *b.ohlc[1:3]) for b in sealed}
    _, bars = captured
    counts = Counter()
    control_diffs = Counter()
    first_nonidentical = None
    for opened, revisions in bars.items():
        if opened not in by_open:
            raise ValueError("observation outside reconstructed feed")
        child, current = by_open[opened]
        observed, _, _, _, previous, source = revisions[-1].reads
        prefix = (current.open_ms, *current.ohlc[1:3])
        ending = final[current.open_ms]
        if observed is None:
            label = "missing"
        elif observed == prefix == ending:
            label = "both"
        elif observed == prefix:
            label = "prefix_only"
        elif observed == ending:
            label = "sealed_only"
        else:
            label = "neither"
        counts[label] += 1
        if label != "both" and first_nonidentical is None:
            first_nonidentical = (opened, label, observed, prefix, ending)
        if source != (child.open_ms, *child.ohlc[1:3]):
            control_diffs["source_child"] += 1
        if (prior := final.get(current.open_ms - 3_600_000)) is None:
            control_diffs["previous_confirmed_unavailable_in_feed"] += 1
        elif previous != prior:
            control_diffs["previous_confirmed"] += 1
    return {"bars": len(bars), "classes": dict(counts),
            "control_differences": dict(control_diffs),
            "first_nonidentical": first_nonidentical, "causality_established": False}


def _read_native_csv(path):
    import csv
    from pathlib import Path

    path = Path(path)
    if path.stat().st_size > 10 * 1024 * 1024:
        raise ValueError("native CSV exceeds resolver size limit")
    with path.open(encoding="utf-8-sig", newline="") as handle:
        rows = csv.reader(handle, strict=True)
        if next(rows, None) != ["Date", "Message"]:
            raise ValueError("expected native Pine Logs Date,Message CSV")
        for row in rows:
            if len(row) != 2:
                raise ValueError("invalid native CSV row")
            yield row[1]


def main():
    import argparse
    from datetime import datetime
    import hashlib
    import json
    from pathlib import Path

    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("first", type=Path)
    parser.add_argument("second", type=Path)
    parser.add_argument("--first-mode", choices=MODES, required=True)
    parser.add_argument("--second-mode", choices=MODES, required=True)
    parser.add_argument("--chart", default="BINANCE:BTCUSDT")
    parser.add_argument("--pair", default="BINANCE:ETHUSDT")
    parser.add_argument("--start", required=True, help="inclusive ISO-8601 datetime")
    parser.add_argument("--end", required=True, help="exclusive ISO-8601 datetime")
    args = parser.parse_args()

    def epoch(t):
        dt = datetime.fromisoformat(t.replace("Z", "+00:00"))
        if dt.utcoffset() is None or dt.microsecond:
            raise ValueError("timestamps require an explicit timezone and whole seconds")
        return int(dt.timestamp()) * 1000

    try:
        opts = dict(chart=args.chart, pair=args.pair, start=epoch(args.start), end=epoch(args.end))
        a = capture(_read_native_csv(args.first), mode=args.first_mode, **opts)
        b = capture(_read_native_csv(args.second), mode=args.second_mode, **opts)
        data = compare(a, b)
        data["inputs"] = [
            {"mode_label": mode, "sha256": hashlib.sha256(path.read_bytes()).hexdigest(),
             "first_loaded_ms": captured[0], "records": sum(map(len, captured[1].values()))}
            for path, mode, captured in ((args.first, args.first_mode, a), (args.second, args.second_mode, b))
        ]
    except (ValueError, OSError) as exc:
        parser.error(str(exc))
    print(json.dumps(data, default=str, indent=2))


if __name__ == "__main__":
    main()
