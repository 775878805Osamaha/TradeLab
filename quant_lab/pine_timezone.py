"""Deterministic Pine civil-time policy shared by chart sessions and timestamps."""
from datetime import datetime, timedelta, timezone
from functools import lru_cache
import re
from zoneinfo import ZoneInfo, ZoneInfoNotFoundError


EPOCH = datetime(1970, 1, 1, tzinfo=timezone.utc)
_OFFSET = re.compile(r"(?:UTC|GMT)([+-])([0-9]{1,2})(?::?([0-9]{2}))?\Z")
_ZONE_NAME = re.compile(r"[A-Za-z0-9_+.-]+(?:/[A-Za-z0-9_+.-]+)*\Z")


def time_zone(name):
    if type(name) is not str or not 0 < len(name) <= 80 or ".." in name:
        raise ValueError("timezone requires a valid IANA identifier or fixed UTC offset")
    return _time_zone(name)


@lru_cache(maxsize=64)
def _time_zone(name):
    if name in {"UTC0", "GMT0", "UTC", "GMT"}:
        return timezone.utc
    offset = _OFFSET.fullmatch(name)
    if offset:
        sign, hh, mm = offset.groups()
        hour, minute = int(hh), int(mm or 0)
        if hour > 14 or minute >= 60 or (hour == 14 and minute):
            raise ValueError("invalid UTC fixed offset")
        return timezone(timedelta(minutes=(hour * 60 + minute) * (-1 if sign == "-" else 1)))
    if not _ZONE_NAME.fullmatch(name):
        raise ValueError("timezone requires a valid IANA identifier or fixed UTC offset")
    try:
        return ZoneInfo(name)
    except (ZoneInfoNotFoundError, ValueError) as exc:
        raise ValueError("timezone requires a valid IANA identifier or fixed UTC offset") from exc


def epoch_ms(dt):
    return (dt - EPOCH) // timedelta(milliseconds=1)


def unambiguous_local_ms(local, zone):
    """Use round trips, not an arbitrary fold in a gap or repeated hour."""
    choices = set()
    for fold in (0, 1):
        candidate = local.replace(tzinfo=zone, fold=fold).astimezone(timezone.utc)
        if candidate.astimezone(zone).replace(tzinfo=None) == local:
            choices.add(epoch_ms(candidate))
    if len(choices) != 1:
        raise ValueError("civil timestamp is ambiguous or nonexistent")
    return choices.pop()


CALENDAR_PARTS = frozenset({"year", "month", "dayofmonth", "dayofweek", "hour", "minute", "second"})
WEEKDAY_CONSTANTS = {
    f"dayofweek.{name}": index
    for index, name in enumerate("sunday monday tuesday wednesday thursday friday saturday".split(), 1)
}


def calendar_part(field, stamp, zone):
    if stamp is None:
        return None
    if type(stamp) is not int:
        raise ValueError(f"{field} requires integer epoch milliseconds")
    if zone is None:
        raise ValueError(f"{field} requires an explicit or exchange timezone")
    try:
        civil = (EPOCH + timedelta(milliseconds=stamp)).astimezone(time_zone(zone))
    except OverflowError as exc:
        raise ValueError("calendar timestamp is outside the supported range") from exc
    if field == "dayofweek":
        return (civil.weekday() + 1) % 7 + 1
    return civil.day if field == "dayofmonth" else getattr(civil, field)
