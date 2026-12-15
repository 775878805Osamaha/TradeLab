"""Bounded read-through pages from an independently reviewed Binance catalog.

The catalog is a host-owned public archive allowlist, not a trusted local
strategy archive or an authorization token. This path is deliberately
separate from signed/HMAC-protected Android strategy and Replay inputs.
"""
from bisect import bisect_left
from dataclasses import dataclass
from datetime import date, datetime, timezone
from threading import Lock

from .binance_archive import (BinanceArchiveKey, BinanceArchiveError,
                              VerifiedBinanceArchive, download_binance_archive)
from .schema import PAGE_ROWS, SHA, SeriesKey, _bound, _row, require

_MAX_PARTS = 3660
_DAY_MS = 86_400_000
_EPOCH = date(1970, 1, 1)


@dataclass(frozen=True, slots=True)
class Review:
    archive: BinanceArchiveKey
    sha256: str | None
    rows: int

    def __post_init__(self):
        require(type(self.archive) is BinanceArchiveKey, "history_catalog_archive")
        size = (self.archive.end_date - self.archive.start_date).days * _DAY_MS
        require(type(self.rows) is int
                and ((self.sha256 is None and self.rows == 0)
                     or (type(self.sha256) is str and SHA.fullmatch(self.sha256)
                         and 1 <= self.rows <= size // self.archive.interval_ms)),
                "history_catalog_evidence")

    @property
    def start_ms(self):
        return (self.archive.start_date - _EPOCH).days * _DAY_MS

    @property
    def end_ms(self):
        return (self.archive.end_date - _EPOCH).days * _DAY_MS


@dataclass(frozen=True, slots=True)
class ArchiveWindow:
    start_ms: int
    end_ms: int
    rows: tuple
    gaps: tuple[tuple[int, int, str], ...]


class ArchiveCatalog:
    """No evictions or persistent storage; download only touched pinned parts.

    The underlying downloader verifies the bounded compressed spool prior to
    feeding any candles. One full reviewed period is staged at a time, while
    this path retains no more than PAGE_ROWS candles. No untrusted cache or
    signed strategy result can be populated through this pricing-only API.
    """

    def __init__(self, series, reviews):
        require(type(series) is SeriesKey and series.provider == "binance"
                and series.venue == "spot","history_catalog_series")
        self.series = series
        parts = []
        for review in reviews:
            require(len(parts) < _MAX_PARTS and type(review) is Review
                    and review.archive.symbol == series.symbol
                    and review.archive.interval_ms == series.timeframe_ms,
                    "history_catalog_membership")
            parts.append(review)
        self._parts = tuple(sorted(parts,key=lambda part: part.start_ms))
        require(all(a.end_ms <= b.start_ms for a,b in zip(self._parts,self._parts[1:])),
                "history_catalog_overlap")
        self._ends = tuple(part.end_ms for part in self._parts)

    def _bounds(self, start_ms, end_ms, closed_at_ms):
        first,end,cutoff = map(_bound,(start_ms,end_ms,closed_at_ms))
        frame = self.series.timeframe_ms
        require(first is not None and end is not None and cutoff is not None
                and 1 <= (end-first)//frame <= PAGE_ROWS
                and first % frame == end % frame == 0 and end <= cutoff,
                "history_catalog_window")
        return first,end,frame

    def window(self, *, start_ms, end_ms, closed_at_ms, downloader=download_binance_archive,
               check_cancelled=lambda: None, now=None):
        first,end,frame = self._bounds(start_ms,end_ms,closed_at_ms)
        now = now or datetime.now(timezone.utc)
        rows,gaps = [],[]
        cursor = first
        start_index = bisect_left(self._ends,first+1)
        def gap(a,b,reason):
            if a >= b:
                return
            if gaps and gaps[-1][1] == a and gaps[-1][2] == reason:
                gaps[-1] = (gaps[-1][0],b,reason)
            else:
                gaps.append((a,b,reason))
        for index in range(start_index,len(self._parts)):
            check_cancelled()
            part = self._parts[index]
            if part.start_ms >= end:
                break
            part.archive.require_closed(now)
            lo,hi = max(first,part.start_ms),min(end,part.end_ms)
            gap(cursor,lo,"unreviewed_period")
            cursor = hi
            if part.sha256 is None:
                gap(lo,hi,"quarantined_period")
                continue
            with downloader(part.archive,expected_sha256=part.sha256,now=now,
                            check_cancelled=check_cancelled) as source:
                if source.key != part.archive or source.sha256 != part.sha256 or source.row_count != part.rows:
                    raise BinanceArchiveError("reviewed Binance archive edition changed")
                next_open = lo
                observed = 0
                previous = part.start_ms - frame
                # A production handle already validated its whole immutable ZIP,
                # including CRC, strict row order, and the reviewed count. A
                # partial price page need not parse that validated suffix again.
                # Other archive adapters still owe a full count and order check.
                may_stop = type(source) is VerifiedBinanceArchive and hi < part.end_ms
                stopped = False
                stream = iter(source.iter_rows(check_cancelled=check_cancelled))
                try:
                    while True:
                        check_cancelled()
                        try:
                            raw = next(stream)
                        except StopIteration:
                            break
                        check_cancelled()
                        row = _row(raw,frame)
                        if not previous < row.open_ms < part.end_ms or observed >= part.rows:
                            raise BinanceArchiveError("reviewed Binance archive sequence changed")
                        previous = row.open_ms
                        observed += 1
                        if may_stop and row.open_ms >= hi:
                            stopped = True
                            break
                        if lo <= row.open_ms < hi:
                            gap(next_open,row.open_ms,"absent_in_verified_archive")
                            rows.append(row)
                            next_open = row.end_ms
                            if may_stop and next_open == hi:
                                stopped = True
                                break
                except BaseException as error:
                    close = getattr(stream, "close", None)
                    if callable(close):
                        try:
                            close()
                        except Exception:
                            error.add_note("archive row cursor close also failed")
                    raise
                else:
                    close = getattr(stream, "close", None)
                    if callable(close):
                        close()
                if not stopped and observed != part.rows:
                    raise BinanceArchiveError("reviewed Binance archive row count changed")
                gap(next_open,hi,"absent_in_verified_archive")
        gap(cursor,end,"unreviewed_period")
        check_cancelled()
        return ArchiveWindow(first,end,tuple(rows),tuple(gaps))


def reviewed_binance_1m(symbol):
    """Build an on-demand pricing catalog from the reviewed public SHA pins."""
    from .binance_reviewed_1m import REVIEWED_1M

    require(type(symbol) is str and symbol in REVIEWED_1M,"history_catalog_symbol")
    return ArchiveCatalog(
        SeriesKey("binance",symbol,60000),
        (Review(BinanceArchiveKey(symbol,"1m",bucket,period),pin,count)
         for bucket,period,pin,count in REVIEWED_1M[symbol]),
    )

class ArchivePageCache:
    """A one-entry MRU for verified pricing only; retain no ZIP after a read.

    Serialize this owner's download to one temporary compressed partition.
    A busy, cancelled, or invalid request never evicts the last good page.
    A cache hit still validates its caller's closed-at horizon.
    """
    def __init__(self, catalog, *, downloader=download_binance_archive,
                 utc_now=lambda: datetime.now(timezone.utc)):
        self._catalog = catalog
        self._last = None
        self._lock = Lock()
        self._downloader = downloader
        self._utc_now = utc_now

    def window(self, *, start_ms, end_ms, closed_at_ms, check_cancelled=lambda: None):
        first,end,_ = self._catalog._bounds(start_ms,end_ms,closed_at_ms)
        check_cancelled()
        require(self._lock.acquire(blocking=False),"history_catalog_page_busy")
        try:
            retained = self._last
            if retained is not None and (retained.start_ms,retained.end_ms) == (first,end):
                check_cancelled()
                return retained
            window = self._catalog.window(
                start_ms=first,end_ms=end,closed_at_ms=closed_at_ms,
                downloader=self._downloader,now=self._utc_now(),check_cancelled=check_cancelled,
            )
            check_cancelled()
            self._last = window
            return window
        finally:
            self._lock.release()
