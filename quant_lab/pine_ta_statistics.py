"""Bounded, copyable Pine TA numerical kernels (no model or network access).

See https://www.tradingview.com/pine-script-reference/v6/ and TradingView's
Directional Movement article. Fixed lengths except bounded dynamic mode and stochastic.
Sparse DMI and degenerate regression behavior are explicitly defined below,
not native-verified.
"""
from collections import Counter, deque
from fractions import Fraction
from itertools import islice
from math import exp, floor, frexp, fsum, isfinite, ldexp, sqrt
from sys import float_info

from pine_ta import _Average
from pine_ta_window import TAScalarWindow


# Registered dispersion functions always yield one float or a missing sample,
# unlike the tuple-returning bands and the source-typed mode/range overloads.
TA_DISPERSION_ARITIES = {"stdev": (2, 3), "variance": (2, 3), "dev": (2,), "bbw": (3,)}
TA_STATISTICS_NAMES = frozenset(TA_DISPERSION_ARITIES) | frozenset({"dmi", "bb", "wma", "roc", "linreg", "correlation", "cci", "wpr", "alma", "swma", "tsi", "cmo", "kc", "kcw", "range", "cog", "percentile_nearest_rank", "percentile_linear_interpolation", "mode", "stoch", "rci", "percentrank"})
_MAX_LENGTH = 10_000
_MAX_DYNAMIC_MODE_LENGTH = 5_000


def _number(x):
    if x is None:
        return None
    if type(x) not in (float, int) or not isfinite(x):
        raise ValueError("expected finite numeric sample or None")
    return x


def _centered_unit_axis(values):
    anchor=values[0]
    shifted=[value-anchor for value in values]
    try:
        representable=all(map(isfinite,shifted))
    except OverflowError:
        representable=False
    if not representable:
        # Opposite large finite observations can overflow subtraction.
        scale=max(map(abs,values))
        shifted=[value/scale-anchor/scale for value in values]
    stretch=max(map(abs,shifted))
    if stretch==0:
        return None
    normalized=[value/stretch for value in shifted]
    mean=fsum(normalized)/len(normalized)
    return [value-mean for value in normalized]


def _pearson(pairs):
    left,right=zip(*pairs)
    a,b=_centered_unit_axis(left),_centered_unit_axis(right)
    if a is None or b is None:
        return None
    denom=sqrt(fsum(x*x for x in a)*fsum(y*y for y in b))
    if not denom:
        return None
    return max(-1.0,min(1.0,fsum(x*y for x,y in zip(a,b))/denom))


def _rank_correlation_index(window):
    # TradingView's RCI is Pearson correlation of the centered time ranks
    # and average tied price ranks, not the no-ties rank-difference shortcut.
    n = len(window)
    if n < 2 or None in window:
        return None
    values = tuple(window)  # O(1) indexing; never sort through deque indexes.
    order = sorted(range(n), key=values.__getitem__)
    numerator = rank_squares = 0
    start = 0
    while start < n:
        end = start + 1
        while end < n and values[order[start]] == values[order[end]]:
            end += 1
        # Doubled, centered midrank and time ranks are exact integers.
        rank = start + end - n
        rank_squares += (end - start) * rank * rank
        numerator += rank * sum(2 * order[i] - n + 1 for i in range(start, end))
        start = end
    if not rank_squares:
        return None
    time_squares = n * (n * n - 1) // 3
    result = 100.0 * (numerator / sqrt(time_squares * rank_squares))
    return max(-100.0, min(100.0, result))


def _rescale_finite(value, exponent):
    try:
        result = ldexp(value, exponent)
    except OverflowError:
        return None
    return result if isfinite(result) else None


def _extreme_dispersion(name, window, setting, divisor):
    # IEEE binary scaling keeps the relative window, including subnormal
    # markets. Calculate SD before restoring units: variance can be outside
    # float range even though SD, bands and dimensionless width are finite.
    exponent = frexp(max(map(abs, window)))[1]
    normalized = [ldexp(value, -exponent) for value in window]
    anchor = normalized[0]
    shifted = [value - anchor for value in normalized]
    center = fsum(shifted) / len(window)
    mean = fsum(normalized) / len(window)
    if name == "dev":
        deviation = fsum(abs(x - center) for x in shifted) / len(window)
        return _rescale_finite(deviation, exponent)
    if setting is None:
        return (_rescale_finite(mean, exponent), None, None) if name == "bb" else None
    variance = fsum((x - center) ** 2 for x in shifted) / divisor
    if name == "variance":
        return _rescale_finite(variance, 2 * exponent)
    deviation = sqrt(variance)
    if name == "stdev":
        return _rescale_finite(deviation, exponent)
    distance = setting * deviation
    if name == "bbw":
        if not mean:
            return None
        ratio = (distance / mean) * 2
        return ratio if isfinite(ratio) else None
    return tuple(_rescale_finite(x, exponent) for x in
                 (mean, mean + distance, mean - distance))


def _dispersion(name, window, setting):
    length = len(window)
    divisor = length - (setting is False)
    if not divisor:
        return None
    try:
        mean = fsum(window) / length
        if name == "dev":
            deviation = fsum(abs(x - mean) for x in window) / length
            return deviation if isfinite(deviation) else _extreme_dispersion(name, window, setting, divisor)
        if setting is None:
            return (mean, None, None) if name == "bb" else None
        variance = fsum((x - mean) ** 2 for x in window) / divisor
        if variance >= float_info.min or all(x == window[0] for x in window):
            if name in {"bb", "bbw"}:
                distance = setting * sqrt(variance)
                upper, lower = mean + distance, mean - distance
                if name == "bbw":
                    if not mean:
                        return None
                    width = (upper - lower) / mean
                    if isfinite(width):
                        return width
                elif isfinite(upper) and isfinite(lower):
                    return mean, upper, lower
            elif isfinite(variance):
                return sqrt(variance) if name == "stdev" else variance
    except OverflowError:
        pass
    return _extreme_dispersion(name, window, setting, divisor)


class _Wilder:
    def __init__(self, length):
        self.length = length
        self.seed = []
        self.value = None

    def push(self, value):
        if value is None:
            return self.value
        if self.value is None:
            self.seed.append(value)
            if len(self.seed) == self.length:
                self.value = fsum(self.seed) / self.length
                self.seed.clear()
        else:
            self.value += (value - self.value) / self.length
        return self.value


class TAStatisticsCall:
    """One independent call-site instance; clone for provisional-bar rollback.

    DMI takes explicit high, low, close, DI length, ADX smoothing length.
    DMI uses strict directional comparisons, skipping first/insufficient
    adjacent rows and retaining the last defined DI on zero TR (fixnan).
    ADX is the Wilder average of 100*|DI+−DI−|/(DI++DI−).
    Stdev/variance, BB, BB width, mean deviation, and WMA use the last length non-NA observations.
    Range and COG use the last length valid samples in this local profile.
    ROC and linreg retain positional slots rather than dropping missing bars.
    ALMA and SWMA need every positional sample in their window.
    CCI admits nonmissing samples but makes no observation on a missing
    current source. Williams %R requires complete admitted HLC. Both return
    undefined on a flat denominator, without substituting a signal.
    Correlation uses only complete pairs in its fixed window; this missing
    observation policy is a local profile, not sparse-session native parity.
    """
    def __init__(self, name, *, dynamic=False):
        if name not in TA_STATISTICS_NAMES:
            raise ValueError(f"unsupported statistics kernel: {name}")
        self.name = name
        self._sizes = () if name in {"mode", "stoch"} and dynamic else None
        self._window = None
        self._smoothers = None
        self._previous = (None, None, None)
        self._di = (None, None)

    def _lengths(self, sizes):
        if any(type(n) is not int or not 1 <= n <= _MAX_LENGTH for n in sizes):
            raise ValueError("invalid or unsupported lookback")
        if self._sizes not in (None, sizes):
            raise ValueError("dynamic lengths not supported")
        self._sizes = sizes

    def _dmi(self, args):
        high, low, close = map(_number, args[:3])
        if high is not None and low is not None and high < low:
            raise ValueError("high below low")
        di_length, adx_length = args[3:]
        self._lengths((di_length, adx_length))
        if self._smoothers is None:
            self._smoothers = (*(_Wilder(di_length) for _ in range(3)), _Wilder(adx_length))
        tr_rma, pos_rma, neg_rma, dx_rma = self._smoothers
        previous = self._previous
        self._previous = (high, low, close)
        if None in (high, low, *previous):
            return (*self._di, dx_rma.value)
        prior_high, prior_low, prior_close = previous
        up, down = high - prior_high, prior_low - low
        tr = tr_rma.push(max(high - low, abs(high - prior_close), abs(low - prior_close)))
        pos = pos_rma.push(up if up > 0 and up > down else 0)
        neg = neg_rma.push(down if down > 0 and down > up else 0)
        if tr:
            self._di = (100 * pos / tr, 100 * neg / tr)
        plus, minus = self._di
        if plus is not None:
            total = plus + minus
            dx_rma.push(100 * (abs(plus - minus) / total) if total else 0.0)
        return plus, minus, dx_rma.value

    def _smooth(self, args):
        value = _number(args[0])
        if self.name == "swma":
            length = 4
        else:
            length = args[1]
            offset, sigma = map(_number, args[2:4])
            rounded = args[4] if len(args) == 5 else False
            if (offset is None or not 0 <= offset <= 1 or sigma is None or sigma <= 0
                    or type(rounded) is not bool):
                raise ValueError("ALMA requires offset [0,1], positive sigma and boolean floor")
        self._lengths((length,))
        if self._window is None:
            self._window = deque(maxlen=length)
        self._window.append(value)
        if len(self._window) < length or None in self._window:
            return None
        if self.name == "swma":
            return fsum(sample * (weight / 6) for sample, weight in zip(self._window, (1, 2, 2, 1)))
        center = offset * (length - 1)
        if rounded:
            center = floor(center)
        distance = [(i - center) ** 2 for i in range(length)]
        best = min(distance)
        ratio = sigma / length
        # Remove the common closest-sample exponent before computing weights.
        # This prevents every exponent underflowing at a large positive sigma.
        weights = []
        for d in distance:
            z = sqrt(d - best) * ratio
            weights.append(exp(-0.5 * z * z))
        total = fsum(weights)
        return fsum(sample * (weight / total) for sample, weight in zip(self._window, weights))

    def _tsi(self, args):
        current = _number(args[0])
        short, long = args[1:]
        self._lengths((short, long))
        prior = self._previous[0]
        if current is None or prior is None:
            self._previous = (current, None, None)
            return None
        delta = current - prior
        if not isfinite(delta):
            raise ValueError("TSI price change must be finite")
        self._previous = (current, None, None)
        if self._smoothers is None:
            self._smoothers = tuple(_Average("ema", n) for n in (long, short, long, short))
        signed_long, signed_short, absolute_long, absolute_short = self._smoothers
        signed = signed_short.add(signed_long.add(delta))
        absolute = absolute_short.add(absolute_long.add(abs(delta)))
        if not isfinite(signed) or not isfinite(absolute):
            raise ValueError("TSI smoothing outside finite range")
        if not absolute:
            return None
        return max(-1.0, min(1.0, signed / absolute))

    def _cmo(self, args):
        value = _number(args[0])
        length = args[1]
        self._lengths((length,))
        if self._window is None:
            self._window = deque(maxlen=length + 1)
        self._window.append(value)
        if len(self._window) < length + 1 or None in self._window:
            return None
        changes = [b - a for a, b in zip(self._window, islice(self._window, 1, None))]
        try:
            finite = all(map(isfinite, changes))
        except OverflowError:
            finite = False
        if not finite:
            # Scale the whole window only when extreme finite inputs make
            # raw deltas unrepresentable. Ordinary exact integers stay intact.
            unit = max(map(abs, self._window))
            changes = [b / unit - a / unit
                       for a, b in zip(self._window, islice(self._window, 1, None))]
        scale = max(map(abs, changes))
        if not scale:
            return None
        shifts = [change / scale for change in changes]
        ratio = fsum(shifts) / fsum(map(abs, shifts))
        return 100 * max(-1.0, min(1.0, ratio))

    def _keltner(self, args):
        source = _number(args[0])
        length = args[1]
        multiplier, span = map(_number, args[2:4])
        if span is not None and span < 0:
            raise ValueError("Keltner range cannot be negative")
        self._lengths((length,))
        if self._smoothers is None:
            self._smoothers = _Average("ema",length), _Average("ema",length)
        mid, size = self._smoothers
        basis, bandwidth = mid.add(source), size.add(span)
        if basis is None or bandwidth is None or multiplier is None:
            return (basis,None,None) if self.name=="kc" else None
        distance=bandwidth*multiplier
        upper,lower=basis+distance,basis-distance
        if not all(map(isfinite,(basis,upper,lower))):
            raise ValueError("Keltner envelope result must be finite")
        if self.name=="kc":
            return basis,upper,lower
        if not basis:
            return None
        width=(upper-lower)/basis
        if not isfinite(width):
            raise ValueError("Keltner width result must be finite")
        return width

    def _mode(self, source, length):
        value = _number(source)
        if self._sizes == ():
            if type(length) is not int or not 1 <= length <= _MAX_DYNAMIC_MODE_LENGTH:
                raise ValueError("dynamic mode length must be an integer in [1, 5000]")
            capacity = _MAX_DYNAMIC_MODE_LENGTH
        else:
            self._lengths((length,))
            capacity = length
        if self._window is None:
            self._window = TAScalarWindow(maxlen=capacity)
        if value is not None:
            self._window.append(value)
        if len(self._window) < length:
            return None
        # Compare the admitted numbers themselves (no price rounding/bins).
        # Pine chooses the smallest observation among equally frequent modes.
        counts = Counter(islice(reversed(self._window), length))
        return min(counts, key=lambda sample: (-counts[sample], sample))

    def _stochastic(self, source, peak, valley, period):
        source, peak, valley = map(_number, (source, peak, valley))
        if self._sizes == ():
            if type(period) is not int or not 1 <= period <= _MAX_DYNAMIC_MODE_LENGTH:
                raise ValueError("dynamic stochastic period must be an integer in [1, 5000]")
            capacity = _MAX_DYNAMIC_MODE_LENGTH
        else:
            self._lengths((period,))
            capacity = period
        if self._window is None:
            self._window = deque(maxlen=capacity)
        self._window.append((peak, valley))
        # Match the engine's causal extrema warm-up: full positional window,
        # omit missing extrema without moving their bars forward. No signal
        # is substituted for an absent source or flat/undefined range.
        if source is None or len(self._window) < period:
            return None
        high = low = None
        for upper, lower in islice(reversed(self._window), period):
            if upper is not None and (high is None or upper > high):
                high = upper
            if lower is not None and (low is None or lower < low):
                low = lower
        if high is None or low is None or high <= low:
            return None
        span, delta = high-low, source-low
        if not isfinite(span) or not isfinite(delta):
            # Normalize finite inputs before subtracting opposite extremes.
            exponent = frexp(max(abs(high), abs(low), abs(source)))[1]
            scaled_high, scaled_low, scaled_source = (ldexp(x,-exponent) for x in (high,low,source))
            span, delta = scaled_high-scaled_low, scaled_source-scaled_low
            if not span:
                return None
        result = (delta/span)*100.0
        return result if isfinite(result) else None

    def update(self, *args):
        name = self.name
        arity = {**TA_DISPERSION_ARITIES, "dmi": (5,), "bb": (3,),
                 "linreg": (3,), "wma": (2,), "roc": (2,), "correlation": (3,), "cci": (2,), "wpr": (4,), "alma": (4, 5), "swma": (1,), "tsi": (3,), "cmo": (2,), "kc": (4,), "kcw": (4,), "range": (2,), "cog": (2,),
                 "percentile_nearest_rank": (3,), "percentile_linear_interpolation": (3,), "mode": (2,), "stoch": (4,), "rci": (2,),
                 "percentrank": (2,)}
        if len(args) not in arity[name]:
            raise ValueError(f"wrong arity for ta.{name}")
        if name == "mode":
            return self._mode(*args)
        if name == "stoch":
            return self._stochastic(*args)
        if name in {"kc", "kcw"}:
            return self._keltner(args)
        if name == "cmo":
            return self._cmo(args)
        if name == "tsi":
            return self._tsi(args)
        if name in {"alma", "swma"}:
            return self._smooth(args)
        if name == "dmi":
            return self._dmi(args)
        if name == "wpr":
            high, low, close = map(_number, args[:3])
            length = args[3]
            self._lengths((length,))
            if None in (low, high, close) or not low <= close <= high:
                raise ValueError("Williams %R requires a complete admitted HLC")
            if self._window is None:
                self._window = deque(maxlen=length)
            self._window.append((high, low))
            if len(self._window) < length:
                return None
            highest = max(h for h, _ in self._window)
            lowest = min(l for _, l in self._window)
            if highest == lowest:
                return None
            span = highest - lowest
            if not isfinite(span):
                # Ratios are invariant to a shared positive scale. Divide
                # before subtracting if the raw finite extremes overflow.
                scale = max(abs(highest), abs(lowest))
                highest, lowest, close = highest / scale, lowest / scale, close / scale
                span = highest - lowest
            return -100 * ((highest - close) / span)
        if name == "percentrank":
            current, length = _number(args[0]), args[1]
            self._lengths((length,))
            if self._window is None:
                self._window = deque(maxlen=length)
            previous = self._window
            result = None
            # The rank compares against the preceding window, not a sample
            # of itself. Missing values occupy their real bar positions.
            if current is not None and len(previous) == length and None not in previous:
                result = sum(other <= current for other in previous) * 100.0 / length
            previous.append(current)
            return result
        if name == "rci":
            value, length = _number(args[0]), args[1]
            self._lengths((length,))
            if self._window is None:
                self._window = deque(maxlen=length)
            # No inferred or forward-filled ranks for sparse source bars.
            self._window.append(value)
            return _rank_correlation_index(self._window) if len(self._window) == length else None
        if name == "percentile_linear_interpolation":
            value = _number(args[0])
            length = args[1]
            percentage = _number(args[2])
            if percentage is not None and not 0 <= percentage <= 100:
                raise ValueError("linear percentile percentage must be in [0, 100]")
            self._lengths((length,))
            if self._window is None:
                self._window = deque(maxlen=length)
            # Unlike nearest rank, a missing bar remains in this lookback.
            self._window.append(value)
            if percentage is None or len(self._window) != length or None in self._window:
                return None
            ordered = sorted(self._window)
            if percentage == 0:
                return float(ordered[0])
            if percentage == 100:
                return float(ordered[-1])
            numerator, denominator = percentage.as_integer_ratio()
            divisor = 100 * denominator
            lo, weight = divmod((length - 1) * numerator, divisor)
            if not weight:
                return float(ordered[lo])
            # A convex combination can be finite even when hi - lo overflows.
            return float((Fraction(ordered[lo]) * (divisor - weight)
                          + Fraction(ordered[lo + 1]) * weight) / divisor)
        if name == "percentile_nearest_rank":
            value = _number(args[0])
            length = args[1]
            percentage = _number(args[2])
            if percentage is not None and not 0 <= percentage <= 100:
                raise ValueError("nearest-rank percentage must be in [0, 100]")
            self._lengths((length,))
            if self._window is None:
                self._window = deque(maxlen=length)
            if value is not None:
                self._window.append(value)
            if percentage is None or len(self._window) != length:
                return None
            if percentage == 0:
                return float(min(self._window))
            if percentage == 100:
                return float(max(self._window))
            # Ceil the represented percentage without rounding across a rank
            # boundary while multiplying and dividing a binary float.
            numerator, denominator = percentage.as_integer_ratio()
            divisor = 100 * denominator
            rank = (numerator * length + divisor - 1) // divisor
            return float(sorted(self._window)[rank - 1])
        if name == "correlation":
            a,b=map(_number,args[:2])
            length=args[2]
            self._lengths((length,))
            if self._window is None:
                self._window=deque(maxlen=length)
            if a is not None and b is not None:
                self._window.append((a,b))
            if length<2 or len(self._window)<length:
                return None
            return _pearson(self._window)
        value = _number(args[0])
        length = args[1]
        setting = args[2] if len(args) == 3 else True
        if name in {"stdev", "variance"} and type(setting) is not bool:
            raise ValueError("biased must be bool")
        if name in {"bb", "bbw"}:
            setting = _number(setting)
        if name == "linreg" and (type(setting) is not int or abs(setting) > _MAX_LENGTH):
            raise ValueError("invalid regression offset")
        self._lengths((length,))
        if self._window is None:
            self._window = deque(maxlen=length + (name == "roc"))
        if value is not None or name in {"linreg", "roc"}:
            self._window.append(value)
        window = self._window
        if len(window) < window.maxlen:
            return (None, None, None) if name == "bb" else None
        if name == "roc":
            lag = window[0]
            return None if not lag or value is None else 100 * ((value - lag) / lag)
        if name == "cci":
            if value is None:
                return None
            centered = _centered_unit_axis(window)
            if centered is None:
                return None
            deviation = fsum(map(abs, centered)) / length
            return centered[-1] / (.015 * deviation)
        if name == "range":
            span = max(window) - min(window)
            # Keep integer arithmetic exact; a float overflow is not a signal.
            return span if type(span) is int or isfinite(span) else None
        if name == "cog":
            scale = max(map(abs, window))
            if not scale:
                return None
            if all(type(sample) is int for sample in window):
                denominator = sum(window)
                numerator = sum(i * sample for i, sample in enumerate(reversed(window), 1))
            else:
                weights = tuple(sample / scale for sample in reversed(window))
                denominator = fsum(weights)
                numerator = fsum(i * sample for i, sample in enumerate(weights, 1))
            if not denominator:
                return None
            result = -numerator / denominator
            return result if isfinite(result) else None
        if name == "wma":
            return fsum(i * x for i, x in enumerate(window, 1)) / (length * (length + 1) / 2)
        if name == "linreg" and (length < 2 or None in window):
            return None
        if name == "linreg":
            mean = fsum(window) / length
            center = (length - 1) / 2
            x_var = length * (length * length - 1) / 12
            slope = fsum((i - center) * (x - mean) for i, x in enumerate(window)) / x_var
            return mean + slope * (center - setting)
        return _dispersion(name, window, setting)
