"""Read-only authenticated history transfer for hosts without SQLite.

The owner chooses the series and pins the signed manifest before opening.
An app-supplied path, unsigned digest, or market page is not a mount grant.
"""
from bisect import bisect_left, bisect_right
from dataclasses import dataclass
from hashlib import sha256
import hmac
from itertools import islice
import json
import os
from pathlib import Path
import stat
import struct
import tempfile
import zlib

from .schema import HistoryPage, SeriesKey, SHA, _bound, _row, require, update_row_digest

CHUNK_ROWS = 128
CHUNK_LIMIT = 64 * 1024
FILE_LIMIT = 28 * 1024 * 1024
MANIFEST_LIMIT = 1024 * 1024
MAGIC = b"TLHIST1\0"
FOOTER = struct.Struct(">8sI32s")
DOMAIN = b"TradeLab read-only historical archive v1\0"


@dataclass(frozen=True, slots=True)
class Coverage:
    first_open_ms: int
    end_ms: int
    row_count: int
    row_sha256: str
    gaps: int
    manifest_sha256: str


def _json(value):
    return json.dumps(value, ensure_ascii=True, separators=(",", ":"), allow_nan=False).encode("ascii")


def _auth(secret, raw):
    require(type(secret) is bytes and len(secret) == 32, "history_seal_key")
    return hmac.digest(secret, DOMAIN + raw, "sha256")


def seal_rows(destination, *, secret, series, rows, source_receipt_sha256):
    """Seal a trusted never-mixed row stream. The caller verifies source receipts."""
    require(isinstance(series, SeriesKey), "history_seal_series")
    require(type(source_receipt_sha256) is str and SHA.fullmatch(source_receipt_sha256),
            "history_seal_provenance")
    _auth(secret, b"")
    target = Path(destination)
    # Callers use a dedicated private directory/store and a new generation name.
    lock = target.with_name(target.name + ".lock")
    os.close(os.open(lock, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600))
    staging = None
    try:
        require(not target.exists() and not target.is_symlink(), "history_seal_exists")
        fd, staging = tempfile.mkstemp(prefix=".tl-history-", dir=target.parent)
        with os.fdopen(fd, "wb") as out:
            stream = iter(rows)
            chunks, previous, count, gaps = [], None, 0, 0
            row_digest = sha256()
            while batch := tuple(_row(item, series.timeframe_ms) for item in islice(stream, CHUNK_ROWS)):
                for row in batch:
                    require(previous is None or row.open_ms >= previous, "history_seal_order")
                    gaps += int(previous is not None and row.open_ms != previous)
                    previous = row.end_ms
                    update_row_digest(row_digest, row)
                plain = _json(batch)
                compressed = zlib.compress(plain)
                require(len(compressed) <= CHUNK_LIMIT and len(plain) <= CHUNK_LIMIT,
                        "history_seal_chunk")
                offset = out.tell()
                require(offset + len(compressed) < FILE_LIMIT and len(chunks) < 8192,
                        "history_seal_full")
                out.write(compressed)
                chunks.append([batch[0].open_ms, batch[-1].end_ms, offset, len(compressed),
                               len(batch), sha256(compressed).hexdigest()])
                count += len(batch)
            require(bool(chunks), "history_seal_empty")
            root = [1, list(series.identity()), source_receipt_sha256, row_digest.hexdigest(),
                    count, gaps, chunks]
            manifest = _json(root)
            require(len(manifest) <= MANIFEST_LIMIT and out.tell()+len(manifest)+FOOTER.size <= FILE_LIMIT,
                    "history_seal_full")
            out.write(manifest)
            out.write(FOOTER.pack(MAGIC, len(manifest), _auth(secret, manifest)))
            out.flush()
            os.fsync(out.fileno())
        require(not target.exists() and not target.is_symlink(), "history_seal_exists")
        os.replace(staging, target)
        staging = None
        return Coverage(chunks[0][0], chunks[-1][1], count, root[3], gaps,
                        sha256(manifest).hexdigest())
    finally:
        if staging is not None:
            Path(staging).unlink(missing_ok=True)
        lock.unlink(missing_ok=True)


class SealedHistory:
    """Verify manifest at mount; verify each compressed block before decoding."""
    def __init__(self, path, *, secret, series, expected_manifest_sha256,
                 check_cancelled=None):
        require(isinstance(series, SeriesKey), "history_seal_series")
        require(type(expected_manifest_sha256) is str and SHA.fullmatch(expected_manifest_sha256),
                "history_seal_manifest_pin")
        if check_cancelled is not None:
            check_cancelled()
        flags = os.O_RDONLY | getattr(os, "O_NOFOLLOW", 0) | getattr(os, "O_NONBLOCK", 0)
        fd = os.open(path, flags)
        self._file = os.fdopen(fd, "rb", buffering=0)
        try:
            st = os.fstat(fd)
            require(stat.S_ISREG(st.st_mode) and st.st_uid == os.getuid() and st.st_mode & 0o077 == 0
                    and FOOTER.size < st.st_size <= FILE_LIMIT, "history_seal_file")
            self._file.seek(st.st_size-FOOTER.size)
            tail = self._file.read(FOOTER.size)
            require(len(tail) == FOOTER.size, "history_seal_footer")
            magic, length, tag = FOOTER.unpack(tail)
            at = st.st_size-FOOTER.size-length
            require(magic == MAGIC and 0 < length <= MANIFEST_LIMIT and at > 0, "history_seal_footer")
            self._file.seek(at)
            raw = self._file.read(length)
            pin = sha256(raw).hexdigest()
            require(len(raw) == length and hmac.compare_digest(_auth(secret, raw), tag)
                    and hmac.compare_digest(pin, expected_manifest_sha256), "history_seal_not_authenticated")
            # Parse only after authentication; any caller deadline or
            # cancellation escapes unchanged and retires the descriptor.
            if check_cancelled is not None:
                check_cancelled()
            data = json.loads(raw)
            require(isinstance(data, list) and len(data) == 7 and type(data[0]) is int
                    and data[0] == 1 and data[1] == list(series.identity()), "history_seal_series")
            _, _, source_sha, row_sha, count, gaps, chunks = data
            require(all(type(s) is str and SHA.fullmatch(s) for s in (source_sha,row_sha))
                    and isinstance(chunks, list) and 0 < len(chunks) <= 8192
                    and type(count) is int and type(gaps) is int and 0 <= gaps < count,
                    "history_seal_metadata")
            firsts, ends, state, total_rows = [], [], 0, 0
            frame = series.timeframe_ms
            for index, entry in enumerate(chunks):
                if check_cancelled is not None and index % CHUNK_ROWS == 0:
                    check_cancelled()
                require(isinstance(entry, list) and len(entry) == 6, "history_seal_index")
                first, end, offset, span, rows, digest = entry
                require(all(type(value) is int for value in entry[:5])
                        and 0 <= first < end and first % frame == end % frame == 0
                        and (not ends or first >= ends[-1]) and offset == state
                        and 0 < span <= CHUNK_LIMIT and 0 < rows <= CHUNK_ROWS
                        and (end-first)//frame >= rows
                        and type(digest) is str and SHA.fullmatch(digest), "history_seal_index")
                firsts.append(first)
                ends.append(end)
                state += span
                total_rows += rows
            require(state == at and count == total_rows, "history_seal_index")
            if check_cancelled is not None:
                check_cancelled()
            self._offsets, self._starts, self._ends = tuple(chunks), tuple(firsts), tuple(ends)
            self._series = series
            self.coverage = Coverage(firsts[0],ends[-1],count,row_sha,gaps,pin)
            self.source_receipt_sha256 = source_sha
        except BaseException:
            self._file.close()
            raise

    def __enter__(self):
        return self

    def close(self):
        self._file.close()

    def __exit__(self, *_):
        self.close()

    def _rows(self, index, check_cancelled=None):
        if check_cancelled is not None:
            check_cancelled()
        first,end,offset,size,count,digest = self._offsets[index]
        self._file.seek(offset)
        packed = self._file.read(size)
        require(len(packed) == size and hmac.compare_digest(sha256(packed).hexdigest(),digest),
                "history_seal_corrupt_data")
        if check_cancelled is not None:
            check_cancelled()
        try:
            decoder = zlib.decompressobj()
            raw = decoder.decompress(packed, CHUNK_LIMIT+1)
            require(decoder.eof and not decoder.unused_data and not decoder.unconsumed_tail
                    and len(raw) <= CHUNK_LIMIT, "history_seal_corrupt_data")
            values = json.loads(raw)
        except (ValueError, zlib.error) as exc:
            raise ValueError("history_seal_corrupt_data") from exc
        require(isinstance(values,list) and len(values) == count, "history_seal_corrupt_data")
        if check_cancelled is not None:
            check_cancelled()
        rows = tuple(_row(item,self._series.timeframe_ms) for item in values)
        require(rows[0].open_ms == first and rows[-1].end_ms == end
                and all(a.end_ms <= b.open_ms for a,b in zip(rows,rows[1:])),
                "history_seal_corrupt_data")
        if check_cancelled is not None:
            check_cancelled()
        return rows

    def iter_rows(self, key, *, from_open_ms=None, before_open_ms=None, closed_at_ms=None,
                  check_cancelled=None):
        """Authenticate each needed block before yielding any of its rows.

        A caller may supply the same job interruption check used by its
        evaluator. No new budget or deadline is created by opening a block.
        """
        require(key == self._series, "history_seal_series")
        start,before,closed = map(_bound, (from_open_ms,before_open_ms,closed_at_ms))
        # The closed-at watermark caps open times inclusively. If that cap
        # and the exclusive end leave no possible opens, do not authenticate
        # or inflate any block outside the requested intersection.
        # Every authenticated row open is frame-aligned. The requested
        # lower bound need not be; round the index search to the first
        # eligible open, not the enclosing (ineligible) candle.
        frame = key.timeframe_ms
        earliest = 0 if start is None else ((start + frame - 1) // frame) * frame
        if ((before is not None and before <= earliest)
                or (closed is not None and closed - frame < earliest)):
            return
        lo = bisect_right(self._ends,earliest)
        hi = len(self._offsets) if before is None else bisect_left(self._starts,before)
        if closed is not None:
            hi = min(hi,bisect_right(self._starts,closed-frame))
        for i in range(lo,hi):
            for row in self._rows(i, check_cancelled):
                if ((start is None or row.open_ms >= start)
                        and (before is None or row.open_ms < before)
                        and (closed is None or row.end_ms <= closed)):
                    yield row

    iter_rows_checked = iter_rows

    def read_page(self, key, *, before_open_ms=None, limit=128, closed_at_ms=None):
        return self.read_page_checked(key, before_open_ms=before_open_ms, limit=limit,
                                      closed_at_ms=closed_at_ms, check_cancelled=None)

    def read_page_checked(self, key, *, before_open_ms=None, limit=128, closed_at_ms=None,
                          check_cancelled):
        require(key == self._series, "history_seal_series")
        require(type(limit) is int and 1 <= limit <= CHUNK_ROWS, "history_cursor")
        before,closed = map(_bound,(before_open_ms,closed_at_ms))
        hi = len(self._offsets) if before is None else bisect_left(self._starts,before)
        if closed is not None:
            hi = min(hi,bisect_right(self._starts,closed-key.timeframe_ms))
        result = []
        for i in range(hi-1,-1,-1):
            for row in reversed(self._rows(i, check_cancelled)):
                if check_cancelled is not None:
                    check_cancelled()
                if ((before is None or row.open_ms < before)
                        and (closed is None or row.end_ms <= closed)):
                    result.append(row)
                    if len(result) > limit:
                        return HistoryPage(tuple(reversed(result[:limit])),result[limit-1].open_ms,True)
        return HistoryPage(tuple(reversed(result)),None,False)
