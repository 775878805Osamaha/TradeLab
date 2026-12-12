"""Opt-in diagnostic for historical requested-bar selection (no event filter)."""
from bisect import bisect_right
from dataclasses import dataclass


@dataclass(frozen=True)
class RequestReceipt:
    chart_open_ms: int
    chart_close_ms: int
    site: tuple
    requested_symbol: str
    requested_timeframe: str
    gaps: str
    lookahead: str
    offset: int
    component: str
    returned: object
    last_confirmed_raw: tuple | None
    active_remote_window: tuple | None
    active_final_value_is_not_developing: bool
    diagnostic_lookahead_enabled: bool


def capture(feed, bar, site, symbol, frame, gaps, lookahead, offset, component, value, allow_future):
    opens=feed._opens
    active_index=bisect_right(opens,bar.time)-1
    active=feed.samples[active_index].value if active_index>=0 else None
    if active is not None and active.time_close<=bar.time:
        active=None
    if hasattr(feed,"_closes"):
        confirmed_index=bisect_right(feed._closes,bar.time_close)-1
    else:
        confirmed_index=bisect_right(opens,bar.time_close-feed.interval_ms)-1
    last=feed.samples[confirmed_index].value if confirmed_index>=0 else None
    raw=(last.time,last.time_close,last.open,last.high,last.low,last.close,last.volume) if last else None
    return RequestReceipt(bar.time,bar.time_close,site,symbol,frame,gaps,lookahead,offset,component,
                          value,raw,(active.time,active.time_close) if active is not None else None,
                          active is not None and active.time_close>bar.time_close,allow_future)
