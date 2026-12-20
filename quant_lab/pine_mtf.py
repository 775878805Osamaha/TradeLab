"""Historical alignment of precomputed Pine expression results for fixed UTC bars.

Only closed chart bars and integer-multiple, epoch-aligned intervals are
supported. Callers partition immutable feeds by symbol/timeframe/expression
and evaluate expressions in that requested context before alignment. Sessions,
time zones, calendar bars, provider revisions, and realtime merges are not
modeled. Formula references: TradingView Pine v6 "Other timeframes and data".
"""
from bisect import bisect_left, bisect_right
from dataclasses import dataclass, field


@dataclass(frozen=True)
class TimedValue:
    open_ms: int
    value: object


@dataclass(frozen=True)
class FixedTimeframeFeed:
    interval_ms: int
    samples: tuple[TimedValue, ...]
    _opens: tuple[int, ...] = field(init=False, repr=False, compare=False)

    def __post_init__(self):
        if type(self.interval_ms) is not int or self.interval_ms <= 0:
            raise ValueError("feed interval must be positive integer milliseconds")
        samples = tuple(self.samples)
        opens = []
        for sample in samples:
            if (not isinstance(sample, TimedValue) or type(sample.open_ms) is not int
                    or sample.open_ms % self.interval_ms
                    or (opens and sample.open_ms <= opens[-1])):
                raise ValueError("feed opens must be epoch-aligned and strictly increasing")
            opens.append(sample.open_ms)
        object.__setattr__(self, "samples", samples)
        object.__setattr__(self, "_opens", tuple(opens))

    def _chart_bounds(self, start, interval):
        if (type(interval) is not int or interval <= 0 or type(start) is not int
                or start % interval or max(self.interval_ms, interval) % min(self.interval_ms, interval)):
            raise ValueError("only aligned integer-multiple fixed UTC bars supported")
        return start + interval

    def _indices(self, start, end):
        return bisect_left(self._opens, start), bisect_left(self._opens, end)

    def _value(self, index, offset, field=None):
        index -= offset
        if index < 0:
            return None
        if field == "bar_index":
            return index
        value = self.samples[index].value
        return value if field is None else getattr(value, field)

    def lower_tf(self, chart_open_ms, chart_interval_ms, *, offset=0, field=None):
        """Closed historical intrabars in chronological order; no synthetic fills."""
        end = self._chart_bounds(chart_open_ms, chart_interval_ms)
        if self.interval_ms > chart_interval_ms:
            raise ValueError("lower_tf does not accept a higher timeframe")
        if type(offset) is not int or offset < 0:
            raise ValueError("invalid lower_tf offset")
        i, j = self._indices(chart_open_ms, end)
        return tuple(self._value(k, offset, field) for k in range(i, j))

    def security(self, chart_open_ms, chart_interval_ms, *, gaps="off",
                 lookahead="off", offset=0, allow_future=False, field=None,
                 confirmed_nonaligned=False):
        """One historical value per closed chart bar.

        Offset is in requested *observations* (not chart bars). Higher timeframe
        lookahead_on with no offset is deliberately opt-in and unsuitable for
        research, even on a complete historical archive.
        """
        start = chart_open_ms
        if confirmed_nonaligned:
            # At a straddling 3m/5m edge the executing candle still belongs to
            # its OPEN bucket. Only the previous remote observation can count.
            if (type(chart_interval_ms) is not int or not 0<chart_interval_ms<self.interval_ms
                    or type(start) is not int or start % chart_interval_ms
                    or lookahead!="on" or gaps!="off" or type(offset) is not int or offset<1):
                raise ValueError("nonaligned requests require an already closed HTF offset")
            end=start+chart_interval_ms
        else:
            end = self._chart_bounds(start, chart_interval_ms)
        if gaps not in ("off", "on") or lookahead not in ("off", "on"):
            raise ValueError("unsupported gaps or lookahead")
        if type(offset) is not int or offset < 0 or type(allow_future) is not bool:
            raise ValueError("invalid offset or future exposure policy")

        if self.interval_ms < chart_interval_ms:
            i, j = self._indices(start, end)
            if i == j:
                if gaps == "on" or i == 0:
                    return None
                # Carry the previous nonempty chart bucket's selected intrabar.
                prior_bucket = self._opens[i - 1] // chart_interval_ms * chart_interval_ms
                i, j = self._indices(prior_bucket, prior_bucket + chart_interval_ms)
            return self._value(i if lookahead == "on" else j - 1, offset, field)

        if self.interval_ms > chart_interval_ms and lookahead == "on":
            if not offset and not allow_future:
                raise ValueError("unoffset higher-timeframe lookahead would expose future data")
            bucket = start // self.interval_ms * self.interval_ms
            position = bisect_left(self._opens, bucket)
            if offset:
                # Don't inspect whether the current remote bar exists. Its existence
                # may itself be future information. A fixed-grid boundary can emit
                # the already-closed observation even when this bucket is sparse.
                if gaps == "on" and (start != bucket or position == 0
                                     or self._opens[position - 1] != bucket - self.interval_ms):
                    return None
                return self._value(position, offset, field)
            if gaps == "on" and (start != bucket or position == len(self._opens)
                                 or self._opens[position] != bucket):
                return None
            index = bisect_right(self._opens, bucket) - 1
            return self._value(index, 0, field)

        # Equal timeframe or non-lookahead HTF: only values whose bar has
        # completed by this chart bar's end are eligible. gaps_on means a new
        # remote boundary crosses this chart bar, never arbitrary carry-forward.
        index = bisect_right(self._opens, end - self.interval_ms) - 1
        if gaps == "on" and (index < 0 or self._opens[index] + self.interval_ms <= start):
            return None
        return self._value(index, offset, field)

class IncrementalFixedFeed(FixedTimeframeFeed):
    """Bounded append-only closed evaluation prefix; same alignment implementation."""
    def __init__(self, interval_ms):
        super().__init__(interval_ms, ())
        object.__setattr__(self,"samples",[])
        object.__setattr__(self,"_opens",[])

    def append(self, sample):
        if (not isinstance(sample,TimedValue) or type(sample.open_ms) is not int
                or sample.open_ms % self.interval_ms
                or self._opens and sample.open_ms<=self._opens[-1]):
            raise ValueError("invalid incremental requested observation")
        self.samples.append(sample)
        self._opens.append(sample.open_ms)

