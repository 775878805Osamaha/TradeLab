"""Exact historical series and candle validators; usable without SQLite."""
from dataclasses import dataclass
from decimal import Decimal
import json
import re
from typing import NamedTuple

MAX_MS = 253402300799999
PAGE_ROWS = 128
FRAME_MINUTES = frozenset((1,2,3,4,5,6,10,12,15,20,30,45,60,120,180,240,360,480,720,1440))
DECIMAL = re.compile(r"(?:0|[1-9][0-9]*)(?:\.[0-9]*[1-9])?\Z",re.ASCII)
SYMBOL = re.compile(r"[A-Z0-9][A-Z0-9._-]{0,39}\Z",re.ASCII)
VENUE = re.compile(r"[a-z][a-z0-9_.-]{0,39}\Z",re.ASCII)
EDITION = re.compile(r"[A-Za-z0-9][A-Za-z0-9/_.:@-]{0,159}\Z",re.ASCII)
SHA = re.compile(r"[a-f0-9]{64}\Z",re.ASCII)

class HistoryError(ValueError):
    """Closed local history failure; no data or paths in diagnostic strings."""


def require(condition, code):
    if not condition:
        raise HistoryError(code)


@dataclass(frozen=True, slots=True)
class SeriesKey:
    provider: str
    symbol: str
    timeframe_ms: int
    venue: str = "spot"

    def __post_init__(self):
        require(type(self.provider) is str and self.provider in ("binance","ctrader"),"history_provider")
        require(type(self.symbol) is str and SYMBOL.fullmatch(self.symbol),"history_symbol")
        require(type(self.timeframe_ms) is int and self.timeframe_ms % 60000 == 0
                and self.timeframe_ms // 60000 in FRAME_MINUTES,"history_fixed_timeframe")
        require(type(self.venue) is str and VENUE.fullmatch(self.venue)
                and ((self.provider == "binance") == (self.venue == "spot")),"history_venue")

    def identity(self):
        return (self.provider,self.venue,self.symbol,self.timeframe_ms)

    @property
    def interval_ms(self):
        return self.timeframe_ms


class Candle(NamedTuple):
    open_ms: int
    end_ms: int
    open: str
    high: str
    low: str
    close: str
    volume: str | None


class HistoryPage(NamedTuple):
    rows: tuple[Candle, ...]
    next_before_open_ms: int | None
    has_more: bool


class LocalCoverage(NamedTuple):
    expected_slots: int
    stored_rows: int
    unstored_slots: int
    gap_ranges: int
    gap_preview: tuple[tuple[int,int], ...]


@dataclass(frozen=True, slots=True)
class LocalCoverageBreakdown:
    coverage: LocalCoverage
    first_stored_open_ms: int | None
    last_stored_end_ms: int | None
    before_local_slots: int
    after_local_slots: int
    internal_missing_slots: int
    unanchored_slots: int


class IngestResult(NamedTuple):
    inserted: int
    duplicate: int
    gap_count: int
    gaps: tuple[tuple[int,int], ...]


def _row(raw, frame):
    require(isinstance(raw,(tuple,list)) and len(raw) == 7,"history_row")
    row = Candle(*raw)
    require(type(row.open_ms) is int and type(row.end_ms) is int
            and 0 <= row.open_ms < row.end_ms <= MAX_MS and row.open_ms % frame == 0
            and row.end_ms - row.open_ms == frame,"history_timestamp")
    for item in row[2:-1]:
        require(type(item) is str and len(item) <= 64 and item != "0"
                and DECIMAL.fullmatch(item),"history_decimal")
    require(row.volume is None or (type(row.volume) is str and len(row.volume) <= 64
            and DECIMAL.fullmatch(row.volume)),"history_volume")
    op, high, low, close = map(Decimal,row[2:6])
    require(low <= min(op,close) <= max(op,close) <= high,"history_ohlc")
    return row


def _bound(value):
    require(value is None or (type(value) is int and 0 <= value <= MAX_MS+1),"history_cursor")
    return value


def update_row_digest(hasher,row):
    """Hash exact canonical row values in ascending order, one JSON line each."""
    hasher.update(json.dumps(row,separators=(",",":"),ensure_ascii=True).encode("ascii")+b"\n")
