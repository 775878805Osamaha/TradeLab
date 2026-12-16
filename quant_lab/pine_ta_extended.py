"""Streaming TR and Supertrend from TradingView's published formulas.

Each instance belongs to a single call site/context. Runtime supplies implicit
HLC and clones the object when rolling back provisional updates.
References: https://www.tradingview.com/pine-script-reference/v6/#fun_ta.tr
and https://www.tradingview.com/support/solutions/43000634738-supertrend/.
Sparse/na Supertrend behavior is an explicit local policy, not native parity.
"""
from pine_ta_window import TAScalarWindow
from pine_ta import pivot_value, recent_extrema
from itertools import islice
from math import fsum, isfinite


TA_EXTENDED_NAMES = frozenset({"tr", "supertrend", "macd"})
_MAX_LENGTH = 10_000


def _number(value):
    if value is None:
        return None
    if type(value) not in (int, float) or not isfinite(value):
        raise ValueError("expected finite numeric sample or None")
    return value


def _true_range(high, low, previous_close, handle_na):
    if high is None or low is None:
        return None
    if previous_close is None:
        return high - low if handle_na else None
    return max(high - low, abs(high - previous_close), abs(low - previous_close))


class TAExtendedCall:
    """TR(high, low, close, handle_na); Supertrend(HLC, factor, length).

    Supertrend returns (line, direction), down=+1 and up=-1. The ATR is seeded
    with a SMA then Wilder-smoothed. Before ATR warm-up, line is None and
    direction is down. After a missing input, output line stays missing for
    that bar and the last complete bands are retained; ATR uses only available
    true ranges and the immediately preceding bar's close (never a stale
    substitute). Factor may vary per bar; changing ATR length is unsupported.
    """
    def __init__(self, name):
        if name not in {"tr","supertrend"}:
            raise ValueError(f"unsupported extended TA kernel: {name}")
        self.name = name
        self._previous_close = None
        self._length = None
        self._seed = []
        self._atr = None
        self._upper = self._lower = self._line = None
        self._direction = 1

    def update(self, *args):
        if len(args) != (4 if self.name == "tr" else 5):
            raise ValueError(f"wrong arity for ta.{self.name}")
        high, low, close = map(_number, args[:3])
        if high is not None and low is not None and high < low:
            raise ValueError("high below low")
        previous = self._previous_close
        if self.name == "tr":
            handle_na = args[3]
            if type(handle_na) is not bool:
                raise ValueError("handle_na must be boolean")
            result = _true_range(high, low, previous, handle_na)
            self._previous_close = close
            return result

        factor, length = _number(args[3]), args[4]
        if (type(length) is not int or not 1 <= length <= _MAX_LENGTH
                or self._length not in (None, length)):
            raise ValueError("invalid or unsupported changing ATR length")

        self._length = length
        self._previous_close = close
        tr = _true_range(high, low, previous, True)
        if tr is not None:
            if self._atr is None:
                self._seed.append(tr)
                if len(self._seed) == length:
                    self._atr = fsum(self._seed) / length
                    self._seed.clear()
            else:
                alpha = 1 / length
                self._atr = alpha * tr + (1 - alpha) * self._atr
        if self._atr is None or None in (high, low, close, factor):
            return None, self._direction

        mid = (high + low) / 2
        upper, lower = mid + factor * self._atr, mid - factor * self._atr
        old_upper, old_lower = self._upper, self._lower
        if old_upper is not None:
            if upper >= old_upper and (previous is None or previous <= old_upper):
                upper = old_upper
            if lower <= old_lower and (previous is None or previous >= old_lower):
                lower = old_lower
            # Test the previous line rather than previous direction: both
            # previous bands can be equal (e.g., factor=0).
            if self._line == old_upper:
                self._direction = -1 if close > upper else 1
            else:
                self._direction = 1 if close < lower else -1
        self._upper, self._lower = upper, lower
        self._line = lower if self._direction == -1 else upper
        return self._line, self._direction


class MACDCall:
    def __init__(self):
        from pine_ta import TACall
        self.fast=TACall("ema")
        self.slow=TACall("ema")
        self.line=TACall("ema")

    def update(self,*args):
        if len(args)!=4:
            raise ValueError("ta.macd requires source, fast, slow and signal lengths")
        value,fast,slow,signal=args
        a=self.fast.update(value,fast)
        b=self.slow.update(value,slow)
        delta=None if a is None or b is None else a-b
        mid=self.line.update(delta,signal)
        return delta,mid,None if delta is None or mid is None else delta-mid


DYNAMIC_EXTREMA=frozenset({"highest","lowest","highestbars","lowestbars"})

class DynamicExtremaCall:
    """Bounded active-call observations; ties use most recent non-missing sample."""
    def __init__(self,name):
        self.name=name
        self.values=TAScalarWindow(maxlen=5000)

    def update(self,*args):
        if len(args)!=2 or type(args[1]) is not int or not 1<=args[1]<=5000:
            raise ValueError("invalid dynamic extrema length")
        sample=_number(args[0]);length=args[1]
        self.values.append(sample)
        if len(self.values)<length:
            return None
        return recent_extrema(self.values, length, self.name.startswith("highest"),
                              self.name.endswith("bars"))


DYNAMIC_PIVOTS=frozenset({"pivothigh","pivotlow"})


class DynamicPivotCall:
    """Variable confirmation widths over admitted call-site observations."""
    def __init__(self,name):
        self.name=name
        self.values=TAScalarWindow(maxlen=5001)

    def update(self,*args):
        if len(args)!=3 or any(type(v) is not int or v<0 for v in args[1:]) or sum(args[1:])>5000:
            raise ValueError("dynamic pivot strengths must be nonnegative integers with combined span <= 5000")
        sample,left,right=args
        self.values.append(_number(sample))
        width=left+right+1
        if len(self.values)<width:
            return None
        window=tuple(islice(reversed(self.values),width))[::-1]
        return pivot_value(window,left,right,self.name=="pivothigh")


DYNAMIC_MOMENTUM = frozenset({"mom", "roc"})


class DynamicMomentumCall:
    """A variable offset into the admitted observations of this call site.

    Missing samples still occupy their original positions. Realtime restore
    uses the same certified scalar history as the other bounded TA kernels.
    """
    def __init__(self, name):
        self.name = name
        self.values = TAScalarWindow(maxlen=5000)

    def update(self, *args):
        if len(args) != 2 or type(args[1]) is not int or not 1 <= args[1] <= 5000:
            raise ValueError("dynamic momentum length must be an integer in [1,5000]")
        current, length = _number(args[0]), args[1]
        prior = self.values[-length] if len(self.values) >= length else None
        self.values.append(current)
        if current is None or prior is None:
            return None
        change = current - prior
        if self.name == "mom":
            return change if isfinite(change) else None
        if prior == 0:
            return None
        value = 100 * (change / prior)
        return value if isfinite(value) else None


def make_ta_call(name, *, dynamic=False):
    from pine_ta_statistics import TA_STATISTICS_NAMES, TAStatisticsCall
    if name in DYNAMIC_MOMENTUM and dynamic:
        return DynamicMomentumCall(name)
    if name in TA_STATISTICS_NAMES:
        return TAStatisticsCall(name,dynamic=dynamic)
    if name=="macd":
        return MACDCall()
    if name in DYNAMIC_EXTREMA and dynamic:
        return DynamicExtremaCall(name)
    if name in DYNAMIC_PIVOTS and dynamic:
        return DynamicPivotCall(name)
    if name in TA_EXTENDED_NAMES:
        return TAExtendedCall(name)
    from pine_ta import TACall
    return TACall(name)
