"""Replay feed identity and eligibility supplied by the data source, not Pine."""
from bisect import bisect_left, bisect_right
from dataclasses import dataclass, field
from types import MappingProxyType

from pine_primitives import REQUEST_BAR_FIELDS

_CONTEXT_MODES = frozenset({"historical", "replay", "realtime"})
_STATES = frozenset({"available", "unavailable", "unknown"})
_MAX_INTERVALS = 100_000


@dataclass(frozen=True, order=True)
class FeedIdentity:
    symbol: str
    period_ms: int
    modifier: str = ""

    def __post_init__(self):
        if type(self.symbol) is not str or not self.symbol or len(self.symbol) > 128:
            raise ValueError("invalid requested symbol identity")
        if type(self.period_ms) is not int or self.period_ms <= 0:
            raise ValueError("invalid requested interval")
        if type(self.modifier) is not str or len(self.modifier) > 64:
            raise ValueError("invalid requested modifier")


@dataclass(frozen=True)
class FeedAvailability:
    start_ms: int
    end_ms: int
    state: str

    def __post_init__(self):
        if (type(self.start_ms) is not int or type(self.end_ms) is not int
                or not 0 <= self.start_ms < self.end_ms or self.state not in _STATES):
            raise ValueError("invalid feed availability window")


@dataclass(frozen=True)
class RequestContext:
    """One immutable data route for a mode and, in Replay, one session.

    A synchronized panel is an observer of a session, not implicit permission
    to access another feed. An exact modified identity may override its plain
    identity; otherwise inherit the plain feed's availability.
    """
    mode: str
    session_id: str | None = None
    panel_id: str | None = None
    availability: dict = field(default_factory=dict)
    chart_ticker_id: str | None = None
    _by_identity: object = field(init=False, repr=False, compare=False)

    def __post_init__(self):
        if self.mode not in _CONTEXT_MODES:
            raise ValueError("invalid request execution mode")
        for k in ("session_id", "panel_id", "chart_ticker_id"):
            v = getattr(self, k)
            if v is not None and (type(v) is not str or not v or len(v) > 128):
                raise ValueError("invalid request session or panel identifier")
        if self.mode == "replay" and self.session_id is None:
            raise ValueError("Replay request context requires a session identifier")
        if self.mode != "replay" and self.session_id is not None:
            raise ValueError("Replay session must not leak to other execution modes")
        by = {}
        count = 0
        for key, windows in self.availability.items():
            if type(key) is not FeedIdentity:
                raise ValueError("availability keys must be exact feed identities")
            rows = tuple(windows)
            if any(type(r) is not FeedAvailability for r in rows):
                raise ValueError("invalid availability entries")
            if any(a.end_ms > b.start_ms for a, b in zip(rows, rows[1:])):
                raise ValueError("overlapping or unordered feed availability windows")
            count += len(rows)
            if count > _MAX_INTERVALS:
                raise ValueError("feed availability interval limit exceeded")
            by[key] = (tuple(row.start_ms for row in rows), rows)
        object.__setattr__(self, "_by_identity", MappingProxyType(by))
        object.__setattr__(self, "availability", MappingProxyType({k:v[1] for k,v in by.items()}))

    def state_at(self, identity, ms):
        from bisect import bisect_right
        for key in (identity, FeedIdentity(identity.symbol, identity.period_ms)) if identity.modifier else (identity,):
            if key not in self._by_identity:
                continue
            starts, rows = self._by_identity[key]
            i = bisect_right(starts, ms) - 1
            if i >= 0 and ms < rows[i].end_ms:
                return rows[i].state
        return "unknown"


@dataclass(frozen=True)
class RequestObservation:
    """One feed supplied observation revision; never a guessed developing bar."""
    asof_ms: int
    developing: dict = field(default_factory=dict)

    def __post_init__(self):
        if type(self.asof_ms) is not int or self.asof_ms<0:
            raise ValueError("invalid requested data observation time")
        if len(self.developing)>40 or any(type(k) is not FeedIdentity for k in self.developing):
            raise ValueError("invalid developing feed identities")
        object.__setattr__(self, "developing", MappingProxyType(dict(self.developing)))


def closed_intrabars(calculated, *, chart_open, asof, offset):
    """Calculated scalar prefix with validated provider edges and no previews."""
    first=bisect_left(calculated._opens,chart_open)
    closes=getattr(calculated,"_closes",None)
    end=(bisect_right(closes,asof) if closes is not None
         else bisect_right(calculated._opens,asof-calculated.interval_ms))
    return tuple(calculated._value(i,offset) for i in range(first,end))


def raw_observation(feed, *, field, offset, chart_open, asof, developing=None,
                    gaps="off", lower=False, confirmed_fixed_bucket=False):
    """Strict causal projection, using explicit observed close edges.

    For a higher/same timeframe, an active preview supplies offset zero,
    while offset one reads the last sealed bar. Without a preview gaps-off
    carries the last sealed sample, applying historical remote offsets to
    it. Gaps-on emits only a newly closed sample in the chart interval.
    """
    if field not in REQUEST_BAR_FIELDS:
        raise ValueError("live requested data supports raw fields only")
    if gaps not in ("off","on") or type(offset) is not int or offset<0:
        raise ValueError("invalid live requested gaps or offset")
    opens=feed._opens
    closes=getattr(feed,"_closes",None)
    end=bisect_right(closes,asof) if closes is not None else bisect_right(opens,asof-feed.interval_ms)

    def extract(i):
        if i<0:
            return None
        return i if field=="bar_index" else getattr(feed.samples[i].value,field)

    if lower:
        return tuple(extract(i-offset) for i in range(bisect_left(opens,chart_open),end))
    if developing is not None and gaps=="off" and end and developing.time < feed.samples[end-1].value.time_close:
        raise ValueError("developing feed overlaps a sealed observation")
    if confirmed_fixed_bucket:
        # Positive lookahead offsets address the bucket's preceding sealed
        # samples: never require a developing bar or inspect a future value.
        bucket=chart_open//feed.interval_ms*feed.interval_ms
        position=min(end,bisect_left(opens,bucket))
        if gaps=="on" and (chart_open!=bucket or position==0 or
                          opens[position-1]!=bucket-feed.interval_ms):
            return None
        return extract(position-offset)
    if developing is not None and gaps=="off":
        if not offset:
            return end if field=="bar_index" else getattr(developing,field)
        return extract(end-offset)
    if gaps=="on" and (end==0 or feed.samples[end-1].value.time_close<=chart_open):
        return None
    return extract(end-1-offset)
