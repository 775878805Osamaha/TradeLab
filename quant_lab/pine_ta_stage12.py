"""Pine v6 weighted/money-flow kernels; runtime must provide context volume.

One stateful instance per call site. A deepcopy is a provisional-bar
checkpoint, not a second execution of the call. Missing samples use None.
The maturity and known native-evidence gaps are documented in
pine/PINE_V6_TA_STAGE12.md.
"""
from collections import deque
from math import fsum, isfinite, isqrt, sqrt, ulp


TA_STAGE12_NAMES = frozenset({"vwma", "hma", "mfi", "vwap"})
_MAX_LENGTH = 10_000


def _number(value):
    if value is None:
        return None
    if type(value) not in (int, float) or not isfinite(value):
        raise ValueError("expected finite numeric sample or None")
    return value


def _wma(window):
    n = window.maxlen
    if len(window) < n:
        return None
    return fsum(i * value for i, value in enumerate(window, 1)) / (n * (n + 1) / 2)


class TAStage12Call:
    """Fixed-length VWMA/HMA/MFI and explicitly anchored VWAP.

    update(source,length,volume): VWMA or MFI.
    update(source,length): HMA.
    update(source,anchor,volume[,stdev_mult]): anchored VWAP or 3-tuple.
    """

    def __init__(self, name):
        if name not in TA_STAGE12_NAMES:
            raise ValueError(f"unsupported weighted TA kernel: {name}")
        self.name = name
        self._length = None
        self._window = self._volume_window = self._half = self._smooth = None
        self._previous = None
        self._bands = None
        self._anchored = False
        self._weight = self._mean = self._m2 = 0.0
        self._price_mass = self._square_mass = 0.0
        self._samples = 0

    def update(self, *args):
        name = self.name
        arities = {"hma": (2,), "vwma": (3,), "mfi": (3,), "vwap": (3, 4)}
        if len(args) not in arities[name]:
            raise ValueError(f"wrong arity for ta.{name}")
        source = _number(args[0])
        volume = _number(args[2]) if len(args) >= 3 else None
        if volume is not None and volume < 0:
            raise ValueError("volume must be nonnegative")
        if name == "vwap":
            return self._vwap(source, args[1], volume, args[3:])
        length = args[1]
        if (type(length) is not int or not 1 <= length <= _MAX_LENGTH
                or self._length not in (None, length)):
            raise ValueError("invalid or unsupported changing lookback")
        if self._length is None:
            self._length = length
            self._window = deque(maxlen=length)
            if name == "hma":
                self._half = deque(maxlen=max(1, length // 2))
                self._smooth = deque(maxlen=isqrt(length))
            elif name == "vwma":
                self._volume_window = deque(maxlen=length)

        if name == "hma":
            if source is None:
                # The inner weighted windows retain the previous source for
                # this position, but the original missing sample cannot emit
                # an intermediate Hull point or final value.
                if self._previous is not None:
                    self._window.append(self._previous)
                    self._half.append(self._previous)
                return None
            self._previous = source
            self._window.append(source)
            self._half.append(source)
            full = _wma(self._window)
            if full is not None:
                self._smooth.append(2 * _wma(self._half) - full)
            return _wma(self._smooth)

        if name == "mfi":
            previous, self._previous = self._previous, source
            if None not in (source, volume):
                flow = source * volume
                # Pine v6 comparisons with a missing operand are false:
                # after a missing prior source, both published ternaries
                # therefore take the (nonmissing) flow product.
                self._window.append((0 if previous is not None and source <= previous else flow,
                                     0 if previous is not None and source >= previous else flow))
        else:
            if volume is not None:
                self._volume_window.append(volume)
                if source is not None:
                    self._window.append(source * volume)
            if len(self._window) < length or len(self._volume_window) < length:
                return None
            divisor = fsum(self._volume_window)
            return fsum(self._window) / divisor if divisor else None

        if len(self._window) < length:
            return None
        first = fsum(p[0] for p in self._window)
        second = fsum(p[1] for p in self._window)
        total = first + second
        return 100 * first / total if total else None

    def _vwap(self, source, anchor, volume, multiplier):
        bands = bool(multiplier)
        if type(anchor) is not bool:
            raise ValueError("VWAP anchor must be bool")
        if self._bands not in (None, bands):
            raise ValueError("VWAP overload cannot change at one call site")
        mult = _number(multiplier[0]) if bands else None
        anchored = self._anchored or anchor
        if anchor:
            weight = mean = m2 = price_mass = square_mass = 0.0
            samples = 0
        else:
            weight, mean, m2 = self._weight, self._mean, self._m2
            price_mass, square_mass, samples = self._price_mass, self._square_mass, self._samples
        if anchored and source is not None and volume:
            if not weight:
                # A single sample has exactly zero central moment. The
                # usual formula can multiply an overflowing product by zero.
                weight, mean = float(volume), mean + float(source)
            else:
                weight += volume
                delta = source - mean
                mean += (volume / weight) * delta
                m2 += volume * delta * (source - mean)
            if not all(map(isfinite, (weight, mean, m2))):
                raise ValueError("VWAP accumulator overflow")
            # Preserve sequential raw moments for the native-evidenced
            # ordinary range and keep central moments as the finite fallback.
            if price_mass is not None:
                try:
                    candidate_mass = price_mass + source * volume
                    price_mass = candidate_mass if isfinite(candidate_mass) else None
                except OverflowError:
                    price_mass = None
            if square_mass is not None:
                try:
                    candidate_square = square_mass + source * source * volume
                    square_mass = candidate_square if isfinite(candidate_square) else None
                except OverflowError:
                    square_mass = None
            # None denotes an unusable raw moment until the next anchor.
            # Unlike infinity it can be stored in a durable checkpoint.
            samples += 1
        if not weight:
            result = (None, None, None) if bands else None
        else:
            basis_raw = None if price_mass is None else price_mass / weight
            basis = basis_raw if basis_raw is not None and isfinite(basis_raw) else mean
            if not bands:
                result = basis
            elif mult is None:
                result = (basis, None, None)
            else:
                square = None if square_mass is None else square_mass / weight
                basis_square = basis * basis
                variance = m2 / weight
                if square is not None and isfinite(square) and isfinite(basis_square):
                    raw_variance = square - basis_square
                    # Prefer the native-observed order only when the
                    # subtraction is safely outside the rounding envelope.
                    roundoff = 8 * samples * ulp(max(abs(square), basis_square))
                    if raw_variance > roundoff:
                        variance = raw_variance
                offset = mult * sqrt(max(0.0, variance))
                upper, lower = basis + offset, basis - offset
                if not all(map(isfinite, (offset, upper, lower))):
                    raise ValueError("VWAP band overflow")
                result = (basis, upper, lower)

        # A rejected observation must not change the checkpoint, anchor, or
        # overload shape. No new persistent fields or budget units are needed.
        self._bands, self._anchored = bands, anchored
        self._weight, self._mean, self._m2 = weight, mean, m2
        self._price_mass, self._square_mass, self._samples = price_mass, square_mass, samples
        return result
