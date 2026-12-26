"""Private, append-only DuckDB/Parquet snapshots of owner-approved development inputs.

No holdout registry, data fetch, shared DuckDB writer, or arbitrary SQL access.
POSIX flock is for a private local filesystem, not a distributed filesystem.
"""
from __future__ import annotations

from dataclasses import dataclass
from datetime import datetime, timezone
import fcntl
from hashlib import file_digest, sha256
from itertools import groupby
import json
import os
from pathlib import Path
import re
import stat
import tempfile

from market_data import load_dataset

_HASH = re.compile(r"[0-9a-f]{64}\Z")
_PART = re.compile(r"[0-9]{4}-(0[1-9]|1[0-2])\.parquet\Z")
_SCHEMA = "tradelab.development-parquet.v1"


@dataclass(frozen=True)
class DevelopmentApproval:
    """Trusted owner input, never an approval synthesized by a research worker.

    The two hashes must be for the exact development CSV and its manifest.
    Keep final datasets and their manifests in a separate OS access scope.
    """
    csv_sha256: str
    manifest_sha256: str
    study_bars: int


def _encoded(value):
    return json.dumps(value, sort_keys=True, separators=(",", ":"), allow_nan=False).encode()


def _hash(path):
    fd = os.open(path, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
    with os.fdopen(fd, "rb") as f:
        if not stat.S_ISREG(os.fstat(f.fileno()).st_mode):
            raise ValueError("warehouse artifact must be a regular file")
        return file_digest(f, "sha256").hexdigest()


def _fsync(path):
    with Path(path).open("rb") as f:
        os.fsync(f.fileno())


def _fsync_dir(path):
    fd = os.open(path, os.O_RDONLY | os.O_DIRECTORY)
    try:
        os.fsync(fd)
    finally:
        os.close(fd)


def _stamp(value):
    if not isinstance(value, datetime) or value.utcoffset() is None:
        raise ValueError("query boundary must be a timezone-aware datetime")
    return value.astimezone(timezone.utc)


def _connect():
    import duckdb
    conn = duckdb.connect(":memory:", config={"threads": 1,
                                              "autoload_known_extensions": False,
                                              "autoinstall_known_extensions": False})
    conn.execute("SET TimeZone = 'UTC'")
    return conn


class Warehouse:
    def __init__(self, root):
        self.root = Path(root).absolute()
        self.root.mkdir(mode=0o700, parents=True, exist_ok=True)
        st = self.root.lstat()
        if not stat.S_ISDIR(st.st_mode) or st.st_mode & 0o077 or st.st_uid != os.getuid():
            raise ValueError("warehouse root must be owner-only")

    def publish_development(self, csv_path, manifest_path, *, approval):
        if (not isinstance(approval, DevelopmentApproval)
                or not isinstance(approval.csv_sha256, str)
                or not isinstance(approval.manifest_sha256, str)
                or not _HASH.fullmatch(approval.csv_sha256)
                or not _HASH.fullmatch(approval.manifest_sha256)
                or type(approval.study_bars) is not int or approval.study_bars < 500):
            raise ValueError("explicit owner development allowlist entry required")
        data = load_dataset(csv_path, manifest_path)
        src = data.receipt
        if (src["sha256"] != approval.csv_sha256 or src["manifest_sha256"] != approval.manifest_sha256
                or len(data.bars) != approval.study_bars*4//5):
            raise ValueError("input is not the exact approved development partition")
        final = self.root / approval.csv_sha256
        fd = os.open(self.root / ".publish.lock", os.O_CREAT | os.O_RDWR | os.O_NOFOLLOW, 0o600)
        with os.fdopen(fd, "rb+") as lock:
            fcntl.flock(lock, fcntl.LOCK_EX)
            if os.path.lexists(final):
                published = self.receipt(approval.csv_sha256)
                if published["source"] != src or published["study_bars"] != approval.study_bars:
                    raise ValueError("source already published under different metadata")
                self._segments(published, final)
                return published
            with tempfile.TemporaryDirectory(dir=self.root, prefix=".stage-") as stage:
                stage = Path(stage)
                dest = stage / "version"
                dest.mkdir(mode=0o700)
                partitions = []
                with _connect() as db:
                    db.execute("""CREATE TABLE bars (
                        opened TIMESTAMPTZ, closed TIMESTAMPTZ, open DOUBLE, high DOUBLE,
                        low DOUBLE, close DOUBLE, volume DOUBLE)""")
                    for month, group in groupby(data.bars, key=lambda b: b.time.strftime("%Y-%m")):
                        rows = [(b.time,b.close_time,b.open,b.high,b.low,b.close,b.volume)
                                for b in group]
                        file = dest / (month + ".parquet")
                        db.executemany("INSERT INTO bars VALUES (?,?,?,?,?,?,?)", rows)
                        db.execute("""COPY (SELECT * FROM bars ORDER BY opened)
                            TO ? (FORMAT PARQUET, COMPRESSION ZSTD)""", [str(file)])
                        persisted = db.execute(
                            "SELECT * FROM read_parquet(?) ORDER BY opened", [str(file)]
                        ).fetchall()
                        if persisted != rows:
                            raise ValueError("Parquet round-trip changed audited rows")
                        os.chmod(file, 0o600)
                        _fsync(file)
                        partitions.append({"file":file.name,"rows":len(rows),"bytes":file.stat().st_size,
                                           "first_open":rows[0][0].isoformat(),
                                           "last_close_exclusive":rows[-1][1].isoformat(),
                                           "sha256":_hash(file)})
                        db.execute("DELETE FROM bars")
                payload = {"schema":_SCHEMA, "dataset_id":approval.csv_sha256,
                           "partition":"development_only", "study_bars":approval.study_bars,
                           "source":src, "segments":partitions}
                receipt = {**payload, "receipt_sha256":sha256(_encoded(payload)).hexdigest()}
                path = dest / "receipt.json"
                path.write_bytes(_encoded(receipt) + b"\n")
                os.chmod(path, 0o600)
                _fsync(path)
                _fsync_dir(dest)
                os.rename(dest, final)
                _fsync_dir(self.root)
                return receipt

    def receipt(self, dataset_id, *, expected_receipt_sha256=None):
        if not isinstance(dataset_id, str) or not _HASH.fullmatch(dataset_id):
            raise ValueError("invalid dataset identifier")
        directory = self.root / dataset_id
        if not stat.S_ISDIR(directory.lstat().st_mode):
            raise ValueError("warehouse version must be a directory")
        fd = os.open(directory / "receipt.json", os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
        with os.fdopen(fd, "rb") as f:
            if not stat.S_ISREG(os.fstat(f.fileno()).st_mode):
                raise ValueError("warehouse receipt must be a regular file")
            raw = f.read(4*1024*1024 + 1)
        if len(raw)>4*1024*1024:
            raise ValueError("warehouse receipt exceeds limit")
        envelope = json.loads(raw)
        digest = envelope.pop("receipt_sha256", None)
        if (digest != sha256(_encoded(envelope)).hexdigest()
                or (expected_receipt_sha256 is not None and digest != expected_receipt_sha256)
                or envelope.get("dataset_id") != dataset_id
                or envelope.get("schema") != _SCHEMA
                or envelope.get("partition") != "development_only"
                or envelope["source"]["sha256"] != dataset_id):
            raise ValueError("warehouse receipt integrity check failed")
        return {**envelope, "receipt_sha256":digest}

    def _segments(self, receipt, directory, start=None, end=None):
        paths = []
        previous = None
        total = 0
        for part in receipt["segments"]:
            name = part["file"]
            if (not isinstance(name,str) or not _PART.fullmatch(name)
                    or (previous is not None and name <= previous)):
                raise ValueError("invalid partition metadata")
            previous = name
            total += part["rows"]
            if ((start is not None and datetime.fromisoformat(part["last_close_exclusive"]) <= start)
                    or (end is not None and datetime.fromisoformat(part["first_open"]) >= end)):
                continue
            path = directory / name
            if _hash(path) != part["sha256"] or path.stat().st_size != part["bytes"]:
                raise ValueError("Parquet partition integrity check failed")
            paths.append(str(path))
        if total != receipt["source"]["bar_count"]:
            raise ValueError("partition row count mismatch")
        return paths

    def query(self, dataset_id, *, start=None, end=None, limit=10_000,
              expected_receipt_sha256=None):
        """Return ordered OHLCV tuples; open times filter the half-open range."""
        if type(limit) is not int or not 1<=limit<=100_000:
            raise ValueError("query limit must be between 1 and 100000")
        start = _stamp(start) if start is not None else None
        end = _stamp(end) if end is not None else None
        if start is not None and end is not None and start>=end:
            raise ValueError("query interval must be nonempty")
        receipt = self.receipt(dataset_id, expected_receipt_sha256=expected_receipt_sha256)
        paths = self._segments(receipt, self.root / dataset_id, start, end)
        if not paths:
            return []
        with _connect() as db:
            return db.execute("""SELECT opened, closed, open, high, low, close, volume
                FROM read_parquet(?) WHERE (? IS NULL OR opened >= ?)
                   AND (? IS NULL OR opened < ?) ORDER BY opened LIMIT ?""",
                              [paths,start,start,end,end,limit]).fetchall()

    def closed_report(self, pinned, *, as_of, period=14):
        """Use owner-pinned development receipts only. Never truncate to a silent prefix."""
        from datetime import timedelta
        from closed_intelligence import confluence
        from market_data import Dataset, MarketBar, FRAMES

        cut = _stamp(as_of)
        if not isinstance(pinned, dict) or not 1 <= len(pinned) <= len(FRAMES):
            raise ValueError("pinned frame receipts required")
        frames = []
        for key, digest in pinned.items():
            if not isinstance(digest, str) or not digest:
                raise ValueError("missing receipt digest")
            item = self.receipt(key, expected_receipt_sha256=digest)
            if item["partition"] != "development_only":
                raise ValueError("development only")
            src = item["source"]
            last_open = cut - timedelta(seconds=FRAMES[src["timeframe"]])
            data = self.query(key, end=last_open + timedelta(microseconds=1),
                              limit=100000, expected_receipt_sha256=digest)
            if len(data) == 100000 and data[-1][1] < cut and src["bar_count"] > len(data):
                raise ValueError("range exceeds closed-report capacity")
            frames.append(Dataset(tuple(MarketBar(start, o, h, l, c, v, end)
                                        for start, end, o, h, l, c, v in data), src))
        return dict(confluence(frames, as_of=cut, period=period), receipts=dict(pinned))
