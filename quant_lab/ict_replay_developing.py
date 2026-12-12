"""Audit historical UTC OHLC against causal, closed-child partial aggregates.

Feed reconstruction only; this does not infer native Replay behavior.
"""
from dataclasses import dataclass
from decimal import Decimal


@dataclass(frozen=True)
class PriceBar:
    open_ms: int
    close_ms: int  # exclusive
    ohlc: tuple[Decimal, Decimal, Decimal, Decimal]

    def __post_init__(self):
        if (type(self.open_ms) is not int or type(self.close_ms) is not int
                or not 0 <= self.open_ms < self.close_ms):
            raise ValueError("invalid candle timestamps")
        if len(self.ohlc) != 4 or any(not isinstance(x, Decimal) or not x.is_finite()
                                         for x in self.ohlc):
            raise ValueError("expected four finite Decimal prices")
        op, hi, lo, cl = self.ohlc
        if not 0 < lo <= min(op, cl) <= max(op, cl) <= hi:
            raise ValueError("invalid OHLC ordering")


def developing(children, child_ms=300_000, parent_ms=3_600_000):
    """Return parent-prefix bars at every child close, rejecting missing input."""
    if (type(child_ms) is not int or type(parent_ms) is not int
            or child_ms <= 0 or parent_ms <= child_ms or parent_ms % child_ms):
        raise ValueError("expected positive integer nested timeframes")
    result = []
    for child in children:
        start = child.open_ms // parent_ms * parent_ms
        expected = result[-1].close_ms if result else start
        if child.open_ms != expected or child.close_ms != expected + child_ms:
            raise ValueError(f"missing, repeated, or misaligned child at {expected}")
        op, hi, lo, cl = child.ohlc
        if child.open_ms != start:
            prev_open, prev_high, prev_low, _ = result[-1].ohlc
            op, hi, lo = prev_open, max(hi, prev_high), min(lo, prev_low)
        result.append(PriceBar(start, child.close_ms, (op, hi, lo, cl)))
    if not result:
        raise ValueError("empty child history")
    return tuple(result)


def compare_sealed(prefixes, independent, parent_ms=3_600_000):
    """Report actual differences; require the same complete parent coverage."""
    local = [b for b in prefixes if b.close_ms - b.open_ms == parent_ms]
    if not prefixes or prefixes[-1].close_ms - prefixes[-1].open_ms != parent_ms:
        raise ValueError("incomplete final parent")
    target = tuple(independent)
    if not local or len(local) != len(target) or any(
        (a.open_ms, a.close_ms) != (b.open_ms, b.close_ms) for a, b in zip(local,target)
    ):
        raise ValueError("independent parent coverage mismatch")
    return [(a.open_ms, label, av, bv) for a, b in zip(local, target)
            for label, av, bv in zip("OHLC", a.ohlc, b.ohlc) if av != bv]
