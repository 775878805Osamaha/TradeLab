"""Streaming numerical kernels for a deliberately bounded Pine TA subset.

One instance per call site, per execution context. The caller owns evaluation
timing, implicit series arguments, and realtime rollback (instances can be
deep-copied). Do not call twice on one tick. All lengths are fixed; dynamic
Pine lengths, missing pivot-window values, and vendor tie/gap details have
not been verified. Documentation: TradingView Pine Script v6 reference.
"""
from collections import deque
from copy import deepcopy
from itertools import islice
from math import fsum, isfinite


_ARITY = {
    "sma": (2,), "ema": (2,), "rma": (2,), "rsi": (2,), "atr": (4,),
    "highest": (2,), "lowest": (2,), "highestbars": (2,), "lowestbars": (2,),
    "pivothigh": (3,), "pivotlow": (3,), "change": (1, 2), "mom": (2,), "roc": (2,),
    "crossover": (2,), "crossunder": (2,), "cross": (2,),
}
TA_NAMES = frozenset(_ARITY)
_MAX_LOOKBACK = 10_000
_native_recent_extrema = None  # Only installed by an isolated explicit experiment.


def recent_extrema(window, length, high, report_offset, *, fixed=False):
    native = _native_recent_extrema
    if native is not None and (not fixed or len(window) == length):
        best = native(window, length, high, report_offset)
        if best is not NotImplemented:
            return best
    source = reversed(window)
    if not fixed:
        source = islice(source, length)
    values = ((value, -offset) for offset, value in enumerate(source) if value is not None)
    choose = max if high else min
    best = choose(values, key=lambda pair: pair[0], default=None)
    return None if best is None else best[1 if report_offset else 0]



def _sample(value, *, allow_bool=False):
    if value is None or (allow_bool and type(value) is bool):
        return value
    if type(value) not in (int, float) or not isfinite(value):
        raise ValueError("TA sample must be finite numeric, None, or supported bool")
    return value


class _Average:
    def __init__(self, kind, length):
        self.kind, self.length = kind, length
        self.window = deque(maxlen=length)
        self.result = None

    def __deepcopy__(self, memo):
        # The rolling window contains only validated scalar samples. Keep it
        # independent without the generic per-item reconstruction protocol.
        clone = object.__new__(type(self))
        memo[id(self)] = clone
        if type(self) is _Average and self.__dict__.keys() == {"kind", "length", "window", "result"}:
            clone.__dict__ = self.__dict__.copy()
            clone.window = self.window.copy()
        else:
            clone.__dict__ = deepcopy(self.__dict__, memo)
        return clone

    def add(self, sample):
        if sample is None:
            return self.result
        if self.kind == "sma" or (self.kind == "rma" and self.result is None):
            self.window.append(sample)
            if len(self.window) == self.length:
                self.result = fsum(self.window) / self.length
        elif self.result is None:
            self.result = float(sample)
        else:
            alpha = (2 / (self.length + 1)) if self.kind == "ema" else (1 / self.length)
            self.result = alpha * sample + (1 - alpha) * self.result
        return self.result


def pivot_value(values, left, right, high):
    """Shared narrow local tie/missing policy on exactly one causal window."""
    if None in values:
        return None
    center=values[left]
    if high:
        matches=all(v<=center for v in values[:left]) and all(v<center for v in values[left+1:])
    else:
        matches=all(v>=center for v in values[:left]) and all(v>center for v in values[left+1:])
    return center if matches else None


class TACall:
    """Call-site state, with `update(*args)` accepting explicit positional inputs.

    Extrema require full bar-window warm-up, ignore gaps within that window,
    and return the most recent occurrence on a tie (zero/negative bar offset).
    Pivots require a contiguous confirmation window, taking the newest equal
    extremum, and emit only on the confirmation bar. All-flat RSI returns na.
    These conventions are regression-tested, not native parity attestations.
    """
    def __init__(self, name):
        if name not in TA_NAMES:
            raise ValueError(f"unsupported TA kernel: {name}")
        self.name = name
        self._widths = None
        self._values = None
        self._average = self._loss_average = None
        self._previous = None

    def __deepcopy__(self, memo):
        clone = object.__new__(type(self))
        memo[id(self)] = clone
        expected = {"name", "_widths", "_values", "_average", "_loss_average", "_previous"}
        if type(self) is TACall and self.__dict__.keys() == expected:
            clone.__dict__ = self.__dict__.copy()
            if self._values is not None:
                clone._values = self._values.copy()
            clone._average = deepcopy(self._average, memo)
            clone._loss_average = deepcopy(self._loss_average, memo)
        else:
            clone.__dict__ = deepcopy(self.__dict__, memo)
        return clone

    def _configure(self, capacities, *, allow_zero=False, window=None):
        minimum = 0 if allow_zero else 1
        if any(type(n) is not int or n < minimum or n > _MAX_LOOKBACK for n in capacities):
            raise ValueError("invalid or unsupported TA lookback")
        if self._widths is None:
            self._widths = capacities
            if window is not None:
                self._values = deque(maxlen=window)
        elif self._widths != capacities:
            raise ValueError("dynamic TA lookbacks not supported")

    def update(self, *args):
        name = self.name
        if len(args) not in _ARITY[name]:
            raise ValueError(f"wrong arity for ta.{name}")

        if name in {"sma", "ema", "rma", "atr", "rsi"}:
            length = args[-1]
            if name == "atr":
                high, low, close = map(_sample, args[:3])
                if high is not None and low is not None and high < low:
                    raise ValueError("high below low")
            else:
                value = _sample(args[0])
            self._configure((length,))
            if self._average is None:
                kind = "rma" if name in {"atr", "rsi"} else name
                self._average = _Average(kind, length)
            if name == "atr":
                previous, self._previous = self._previous, close
                diff = None
                if high is not None and low is not None:
                    diff = high - low if previous is None else max(
                        high - low, abs(high - previous), abs(low - previous))
                return self._average.add(diff)
            if name == "rsi":
                if self._loss_average is None:
                    self._loss_average = _Average("rma", length)
                old = self._previous
                if value is not None:
                    self._previous = value
                delta = None if old is None or value is None else value - old
                gain = self._average.add(None if delta is None else max(delta, 0))
                loss = self._loss_average.add(None if delta is None else max(-delta, 0))
                if gain is None or loss is None or (gain == 0 and loss == 0):
                    return None
                if loss == 0:
                    return 100.0
                return 100 * gain / (gain + loss)
            return self._average.add(value)

        if name in {"cross", "crossover", "crossunder"}:
            a, b = map(_sample, args)
            previous, self._previous = self._previous, (a, b)
            if previous is None or any(v is None for v in (*previous, a, b)):
                return False
            up = a > b and previous[0] <= previous[1]
            down = a < b and previous[0] >= previous[1]
            return up if name == "crossover" else down if name == "crossunder" else up or down

        sample = _sample(args[0], allow_bool=name == "change")
        if name.startswith("pivot"):
            left, right = args[1:]
            self._configure((left, right), allow_zero=True,
                            window=left + right + 1 if type(left) is type(right) is int else None)
            self._values.append(sample)
            if len(self._values) < self._values.maxlen:
                return None
            return pivot_value(tuple(self._values),left,right,name=="pivothigh")

        length = args[1] if len(args) == 2 else 1
        if name in {"change", "mom", "roc"}:
            self._configure((length,), window=length + 1 if type(length) is int else None)
            self._values.append(sample)
            if len(self._values) <= length or sample is None or self._values[0] is None:
                return None
            if type(sample) is bool or type(self._values[0]) is bool:
                if type(sample) is not type(self._values[0]):
                    raise ValueError("change input cannot mix boolean and numeric")
                return self._values[0] != sample
            prior = self._values[0]
            if name == "roc":
                if prior == 0:
                    return None
                result = 100.0 * (sample - prior) / prior
                return result if math.isfinite(result) else None
            return sample - prior

        self._configure((length,), window=length)
        self._values.append(sample)
        if len(self._values) < length:
            return None
        return recent_extrema(self._values, length, name.startswith("highest"), name.endswith("bars"), fixed=True)
