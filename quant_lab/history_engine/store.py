"""Private local history, not an authorization or authenticated Replay cache.

Only verified callers may ingest edition bytes. SHA-256 pins detect changed
editions and corrupt stored partitions; they do not authenticate a provider.
"""
from contextlib import closing, contextmanager
from hashlib import sha256 as digest
import json
from itertools import chain, islice
import os
from pathlib import Path
import sqlite3
import stat
import zlib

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
from .schema import (
    Candle, HistoryError, HistoryPage, IngestResult, LocalCoverage, LocalCoverageBreakdown, SeriesKey, SHA, EDITION, PAGE_ROWS,
    _bound, _row, require, update_row_digest,
)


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

    @classmethod
    def open_readonly(cls, path):
        """Inspect an existing private archive without creating or migrating it."""
        path = Path(path)
        st = path.lstat()
        require(stat.S_ISREG(st.st_mode) and st.st_uid == os.getuid()
                and st.st_mode & 0o077 == 0, "history_store_permissions")
        db = sqlite3.connect(path.absolute().as_uri() + "?mode=ro", uri=True,
                             timeout=2, isolation_level=None)
        try:
            db.execute("PRAGMA trusted_schema=OFF")
            db.execute("PRAGMA query_only=ON")
            require(db.execute("PRAGMA page_size").fetchone()[0] == PAGE_BYTES,
                    "history_store_page_size")
            require(db.execute("PRAGMA page_count").fetchone()[0] <= DB_BYTES // PAGE_BYTES,
                    "history_store_size")
            require(db.execute("PRAGMA journal_mode").fetchone()[0] == "delete",
                    "history_store_journal")
            require(db.execute("PRAGMA application_id").fetchone()[0] == APP_ID
                    and db.execute("PRAGMA user_version").fetchone()[0] == 1,
                    "history_store_format")
        except BaseException:
            db.close()
            raise
        store = cls.__new__(cls)
        store._conn = db
        return store

    @contextmanager
    def atomic_archive(self):
        """Publish one provider partition without exposing an incomplete prefix.

        Keep the existing SQLite page cap and DELETE journal. No second store,
        unbounded staging table, or in-memory materialization is required.
        The caller must verify provider bytes before taking this writer lock.
        """
        db = self._conn
        require(not db.in_transaction, "history_nested_archive")
        db.execute("BEGIN IMMEDIATE")
        try:
            yield
            db.execute("COMMIT")
        except BaseException:
            if db.in_transaction:
                db.execute("ROLLBACK")
            raise

    @contextmanager
    def _write(self):
        db = self._conn
        if not db.in_transaction:
            with self.atomic_archive():
                yield
            return
        # Roll back a failed individual write even if its caller catches it.
        # SQLITE_FULL can roll back the outer transaction automatically.
        db.execute("SAVEPOINT history_batch")
        try:
            yield
            db.execute("RELEASE history_batch")
        except BaseException:
            if db.in_transaction:
                db.execute("ROLLBACK TO history_batch")
                db.execute("RELEASE history_batch")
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

    def _rows(self,key,start,end,reverse=False,check_cancelled=None):
        require(type(key) is SeriesKey,"history_key")
        if end <= start:
            return
        width = key.timeframe_ms*BUCKET_ROWS
        order = "DESC" if reverse else "ASC"
        sql = (f"SELECT {PARTITION_COLUMNS} FROM partitions WHERE "
               + WHERE + f" AND bucket BETWEEN ? AND ? ORDER BY bucket {order}")
        if check_cancelled is not None:
            check_cancelled()
        with closing(self._conn.execute(sql,(*key.identity(),start//width,(end-1)//width))) as cur:
            for record in cur:
                if check_cancelled is not None:
                    check_cancelled()
                rows = self._decode(key,record)
                if check_cancelled is not None:
                    check_cancelled()
                for row in reversed(rows) if reverse else rows:
                    if start <= row.open_ms < end:
                        if check_cancelled is not None:
                            check_cancelled()
                        yield row

    def iter_rows(self,key,*,from_open_ms=None,before_open_ms=None,closed_at_ms=None):
        return self.iter_rows_checked(key,from_open_ms=from_open_ms,before_open_ms=before_open_ms,
                                      closed_at_ms=closed_at_ms,check_cancelled=None)

    def iter_rows_checked(self,key,*,from_open_ms=None,before_open_ms=None,closed_at_ms=None,
                          check_cancelled):
        require(type(key) is SeriesKey,"history_key")
        start,end,cut = map(_bound,(from_open_ms,before_open_ms,closed_at_ms))
        end = MAX_MS+1 if end is None else end
        if cut is not None:
            end = min(end,cut-key.timeframe_ms+1)
        return self._rows(key,0 if start is None else start,end,check_cancelled=check_cancelled)

    def read_page(self,key,*,from_open_ms=None,before_open_ms=None,limit=PAGE_ROWS,closed_at_ms=None):
        return self.read_page_checked(key, from_open_ms=from_open_ms,
                                      before_open_ms=before_open_ms, limit=limit,
                                      closed_at_ms=closed_at_ms, check_cancelled=None)

    def read_page_checked(self,key,*,from_open_ms=None,before_open_ms=None,limit=PAGE_ROWS,
                          closed_at_ms=None,check_cancelled):
        """Page without advancing past a retired caller's budget or cancellation."""
        require(type(key) is SeriesKey,"history_key")
        require(type(limit) is int and 1 <= limit <= PAGE_ROWS,"history_page_limit")
        start,before,cut = map(_bound,(from_open_ms,before_open_ms,closed_at_ms))
        end = MAX_MS+1 if before is None else before
        if cut is not None:
            end = min(end,cut-key.timeframe_ms+1)
        with closing(self._rows(key,0 if start is None else start,end,reverse=True,
                                check_cancelled=check_cancelled)) as stream:
            rows = tuple(islice(stream,limit+1))
        more = len(rows) > limit
        ordered = tuple(reversed(rows[:limit]))
        return HistoryPage(ordered,ordered[0].open_ms if more else None,more)

    def coverage(self,key,*,start_ms,end_ms,gap_limit=PAGE_ROWS,_row_digest=None):
        """Report indexed local coverage, never infer an exchange-wide outage.

        Exact counts include every absent slot. Return only a bounded preview
        of gap ranges, so sparse multi-year windows do not allocate per bar.
        A gap may be unmounted, unvalidated, or genuinely absent upstream.
        """
        require(type(key) is SeriesKey,"history_key")
        first,end = map(_bound,(start_ms,end_ms))
        frame = key.timeframe_ms
        require(first is not None and end is not None and first < end
                and first % frame == end % frame == 0,"history_coverage_range")
        require(type(gap_limit) is int and 1 <= gap_limit <= PAGE_ROWS,
                "history_page_limit")
        next_open = first
        observed = gap_ranges = 0
        gaps = []
        def gap(start,stop):
            nonlocal gap_ranges
            if stop > start:
                gap_ranges += 1
                if len(gaps) < gap_limit:
                    gaps.append((start,stop))
        with closing(self._rows(key,first,end)) as rows:
            for row in rows:
                gap(next_open,row.open_ms)
                next_open = row.end_ms
                observed += 1
                if _row_digest is not None:
                    update_row_digest(_row_digest,row)
        gap(next_open,end)
        expected = (end-first)//frame
        return LocalCoverage(expected,observed,expected-observed,gap_ranges,tuple(gaps))

    def coverage_breakdown(self,key,*,start_ms,end_ms,gap_limit=PAGE_ROWS,_row_digest=None):
        """Classify missing requested slots against this local series only.

        The first and last stored rows are checked using the same partition
        decoder as the window scan. Internal means bracketed by local rows,
        not an exchange outage or a signed archive's coverage guarantee.
        """
        db = self._conn
        owns_snapshot = not db.in_transaction
        if owns_snapshot:
            db.execute("BEGIN")
        try:
            report = self.coverage(key,start_ms=start_ms,end_ms=end_ms,gap_limit=gap_limit,
                                   _row_digest=_row_digest)
            earliest = self._neighbor(key,0,MAX_MS+1)
            if earliest is None:
                return LocalCoverageBreakdown(report,None,None,0,0,0,report.unstored_slots)
            newest = self._neighbor(key,0,MAX_MS+1,reverse=True)
            first, end, frame = earliest.open_ms, newest.end_ms, key.timeframe_ms
            before = max(0,min(first,end_ms)-start_ms)//frame
            after = max(0,end_ms-max(end,start_ms))//frame
            internal = report.unstored_slots-before-after
            return LocalCoverageBreakdown(report,first,end,before,after,internal,0)
        finally:
            if owns_snapshot and db.in_transaction:
                # End the read-only snapshot on success and failure without
                # retiring or making writes in a caller-owned transaction.
                db.execute("ROLLBACK")

    def coverage_receipt(self,key,*,start_ms,end_ms,gap_limit=PAGE_ROWS):
        """Bind the coverage breakdown to exact decoded rows in its read snapshot.

        This is an unsigned local data fingerprint, not archive admission.
        """
        actual = digest()
        report = self.coverage_breakdown(key,start_ms=start_ms,end_ms=end_ms,
                                         gap_limit=gap_limit,_row_digest=actual)
        return report, actual.hexdigest()

    def _neighbor(self,key,start,end,reverse=False):
        with closing(self._rows(key,start,end,reverse=reverse)) as it:
            return next(it,None)

    @staticmethod
    def _validate_edition(key,provenance_id):
        require(type(key) is SeriesKey,"history_key")
        require(type(provenance_id) is str and EDITION.fullmatch(provenance_id)
                and ".." not in provenance_id.split("/"),"history_edition")

    def _verify_part(self,key,first,end,count,row_sha,*,check_cancelled=None):
        require(type(first) is int and type(end) is int and 0 <= first < end <= MAX_MS
                and first % key.timeframe_ms == end % key.timeframe_ms == 0
                and type(count) is int and 1 <= count <= MAX_PART_ROWS
                and type(row_sha) is str and SHA.fullmatch(row_sha),"history_part_metadata")
        actual = digest()
        timeline = self._rows(key,first,end,check_cancelled=check_cancelled)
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
        if check_cancelled is not None:
            check_cancelled()
        require(n == count and actual_first == first and last_end == end
                and actual.hexdigest() == row_sha,"history_part_coverage_changed")

    def complete_part(self,key,provenance_id,sha256,*,first_open_ms,end_ms,row_count,row_sha256,
                      check_cancelled=None):
        """Publish a resumable edition only after exact stored coverage checks."""
        self._validate_edition(key,provenance_id)
        require(type(sha256) is str and SHA.fullmatch(sha256),"history_edition_digest")
        identity = (*key.identity(),provenance_id)
        expected = (first_open_ms,end_ms,row_count,row_sha256)
        db = self._conn
        with self._write():
            pinned = db.execute("SELECT sha FROM editions WHERE "+WHERE+" AND logical_id=?",identity).fetchone()
            require(pinned is not None and pinned[0] == sha256,"history_edition_missing_or_changed")
            completed = db.execute("SELECT first_open,end,rows,row_sha FROM completed_parts WHERE "
                                   +WHERE+" AND logical_id=?",identity).fetchone()
            require(completed is None or completed == expected,"history_part_changed")
            self._verify_part(key,*expected,check_cancelled=check_cancelled)
            if completed is None:
                db.execute("INSERT INTO completed_parts VALUES(?,?,?,?,?,?,?,?,?)",(*identity,*expected))

    def part_digest(self,key,provenance_id,*,expected_coverage=None,within=None,check_cancelled=None):
        """Return the pinned source digest only for verified, complete coverage."""
        self._validate_edition(key,provenance_id)
        identity = (*key.identity(),provenance_id)
        row = self._conn.execute("SELECT first_open,end,rows,row_sha FROM completed_parts WHERE "
                                 +WHERE+" AND logical_id=?",identity).fetchone()
        if row is None:
            return None
        require(expected_coverage is None or row == expected_coverage,"history_part_changed")
        if within is not None:
            # An edition may be sparse, but cannot claim another period's rows.
            first, end = row[:2]
            require(type(first) is int and type(end) is int
                    and within[0] <= first < end <= within[1], "history_part_window")
        pin = self._conn.execute("SELECT sha FROM editions WHERE "+WHERE+" AND logical_id=?",identity).fetchone()
        require(pin is not None and type(pin[0]) is str and SHA.fullmatch(pin[0]),"history_edition_missing_or_changed")
        self._verify_part(key,*row,check_cancelled=check_cancelled)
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
        with self._write():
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
            return IngestResult(inserted,len(incoming)-inserted,gap_count,tuple(gaps))
