"""Private local history, not an authorization or authenticated Replay cache.

Only verified callers may ingest edition bytes. SHA-256 pins detect changed
editions and corrupt stored partitions; they do not authenticate a provider.
"""
from contextlib import closing
from dataclasses import dataclass
from decimal import Decimal
from hashlib import sha256 as digest
import json
from itertools import chain, islice
import os
from pathlib import Path
import re
import sqlite3
import stat
from typing import NamedTuple
import zlib

PAGE_ROWS = 128
INGEST_ROWS = 1000
MAX_PART_ROWS = 100000
BUCKET_ROWS = 128
# Cap database pages at 28 MiB. A DELETE-mode rollback journal can briefly
# approach the database size; leave room under a 64 MiB total local budget.
DB_BYTES = 28 * 1024 * 1024
PAGE_BYTES = 4096
PARTITION_BYTES = 64 * 1024
MAX_MS = 253402300799999  # last representable UTC millisecond in year 9999
APP_ID = 0x544C4831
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


WHERE = "provider=? AND venue=? AND symbol=? AND frame=?"
PARTITION_COLUMNS = (f"bucket,first_open,last_open,rows,sha,"
                     f"CASE WHEN length(payload) <= {PARTITION_BYTES} THEN payload END")
SCHEMA = """
CREATE TABLE partitions(
 provider TEXT NOT NULL, venue TEXT NOT NULL, symbol TEXT NOT NULL, frame INTEGER NOT NULL,
 bucket INTEGER NOT NULL, first_open INTEGER NOT NULL, last_open INTEGER NOT NULL,
 rows INTEGER NOT NULL, sha TEXT NOT NULL, payload BLOB NOT NULL,
 PRIMARY KEY(provider,venue,symbol,frame,bucket)
) WITHOUT ROWID;
CREATE TABLE editions(
 provider TEXT NOT NULL, venue TEXT NOT NULL, symbol TEXT NOT NULL, frame INTEGER NOT NULL,
 logical_id TEXT NOT NULL, sha TEXT NOT NULL,
 PRIMARY KEY(provider,venue,symbol,frame,logical_id)
) WITHOUT ROWID;
CREATE TABLE completed_parts(
 provider TEXT NOT NULL, venue TEXT NOT NULL, symbol TEXT NOT NULL, frame INTEGER NOT NULL,
 logical_id TEXT NOT NULL, first_open INTEGER NOT NULL, end INTEGER NOT NULL,
 rows INTEGER NOT NULL, row_sha TEXT NOT NULL,
 PRIMARY KEY(provider,venue,symbol,frame,logical_id)
) WITHOUT ROWID;
"""

def update_row_digest(hasher,row):
    """Hash exact canonical row values in ascending order, one JSON line each."""
    hasher.update(json.dumps(row,separators=(",",":"),ensure_ascii=True).encode("ascii")+b"\n")


def _partition_hash(identity,bucket,payload):
    namespace = json.dumps([*identity,bucket],separators=(",",":")).encode("ascii")
    return digest(b"TradeLab-History-v1\0"+namespace+b"\0"+payload).hexdigest()


class HistoryStore:
    """Bounded local SQLite index, with whole-partition compressed checksums.

    Use in a private app-owned directory; streams belong to one store instance.
    No caller-provided file/path from a market request should reach this object.
    """
    def __init__(self,path):
        path = Path(path)
        try:
            fd = os.open(path,os.O_WRONLY|os.O_CREAT|os.O_EXCL,0o600)
        except FileExistsError:
            st = path.lstat()
            require(stat.S_ISREG(st.st_mode) and st.st_uid == os.getuid()
                    and st.st_mode & 0o077 == 0,"history_store_permissions")
        else:
            os.close(fd)
        self._conn = sqlite3.connect(path,timeout=2,isolation_level=None)
        try:
            db = self._conn
            db.execute("PRAGMA trusted_schema=OFF")
            db.execute("PRAGMA temp_store=MEMORY")
            db.execute("PRAGMA page_size=4096")
            require(db.execute("PRAGMA page_size").fetchone()[0] == PAGE_BYTES,"history_store_page_size")
            require(db.execute("PRAGMA journal_mode=DELETE").fetchone()[0] == "delete","history_store_journal")
            db.execute("PRAGMA synchronous=FULL")
            require(db.execute(f"PRAGMA max_page_count={DB_BYTES//PAGE_BYTES}").fetchone()[0]
                    <= DB_BYTES//PAGE_BYTES,"history_store_size")
            db.execute("BEGIN IMMEDIATE")
            app = db.execute("PRAGMA application_id").fetchone()[0]
            if app == 0:
                require(not db.execute("SELECT 1 FROM sqlite_master LIMIT 1").fetchone(),"history_store_format")
                for sql in SCHEMA.strip().split(";"):
                    if sql.strip():
                        db.execute(sql)
                db.execute(f"PRAGMA application_id={APP_ID}")
                db.execute("PRAGMA user_version=1")
            else:
                require(app == APP_ID and db.execute("PRAGMA user_version").fetchone()[0] == 1,
                        "history_store_format")
            db.execute("COMMIT")
        except BaseException:
            self._conn.close()
            raise

    def __enter__(self):
        return self

    def __exit__(self,*_):
        self.close()

    def close(self):
        self._conn.close()

    @staticmethod
    def _decode(key, record):
        bucket, first, last, count, sha, payload = record
        frame = key.timeframe_ms
        require(type(bucket) is int and bucket >= 0 and type(first) is int and type(last) is int
                and type(count) is int and 1 <= count <= BUCKET_ROWS and type(sha) is str
                and type(payload) is bytes and 1 <= len(payload) <= PARTITION_BYTES
                and _partition_hash(key.identity(),bucket,payload) == sha,"history_partition_digest")
        try:
            compressor = zlib.decompressobj()
            raw = compressor.decompress(payload,PARTITION_BYTES+1)
            require(len(raw) <= PARTITION_BYTES and compressor.eof and not compressor.unused_data
                    and not compressor.unconsumed_tail,"history_partition_size")
            decoded = json.loads(raw)
        except (zlib.error,UnicodeError,ValueError,RecursionError):
            raise HistoryError("history_partition_encoding") from None
        require(type(decoded) is list and len(decoded) == count,"history_partition_count")
        rows = tuple(_row(raw,frame) for raw in decoded)
        require(rows[0].open_ms == first and rows[-1].open_ms == last
                and all(row.open_ms // (frame*BUCKET_ROWS) == bucket for row in rows)
                and all(a.open_ms < b.open_ms for a,b in zip(rows,rows[1:])),"history_partition_index")
        return rows

    def _rows(self,key,start,end,reverse=False):
        require(type(key) is SeriesKey,"history_key")
        if end <= start:
            return
        width = key.timeframe_ms*BUCKET_ROWS
        order = "DESC" if reverse else "ASC"
        sql = (f"SELECT {PARTITION_COLUMNS} FROM partitions WHERE "
               + WHERE + f" AND bucket BETWEEN ? AND ? ORDER BY bucket {order}")
        with closing(self._conn.execute(sql,(*key.identity(),start//width,(end-1)//width))) as cur:
            for record in cur:
                rows = self._decode(key,record)
                for row in reversed(rows) if reverse else rows:
                    if start <= row.open_ms < end:
                        yield row

    def iter_rows(self,key,*,from_open_ms=None,before_open_ms=None,closed_at_ms=None):
        require(type(key) is SeriesKey,"history_key")
        start,end,cut = map(_bound,(from_open_ms,before_open_ms,closed_at_ms))
        end = MAX_MS+1 if end is None else end
        if cut is not None:
            end = min(end,cut-key.timeframe_ms+1)
        return self._rows(key,0 if start is None else start,end)

    def read_page(self,key,*,before_open_ms=None,limit=PAGE_ROWS,closed_at_ms=None):
        require(type(key) is SeriesKey,"history_key")
        require(type(limit) is int and 1 <= limit <= PAGE_ROWS,"history_page_limit")
        before,cut = map(_bound,(before_open_ms,closed_at_ms))
        end = MAX_MS+1 if before is None else before
        if cut is not None:
            end = min(end,cut-key.timeframe_ms+1)
        with closing(self._rows(key,0,end,reverse=True)) as stream:
            rows = tuple(islice(stream,limit+1))
        more = len(rows) > limit
        ordered = tuple(reversed(rows[:limit]))
        return HistoryPage(ordered,ordered[0].open_ms if more else None,more)

    def _neighbor(self,key,start,end,reverse=False):
        with closing(self._rows(key,start,end,reverse=reverse)) as it:
            return next(it,None)

    @staticmethod
    def _validate_edition(key,provenance_id):
        require(type(key) is SeriesKey,"history_key")
        require(type(provenance_id) is str and EDITION.fullmatch(provenance_id)
                and ".." not in provenance_id.split("/"),"history_edition")

    def _verify_part(self,key,first,end,count,row_sha):
        require(type(first) is int and type(end) is int and 0 <= first < end <= MAX_MS
                and first % key.timeframe_ms == end % key.timeframe_ms == 0
                and type(count) is int and 1 <= count <= MAX_PART_ROWS
                and type(row_sha) is str and SHA.fullmatch(row_sha),"history_part_metadata")
        actual = digest()
        timeline = self._rows(key,first,end)
        actual_first = last_end = None
        n = 0
        with closing(timeline):
            for row in timeline:
                n += 1
                require(n <= count,"history_part_coverage_changed")
                if n == 1:
                    actual_first = row.open_ms
                last_end = row.end_ms
                update_row_digest(actual,row)
        require(n == count and actual_first == first and last_end == end
                and actual.hexdigest() == row_sha,"history_part_coverage_changed")

    def complete_part(self,key,provenance_id,sha256,*,first_open_ms,end_ms,row_count,row_sha256):
        """Publish a resumable edition only after exact stored coverage checks."""
        self._validate_edition(key,provenance_id)
        require(type(sha256) is str and SHA.fullmatch(sha256),"history_edition_digest")
        identity = (*key.identity(),provenance_id)
        expected = (first_open_ms,end_ms,row_count,row_sha256)
        db = self._conn
        db.execute("BEGIN IMMEDIATE")
        try:
            pinned = db.execute("SELECT sha FROM editions WHERE "+WHERE+" AND logical_id=?",identity).fetchone()
            require(pinned is not None and pinned[0] == sha256,"history_edition_missing_or_changed")
            completed = db.execute("SELECT first_open,end,rows,row_sha FROM completed_parts WHERE "
                                   +WHERE+" AND logical_id=?",identity).fetchone()
            require(completed is None or completed == expected,"history_part_changed")
            self._verify_part(key,*expected)
            if completed is None:
                db.execute("INSERT INTO completed_parts VALUES(?,?,?,?,?,?,?,?,?)",(*identity,*expected))
            db.execute("COMMIT")
        except BaseException:
            if db.in_transaction:
                db.execute("ROLLBACK")
            raise

    def part_digest(self,key,provenance_id):
        """Return the pinned source digest only for verified, complete coverage."""
        self._validate_edition(key,provenance_id)
        identity = (*key.identity(),provenance_id)
        row = self._conn.execute("SELECT first_open,end,rows,row_sha FROM completed_parts WHERE "
                                 +WHERE+" AND logical_id=?",identity).fetchone()
        if row is None:
            return None
        pin = self._conn.execute("SELECT sha FROM editions WHERE "+WHERE+" AND logical_id=?",identity).fetchone()
        require(pin is not None and type(pin[0]) is str and SHA.fullmatch(pin[0]),"history_edition_missing_or_changed")
        self._verify_part(key,*row)
        return pin[0]

    def ingest(self,key,rows,*,provenance_id,sha256,allow_gaps=False):
        self._validate_edition(key,provenance_id)
        require(type(sha256) is str and SHA.fullmatch(sha256),"history_edition_digest")
        require(type(allow_gaps) is bool,"history_gap_policy")
        frame = key.timeframe_ms
        incoming = tuple(_row(row,frame) for row in islice(rows,INGEST_ROWS+1))
        require(0 < len(incoming) <= INGEST_ROWS,"history_ingest_limit")
        require(all(a.open_ms < b.open_ms for a,b in zip(incoming,incoming[1:])),"history_ingest_order")
        start,end = incoming[0].open_ms,incoming[-1].end_ms
        require(end-start <= 10000*frame,"history_ingest_span")
        db = self._conn
        identity = key.identity()
        db.execute("BEGIN IMMEDIATE")
        try:
            old = db.execute("SELECT sha FROM editions WHERE "+WHERE+" AND logical_id=?",
                             (*identity,provenance_id)).fetchone()
            require(old is None or old[0] == sha256,"history_edition_changed")
            if old is None:
                db.execute("INSERT INTO editions VALUES(?,?,?,?,?,?)",(*identity,provenance_id,sha256))
            groups = {}
            for row in incoming:
                groups.setdefault(row.open_ms//(frame*BUCKET_ROWS),[]).append(row)
            inserted = 0
            for bucket,new in groups.items():
                record = db.execute(f"SELECT {PARTITION_COLUMNS} FROM partitions WHERE "
                                    +WHERE+" AND bucket=?",(*identity,bucket)).fetchone()
                merged = {row.open_ms:row for row in self._decode(key,record)} if record else {}
                count = len(merged)
                for row in new:
                    prior = merged.get(row.open_ms)
                    require(prior is None or prior == row,"history_conflicting_candle")
                    merged[row.open_ms] = row
                if len(merged) == count:
                    continue
                inserted += len(merged)-count
                ordered = sorted(merged.values())
                raw = json.dumps(ordered,separators=(",",":")).encode("ascii")
                payload = zlib.compress(raw)
                require(len(raw) <= PARTITION_BYTES and len(payload) <= PARTITION_BYTES,"history_partition_size")
                db.execute("INSERT OR REPLACE INTO partitions VALUES(?,?,?,?,?,?,?,?,?,?)",
                           (*identity,bucket,ordered[0].open_ms,ordered[-1].open_ms,len(ordered),
                            _partition_hash(identity,bucket,payload),payload))
            # Verify continuity in this edition window and at its nearest
            # stored neighbors. Explicit, reported time gaps stay gaps.
            prev = self._neighbor(key,0,start,reverse=True)
            gaps = []
            gap_count = 0
            following = self._neighbor(key,end,MAX_MS+1)
            with closing(self._rows(key,start,end)) as stream:
                for row in chain(stream,() if following is None else (following,)):
                    if prev is not None and prev.end_ms != row.open_ms:
                        require(allow_gaps,"history_gap_not_acknowledged")
                        gap_count += 1
                        if len(gaps) < PAGE_ROWS:
                            gaps.append((prev.end_ms,row.open_ms))
                    prev = row
            db.execute("COMMIT")
            return IngestResult(inserted,len(incoming)-inserted,gap_count,tuple(gaps))
        except BaseException:
            if db.in_transaction:
                db.execute("ROLLBACK")
            raise
