"""Historical Pine alignment using caller-supplied actual exchange bar edges.

The feed's nominal resolution identifies the requested timeframe, never the
closing timestamp. No synthetic records, provider fallback or live merge.
"""
from bisect import bisect_left, bisect_right
from dataclasses import dataclass


@dataclass(frozen=True)
class ObservedValue:
    open_ms: int
    close_ms: int
    value: object


class ObservedTimeframeFeed:
    def __init__(self, interval_ms, samples, *, value_prefix=None):
        if type(interval_ms) is not int or interval_ms <= 0:
            raise ValueError("requested resolution must be a positive integer")
        self.interval_ms = interval_ms
        self.samples = tuple(samples)
        for row in self.samples:
            if (not isinstance(row, ObservedValue) or type(row.open_ms) is not int
                    or type(row.close_ms) is not int or not 0 < row.close_ms-row.open_ms <= interval_ms):
                raise ValueError("invalid observed timeframe edges")
        if any(b.open_ms < a.close_ms for a, b in zip(self.samples,self.samples[1:])):
            raise ValueError("observed bars must be ordered and nonoverlapping")
        self._opens = tuple(row.open_ms for row in self.samples)
        self._closes = tuple(row.close_ms for row in self.samples)
        self._value_prefix = value_prefix

    def projected(self, operation):
        return ObservedTimeframeFeed(self.interval_ms, (
            ObservedValue(row.open_ms,row.close_ms,operation(i,row))
            for i,row in enumerate(self.samples)))

    def calculated(self, values):
        if not isinstance(values,list) or values:
            raise ValueError("expected empty append-only calculated prefix")
        # Share immutable validated timing, even as the child adds results.
        result=object.__new__(type(self))
        result.interval_ms,result.samples=self.interval_ms,self.samples
        result._opens,result._closes=self._opens,self._closes
        result._value_prefix=values
        return result

    def confirmed_lookahead_cutoff(self, start, offset):
        """Actual close of the selected prior requested candle, not this chart close."""
        if type(offset) is not int or offset < 1:
            raise ValueError("confirmed lookahead requires a positive observed offset")
        selected = bisect_right(self._opens, start) - 1 - offset
        return None if selected < 0 else self._closes[selected]

    def diagnostic_cutoff(self, start, default):
        i = bisect_right(self._opens,start)-1
        return self._closes[i] if i>=0 and start < self._closes[i] else default

    def _value(self, index, offset, field=None):
        i=index-offset
        if i<0:
            return None
        if field == "bar_index":
            return i
        if self._value_prefix is not None:
            return self._value_prefix[i] if i<len(self._value_prefix) else None
        value = self.samples[i].value
        return value if field is None else getattr(value, field)

    def _chart_bounds(self,start,end,nominal):
        if (any(type(n) is not int for n in (start,end,nominal)) or not 0<end-start<=nominal
                or max(nominal,self.interval_ms)%min(nominal,self.interval_ms)):
            raise ValueError("expected actual chart edges and commensurate nominal resolutions")

    def lower_tf(self,start,end,nominal,offset=0,*,field=None):
        self._chart_bounds(start,end,nominal)
        if self.interval_ms>nominal:
            raise ValueError("lower_tf does not accept a higher timeframe")
        i,j=bisect_left(self._opens,start),bisect_right(self._closes,end)
        return tuple(self._value(k,offset,field) for k in range(i,j))

    def security(self,start,end,nominal,*,gaps="off",lookahead="off",offset=0,allow_future=False,field=None):
        self._chart_bounds(start,end,nominal)
        if gaps not in ("off","on") or lookahead not in ("off","on"):
            raise ValueError("unsupported gaps or lookahead")
        if type(offset) is not int or offset<0 or type(allow_future) is not bool:
            raise ValueError("invalid offset or future exposure policy")
        if self.interval_ms<nominal:
            i,j=bisect_left(self._opens,start),bisect_right(self._closes,end)
            if i<j:
                return self._value(i if lookahead=="on" else j-1,offset,field)
            # Carry-forward of first lower bar would require the previous
            # chart window (including its real session edges). Do not guess.
            if gaps=="off" and lookahead=="on" and j:
                raise ValueError("first-intrabar carry requires a chart session calendar")
            return None if gaps=="on" else self._value(j-1,offset,field)
        if self.interval_ms>nominal and lookahead=="on":
            if not offset and not allow_future:
                raise ValueError("unoffset higher-timeframe lookahead would expose future data")
            k=bisect_right(self._opens,start)-1
            if gaps=="on" and (k<0 or self._opens[k]!=start):
                return None
            return self._value(k,offset,field)
        k=bisect_right(self._closes,end)-1
        if gaps=="on" and (k<0 or self._closes[k]<=start):
            return None
        return self._value(k,offset,field)


def session_groups(bars, session_windows, source_width, target_width):
    """Group only complete observed buckets, including shortened final bars.

    Explicit per-symbol UTC session windows encode holidays, breaks and DST.
    Return tuples of existing bars; no OHLC is manufactured and no row removed.
    An incomplete partition is an error, not a shortened fabricated candle.
    Callers must provide the matching declared session coverage.
    """
    if (any(type(w) is not int or w<=0 for w in (source_width,target_width))
            or target_width%source_width):
        raise ValueError("expected target resolution divisible by source")
    windows=tuple(session_windows)
    for i,(left,right) in enumerate(windows):
        if type(left) is not int or type(right) is not int or left>=right or (i and left<windows[i-1][1]):
            raise ValueError("expected ordered nonoverlapping UTC session windows")
    bars=iter(bars)
    result=[]
    for left,right in windows:
        cursor=left
        while cursor<right:
            end=min(cursor+target_width,right)
            bucket=[]
            while cursor<end:
                source=next(bars,None)
                if source is None or source.time!=cursor or source.time_close!=min(cursor+source_width,end):
                    raise ValueError("observed source bars do not cover the declared session")
                bucket.append(source)
                cursor=source.time_close
            result.append(tuple(bucket))
    if next(bars,None) is not None:
        raise ValueError("observed bar is outside declared session coverage")
    return tuple(result)
