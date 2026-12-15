"""Bounded, provenance-labelled exchange for the local historical store.

CSV/Parquet are interchangeable archival formats, not proof of a broker grant.
A caller must explicitly pin the full series identity and file SHA-256.
DuckDB is an optional local reader/writer; it is not shipped on Android.
"""
from __future__ import annotations

from contextlib import contextmanager
import csv
import hashlib
from itertools import islice
import os
from pathlib import Path
import re
import stat
import tempfile

from .schema import _row
from .store import INGEST_ROWS

PART_BYTES = 8 << 20
BATCH = 512
_FIELDS = (
    "provider", "venue", "symbol", "timeframe_ms", "open_ms", "end_ms",
    "open", "high", "low", "close", "volume",
)
_TYPES = ("VARCHAR", "VARCHAR", "VARCHAR", "BIGINT", "BIGINT", "BIGINT",
          "VARCHAR", "VARCHAR", "VARCHAR", "VARCHAR", "VARCHAR")
_SHA = re.compile(r"[0-9a-f]{64}")
_DEC = re.compile(r"(?:0|[1-9][0-9]{0,31})(?:\.[0-9]{0,31}[1-9])?")
_INTEGER = re.compile(r"0|[1-9][0-9]{0,17}")


def _key_fields(key):
    return key.provider, key.venue, key.symbol, key.timeframe_ms


def _int(value):
    if type(value) is int:
        if 0 <= value < 10**18:
            return value
    elif type(value) is str and _INTEGER.fullmatch(value):
        return int(value)
    raise ValueError("invalid historical integer")


def _decode(row, key, previous=None):
    if len(row) != len(_FIELDS):
        raise ValueError("historical row shape mismatch")
    if (*row[:3], _int(row[3])) != _key_fields(key):
        raise ValueError("history belongs to a different source series")
    opened, ended = _int(row[4]), _int(row[5])
    if (opened % key.timeframe_ms or ended != opened + key.timeframe_ms or
            (previous is not None and opened < previous)):
        raise ValueError("historical interval overlaps or is not ordered")
    decimals = (*row[6:10], None if row[10] == "" else row[10])
    if any(type(x) is not str or not _DEC.fullmatch(x) or x == "0"
           for x in decimals[:4]):
        raise ValueError("noncanonical historical price")
    if decimals[4] is not None and (
            type(decimals[4]) is not str or not _DEC.fullmatch(decimals[4])):
        raise ValueError("noncanonical historical volume")
    return _row((opened, ended, *decimals), key.timeframe_ms)


def _digest(path):
    h = hashlib.sha256()
    read = 0
    with path.open("rb") as raw:
        for block in iter(lambda: raw.read(65536), b""):
            read += len(block)
            if read > PART_BYTES:
                raise ValueError("historical exchange part exceeds 8 MiB")
            h.update(block)
    return h.hexdigest()


@contextmanager
def _verified_snapshot(path, expected):
    if type(expected) is not str or not _SHA.fullmatch(expected):
        raise ValueError("history requires a pinned SHA-256")
    path = Path(path)
    if path.suffix.lower() not in (".csv", ".parquet"):
        raise ValueError("unsupported history exchange format")
    flags = os.O_RDONLY | getattr(os, "O_NOFOLLOW", 0) | getattr(os, "O_NONBLOCK", 0)
    with tempfile.TemporaryDirectory(prefix="tl-history-exchange-") as stage:
        local = Path(stage, "validated" + path.suffix.lower())
        fd = os.open(path, flags)
        with os.fdopen(fd, "rb") as raw, local.open("xb") as out:
            entry = os.fstat(raw.fileno())
            if not stat.S_ISREG(entry.st_mode) or not (0 < entry.st_size <= PART_BYTES):
                raise ValueError("expected a bounded ordinary history file")
            copied = 0
            checksum = hashlib.sha256()
            for block in iter(lambda: raw.read(65536), b""):
                copied += len(block)
                if copied > PART_BYTES:
                    raise ValueError("history part grew beyond its limit")
                checksum.update(block)
                out.write(block)
            if copied != entry.st_size or checksum.hexdigest() != expected:
                raise ValueError("historical exchange checksum mismatch")
        yield local


def _csv_rows(path):
    with path.open("r", encoding="utf-8", newline="") as stream:
        # The strict writer never emits a multiline or very long record. Limit
        # before parsing so a pathological untrusted record can't grow a row.
        def lines():
            while line := stream.readline(1025):
                if len(line) > 1024 or not line.endswith("\n"):
                    raise ValueError("historical CSV record exceeds bounded shape")
                yield line
        reader = csv.reader(lines(), strict=True)
        if tuple(next(reader, [])) != _FIELDS:
            raise ValueError("historical CSV schema mismatch")
        yield from reader


def _duckdb():
    try:
        import duckdb
    except ImportError as exc:
        raise RuntimeError("Parquet requires the optional TradeLab DuckDB worker") from exc
    return duckdb.connect(":memory:", config={"threads": 1, "memory_limit": "32MB",
                                             "temp_directory": "",
                                             "enable_object_cache": False})


def _parquet_rows(path):
    with _duckdb() as db:
        schema = db.execute("DESCRIBE SELECT * FROM read_parquet(?)", [str(path)]).fetchall()
        if tuple((row[0], row[1]) for row in schema) != tuple(zip(_FIELDS, _TYPES)):
            raise ValueError("historical Parquet schema mismatch")
        query = db.execute("SELECT * FROM read_parquet(?)", [str(path)])
        while batch := query.fetchmany(BATCH):
            yield from batch


def import_part(store, key, path, *, sha256, part_id, allow_gaps=False):
    """Verify first, then let the store publish one atomic, immutable part."""
    with _verified_snapshot(path, sha256) as local:
        source = _parquet_rows if local.suffix == ".parquet" else _csv_rows
        def rows():
            previous = None
            for values in source(local):
                row = _decode(values, key, previous)
                previous = row[1]
                yield row
        return store.ingest(key, rows(), provenance_id=part_id, sha256=sha256,
                            allow_gaps=allow_gaps)


def export_part(key, rows, destination):
    """Export one part; reject oversize, mixed, or unordered inputs without truncation."""
    output = Path(destination)
    suffix = output.suffix.lower()
    if suffix not in (".csv", ".parquet"):
        raise ValueError("unsupported history exchange format")
    # The reservation protects against other exporters using this helper.
    # The destination must be an operator-selected writable local directory.
    lock = output.with_name(output.name + ".reserving")
    flags = os.O_CREAT | os.O_EXCL | os.O_WRONLY
    os.close(os.open(lock, flags, 0o600))
    try:
        if output.exists() or output.is_symlink():
            raise FileExistsError(output)
        with tempfile.TemporaryDirectory(prefix=".tl-transfer-", dir=output.parent) as stage:
            staged = Path(stage, "export" + suffix)
            previous = None
            def records():
                nonlocal previous
                for row in rows:
                    given = (*_key_fields(key), *row)
                    normalized = _decode(given, key, previous)
                    previous = normalized[1]
                    yield (*_key_fields(key), *normalized)
            written = 0
            if suffix == ".csv":
                with staged.open("x", newline="", encoding="utf-8") as stream:
                    writer = csv.writer(stream, lineterminator="\n")
                    writer.writerow(_FIELDS)
                    for record in records():
                        writer.writerow(record)
                        written += 1
                        if written > INGEST_ROWS:
                            raise ValueError("split export into bounded historical parts")
                        if stream.tell() > PART_BYTES:
                            raise ValueError("historical exchange part exceeds 8 MiB")
            else:
                with _duckdb() as db:
                    db.execute("CREATE TABLE bars (" + ", ".join(
                        f'"{name}" {dtype}' for name, dtype in zip(_FIELDS, _TYPES)
                    ) + ")")
                    cursor = records()
                    byte_budget = 0
                    while batch := list(islice(cursor, BATCH)):
                        byte_budget += sum(
                            len(str(field).encode("utf-8")) + 1
                            for record in batch for field in record
                        )
                        if byte_budget > PART_BYTES:
                            raise ValueError("historical exchange part exceeds row budget")
                        db.executemany("INSERT INTO bars VALUES (?,?,?,?,?,?,?,?,?,?,?)", batch)
                        written += len(batch)
                        if written > INGEST_ROWS:
                            raise ValueError("split export into bounded historical parts")
                    db.execute('COPY (SELECT * FROM bars ORDER BY open_ms) TO ? (FORMAT PARQUET, COMPRESSION ZSTD)',
                               [str(staged)])
            if written == 0:
                raise ValueError("cannot export empty history")
            sha = _digest(staged)
            with staged.open("rb") as raw:
                os.fsync(raw.fileno())
            # Private staging is on the same filesystem; no os.link dependency.
            if output.exists() or output.is_symlink():
                raise FileExistsError(output)
            os.replace(staged, output)
            return {"rows": written, "sha256": sha}
    finally:
        lock.unlink()
