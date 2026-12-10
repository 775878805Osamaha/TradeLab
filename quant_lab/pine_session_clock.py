"""Bounded Pine session-bar schedule, independent of market-price data.

A custom time-based session can shorten its final bar. This is a projection
of wall-clock schedule only; it neither invents a market candle nor carries OHLC
data across a gap. Ambiguous civil times and misaligned chart grids fail closed.
"""
from datetime import datetime, time, timedelta, timezone
from functools import lru_cache
import re
from zoneinfo import ZoneInfo, ZoneInfoNotFoundError

from pine_primitives import valid_session

EPOCH = datetime(1970, 1, 1, tzinfo=timezone.utc)
MINUTE_MS = 60_000
DAY_MS = 86_400_000
_OFFSET = re.compile(r"(?:UTC|GMT)([+-])([0-9]{1,2})(?::([0-9]{2}))?\Z")


@lru_cache(maxsize=64)
def _zone(name):
    if not isinstance(name,str) or not name:
        raise ValueError("session time requires an explicit or exchange timezone")
    parts = _OFFSET.fullmatch(name)
    if parts:
        sign, hh, mm = parts.groups()
        h,m = int(hh),int(mm or 0)
        if h>14 or m>=60 or (h==14 and m):
            raise ValueError("invalid UTC fixed offset")
        return timezone(timedelta(minutes=(h*60+m)*(-1 if sign=="-" else 1)))
    try:
        return ZoneInfo(name)
    except (ZoneInfoNotFoundError,ValueError,TypeError) as exc:
        raise ValueError("session timezone requires a valid IANA identifier or UTC offset") from exc


@lru_cache(maxsize=128)
def _session_keys(session):
    periods,_,days = valid_session(session).partition(":")
    def mins(clock):
        return int(clock[:2])*60+int(clock[2:])
    return tuple(tuple(mins(t) for t in segment.split("-"))
                 for segment in periods.split(",")),frozenset(map(int, days))


def _ms(dt):
    d=dt.astimezone(timezone.utc)-EPOCH
    return d.days*DAY_MS+d.seconds*1000+d.microseconds//1000


@lru_cache(maxsize=512)
def _boundary(zone, local_date, local_minute):
    wall=datetime.combine(local_date,time(local_minute//60,local_minute%60))
    # A fold can denote two UTC instants, or a non-existent wall instant can
    # roundtrip to another time after the DST jump. Do not guess either case.
    matches=set()
    for fold in (0,1):
        instant=wall.replace(tzinfo=zone,fold=fold).astimezone(timezone.utc)
        if instant.astimezone(zone).replace(tzinfo=None)==wall:
            matches.add(_ms(instant))
    if len(matches)!=1:
        raise ValueError("ambiguous or nonexistent DST session boundary")
    return matches.pop()


def _pine_day(d):
    return (d.weekday()+1)%7+1


def session_clock_bar(chart_open, chart_width, requested_width, session, tz_name):
    """Return (scheduled open, scheduled close), or None outside the session."""
    if (type(chart_open) is not int or type(chart_width) is not int
            or type(requested_width) is not int
            or not 0 < chart_width <= requested_width < DAY_MS
            or requested_width%chart_width):
        raise ValueError("session time requires aligned intraday chart or higher resolution")
    if not isinstance(session,str) or not isinstance(tz_name,str):
        raise ValueError("session and timezone must be strings")
    zone=_zone(tz_name)
    spans,days=_session_keys(session)
    here=(EPOCH+timedelta(milliseconds=chart_open)).astimezone(zone)
    minute=here.hour*60+here.minute
    today=here.date()
    one=timedelta(days=1)
    selected=[]
    for start,stop in spans:
        if start < stop:
            if not start<=minute<stop:
                continue
            start_date,end_date,trade_date=today,today,today
        elif minute>=start:
            start_date,end_date=today,today+one
            # 0000-0000 designates a civil day; any other overnight
            # convention is labeled by its trailing local day.
            trade_date=today if start==stop==0 else end_date
        elif minute<stop:
            start_date,end_date,trade_date=today-one,today,today
        else:
            continue
        if not days or _pine_day(trade_date) in days:
            selected.append((start_date,start,end_date,stop))
    if not selected:
        return None
    if len(selected)!=1:
        raise ValueError("overlapping custom session intervals")
    start_date,start,end_date,stop=selected[0]
    lower=_boundary(zone,start_date,start)
    upper=_boundary(zone,end_date,stop)
    if not lower<=chart_open<upper:
        raise ValueError("session clock could not align civil and UTC intervals")
    elapsed=chart_open-lower
    if elapsed%chart_width:
        raise ValueError("chart open is not aligned to the custom session grid")
    opened=lower+(elapsed//requested_width)*requested_width
    return opened,min(opened+requested_width,upper)
