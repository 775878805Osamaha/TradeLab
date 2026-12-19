"""Conservative substitution of a quarantined monthly archive by official days.

Never change a timestamp or insert a fabricated candle. A single missing or
invalid daily row means no replacement is admitted, even if the monthly ZIP
digest or every other daily archive is authentic.
"""
from dataclasses import dataclass
from datetime import date, datetime, timedelta, timezone
from hashlib import sha256
from itertools import islice
import json
import tempfile

from .backtest import _owned_history_iterator
from .binance_archive import BinanceArchiveError, BinanceArchiveKey
from .jobs import WRITE_BATCH, _check
from .schema import Candle, SHA, SeriesKey, _row, update_row_digest

MAX_STAGED = 8 << 20
DAY_MS = 86400000


@dataclass(frozen=True, slots=True)
class DailyReplacementReceipt:
    series: tuple
    month: str
    rejected_month_sha256: str
    official_daily_count: int
    candles: int
    rows_sha256: str
    source_manifest_sha256: str
    published: bool


def _utc_ms(day):
    return (day - date(1970,1,1)).days * DAY_MS


def _day_keys(month):
    for ordinal in range(month.start_date.toordinal(), month.end_date.toordinal()):
        yield BinanceArchiveKey(month.symbol, month.interval, "daily",
                                date.fromordinal(ordinal).isoformat())


def audit_daily_replacement(store, series, month, *, rejected_month_sha256, daily_pins,
                            downloader, publish=False, cancelled=None, now=None):
    """Verify all single-source daily coverage first, then optionally publish.

    The caller must independently pin the quarantined ZIP and its daily SHA
    sidecars. Only an authorized, explicit publish flag may populate an empty
    range with those exact daily candles. Conflicting stored rows/editions
    remain rejected by the indexed store.
    """
    if (type(series) is not SeriesKey or series.provider != "binance" or series.venue != "spot"
            or type(month) is not BinanceArchiveKey or month.bucket != "monthly"
            or month.symbol != series.symbol or month.interval_ms != series.timeframe_ms
            or type(publish) is not bool or type(rejected_month_sha256) is not str
            or not SHA.fullmatch(rejected_month_sha256)):
        raise BinanceArchiveError("invalid daily replacement provenance")
    now = now or datetime.now(timezone.utc)
    month.require_closed(now)
    keys = tuple(_day_keys(month))
    if (not isinstance(daily_pins, dict) or
            daily_pins.keys() != {key.period for key in keys} or
            any(type(pin) is not str or not SHA.fullmatch(pin) for pin in daily_pins.values())):
        raise BinanceArchiveError("daily replacement requires an exact official digest per day")
    if publish and store is None:
        raise BinanceArchiveError("daily replacement requires an indexed store")
    first, end = _utc_ms(month.start_date), _utc_ms(month.end_date)
    current, count, bytes_written = first, 0, 0
    checksum = sha256()
    evidence = [
        "TradeLab official daily fallback/v1", list(series.identity()),
        month.provenance_id,rejected_month_sha256,
        [[key.provenance_id, daily_pins[key.period]] for key in keys],
    ]
    fingerprint = sha256(json.dumps(evidence, separators=(",",":")).encode("ascii")).hexdigest()
    part_id = f"official-daily-replacement/{month.stem}"
    with tempfile.SpooledTemporaryFile(max_size=256 << 10,mode="w+b") as stage:
        for key in keys:
            _check(cancelled)
            pin = daily_pins[key.period]
            with downloader(key, expected_sha256=pin, now=now,
                            check_cancelled=lambda: _check(cancelled)) as archive:
                if (archive.key != key or archive.sha256 != pin or
                        archive.row_count != DAY_MS // series.timeframe_ms):
                    raise BinanceArchiveError("daily archive cannot prove complete replacement coverage")
                observed = 0
                checker = lambda: _check(cancelled)
                with _owned_history_iterator(iter(archive.iter_rows(check_cancelled=checker))) as rows:
                    while True:
                        checker()
                        try:
                            raw = next(rows)
                        except StopIteration:
                            break
                        _check(cancelled)
                        candle = _row(raw,series.timeframe_ms)
                        if candle.open_ms != current or candle.end_ms > _utc_ms(key.end_date):
                            raise BinanceArchiveError("official daily data contains a gap or invalid boundary")
                        record = json.dumps(candle,separators=(",",":")).encode("ascii")+b"\n"
                        bytes_written += len(record)
                        if bytes_written > MAX_STAGED:
                            raise BinanceArchiveError("daily reconstruction exceeds bounded workspace")
                        stage.write(record)
                        update_row_digest(checksum,candle)
                        current = candle.end_ms
                        count += 1
                        observed += 1
                if observed != archive.row_count or current != _utc_ms(key.end_date):
                    raise BinanceArchiveError("daily archive did not end at its exact UTC boundary")
        if current != end or count != (end-first)//series.timeframe_ms:
            raise BinanceArchiveError("official daily reconstruction is incomplete")
        _check(cancelled)
        digest = checksum.hexdigest()
        if publish:
            pinned = store.part_digest(series,part_id,expected_coverage=(first,end,count,digest),
                                       check_cancelled=lambda: _check(cancelled))
            if pinned is not None and pinned != fingerprint:
                raise BinanceArchiveError("daily replacement evidence changed after publication")
            # Verify no exact historical conflicts before any new write.
            if pinned is None:
                stage.seek(0)
                existing = iter(store.iter_rows(series, from_open_ms=first,
                                               before_open_ms=end, closed_at_ms=end))
                try:
                    _check(cancelled)
                    stored = next(existing, None)
                    for line in stage:
                        _check(cancelled)
                        admitted = Candle(*json.loads(line))
                        if stored is not None and stored.open_ms == admitted.open_ms:
                            if stored != admitted:
                                raise BinanceArchiveError("official daily row disagrees with existing verified data")
                            _check(cancelled)
                            stored = next(existing,None)
                    if stored is not None:
                        raise BinanceArchiveError("existing history conflicts with the daily replacement")
                finally:
                    close = getattr(existing,"close",None)
                    if close is not None:
                        close()
                stage.seek(0)
                rows = (Candle(*json.loads(line)) for line in stage)
                with store.atomic_archive():
                    while batch := tuple(islice(rows,WRITE_BATCH)):
                        _check(cancelled)
                        store.ingest(series,batch,provenance_id=part_id,sha256=fingerprint,allow_gaps=True)
                    _check(cancelled)
                    store.complete_part(series,part_id,fingerprint,first_open_ms=first,end_ms=end,
                                        row_count=count,row_sha256=digest,
                                        check_cancelled=lambda: _check(cancelled))
                    # Cancellation during marker insertion must retire both
                    # the marker and every reconstructed candle atomically.
                    _check(cancelled)
    return DailyReplacementReceipt(series.identity(),month.period,rejected_month_sha256,
                                   len(keys),count,digest,fingerprint,publish)
