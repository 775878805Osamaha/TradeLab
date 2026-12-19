"""Verified, bounded official Binance Spot kline archives.

The companion SHA-256 verifies transport bytes; it is not an exchange
signature. Persist the logical provenance ID and SHA together when importing.
Use a transaction for source registration plus candle insertion; an updated
checksum never authorizes replacing a previously pinned edition.
"""

from contextlib import contextmanager
from dataclasses import dataclass
from datetime import date, datetime, timezone
from decimal import Decimal
import hashlib
import re
import struct
import tempfile
import time
from urllib.error import HTTPError, URLError
from urllib.request import HTTPSHandler, HTTPRedirectHandler, ProxyHandler, Request, build_opener
from zipfile import BadZipFile, ZIP_DEFLATED, ZIP_STORED, ZipFile
import zlib

ORIGIN = "https://data.binance.vision"
SYMBOLS = frozenset(("BTCUSDT", "ETHUSDT"))
INTERVAL_MS = {
    "1m": 60_000, "3m": 180_000, "5m": 300_000, "15m": 900_000,
    "30m": 1_800_000, "1h": 3_600_000, "4h": 14_400_000, "1d": 86_400_000,
}
MAX_ARCHIVE_BYTES = 16 * 1024 * 1024
MAX_CSV_BYTES = 32 * 1024 * 1024
MAX_LINE_BYTES = 1_024
MAX_CHECKSUM_BYTES = 256
_CHUNK = 64 * 1024
_MICROSECOND_CUTOVER = date(2025, 1, 1)
_EPOCH = date(1970, 1, 1)
_UINT = re.compile(rb"(?:0|[1-9][0-9]{0,18})\Z")
_DECIMAL = re.compile(rb"(?:0|[1-9][0-9]*)(?:\.[0-9]+)?\Z")
_SHA256 = re.compile(rb"[0-9a-fA-F]{64}\Z")
_EOCD = struct.Struct("<4s4H2LH")


class BinanceArchiveError(ValueError):
    """Missing, corrupt or unsupported data; do not publish any rows."""


@dataclass(frozen=True)
class BinanceArchiveKey:
    symbol: str
    interval: str
    bucket: str
    period: str

    def __post_init__(self):
        if (not isinstance(self.symbol, str) or self.symbol not in SYMBOLS or
                not isinstance(self.interval, str) or self.interval not in INTERVAL_MS or
                self.bucket not in ("daily", "monthly") or not isinstance(self.period, str)):
            raise BinanceArchiveError("unsupported Binance Spot archive key")
        try:
            first = self.start_date
            # Validate a canonical period before deriving a network URL.
            canonical = first.isoformat()
            if self.period != (canonical if self.bucket == "daily" else canonical[:7]):
                raise ValueError
            if first < date(2017, 1, 1):
                raise ValueError
            self.end_date
        except (ValueError, OverflowError) as exc:
            raise BinanceArchiveError("invalid Binance UTC archive period") from exc

    @property
    def start_date(self):
        return date.fromisoformat(self.period if self.bucket == "daily" else self.period + "-01")

    @property
    def end_date(self):
        first = self.start_date
        if self.bucket == "daily":
            return date.fromordinal(first.toordinal() + 1)
        if first.month == 12:
            return date(first.year + 1, 1, 1)
        return date(first.year, first.month + 1, 1)

    @property
    def period_bounds_ms(self):
        """Canonical UTC half-open window shared by validation and admission."""
        return ((self.start_date - _EPOCH).days * 86_400_000,
                (self.end_date - _EPOCH).days * 86_400_000)

    @property
    def interval_ms(self):
        return INTERVAL_MS[self.interval]

    @property
    def stem(self):
        return f"{self.symbol}-{self.interval}-{self.period}"

    @property
    def filename(self):
        return self.stem + ".zip"

    @property
    def url(self):
        return (f"{ORIGIN}/data/spot/{self.bucket}/klines/"
                f"{self.symbol}/{self.interval}/{self.filename}")

    @property
    def provenance_id(self):
        # Case, period and bucket are literal in the official logical URL.
        return f"binance-spot-klines/{self.bucket}/{self.stem}"

    def require_closed(self, now):
        clock = datetime.now(timezone.utc) if now is None else now
        if (not isinstance(clock, datetime) or clock.tzinfo is None or
                clock.utcoffset() is None):
            raise BinanceArchiveError("archive validation clock must be timezone-aware")
        if self.end_date > clock.astimezone(timezone.utc).date():
            raise BinanceArchiveError("Binance archive UTC period has not closed")


def _parse_checksum(key, checksum, expected_sha256):
    if not isinstance(checksum, bytes) or len(checksum) > MAX_CHECKSUM_BYTES:
        raise BinanceArchiveError("invalid Binance checksum size")
    lines = checksum.splitlines()
    if len(lines) != 1:
        raise BinanceArchiveError("invalid Binance checksum record count")
    fields = lines[0].split()
    if len(fields) != 2 or not _SHA256.fullmatch(fields[0]):
        raise BinanceArchiveError("invalid Binance checksum format")
    name = fields[1]
    if name.startswith(b"*"):
        name = name[1:]
    if name != key.filename.encode("ascii"):
        raise BinanceArchiveError("Binance checksum names a different archive")
    value = fields[0].decode("ascii").lower()
    if expected_sha256 is not None:
        if not isinstance(expected_sha256, str) or value != expected_sha256:
            raise BinanceArchiveError("Binance archive edition differs from pinned SHA-256")
    return value


def _positive_decimal(raw, *, permit_zero=False):
    if len(raw) > 64 or not _DECIMAL.fullmatch(raw):
        raise BinanceArchiveError("invalid Binance decimal field")
    # Only textual changes: no rounding, scientific notation or binary float.
    plain = raw.decode("ascii")
    if "." in plain:
        plain = plain.rstrip("0").rstrip(".")
    if not permit_zero and plain == "0":
        raise BinanceArchiveError("non-positive Binance price")
    return plain


def _uint(raw):
    if not _UINT.fullmatch(raw):
        raise BinanceArchiveError("invalid Binance integer field")
    return int(raw)


def _inspect_eocd(source):
    """Reject large/multi-volume central directories before ZipFile allocates."""
    source.seek(0, 2)
    total = source.tell()
    length = min(total, _EOCD.size + 4096)
    source.seek(total - length)
    trailer = source.read(length)
    mark = trailer.rfind(b"PK\x05\x06")
    if mark < 0 or len(trailer) - mark < _EOCD.size:
        raise BinanceArchiveError("invalid Binance ZIP trailer")
    _, disk, directory_disk, disk_entries, entries, size, offset, comment = (
        _EOCD.unpack_from(trailer, mark)
    )
    if ((disk, directory_disk, disk_entries, entries) != (0, 0, 1, 1) or
            not 0 < size <= 8192 or offset <= 0 or
            offset + size != total - length + mark or
            comment != len(trailer) - mark - _EOCD.size):
        raise BinanceArchiveError("unsupported Binance ZIP directory")
    source.seek(0)


def _rows(key, source, check):
    start, end = key.period_bounds_ms
    width = key.interval_ms
    unit = 1000 if key.start_date >= _MICROSECOND_CUTOVER else 1
    max_rows = (end - start) // width
    count = used = 0
    latest = start - width
    source.seek(0)
    try:
        with ZipFile(source) as archive:
            entries = archive.infolist()
            if len(entries) != 1:
                raise BinanceArchiveError("Binance ZIP must contain one CSV")
            member = entries[0]
            file_mode = (member.external_attr >> 16) & 0o170000
            if (member.filename != key.stem + ".csv" or member.is_dir() or
                    file_mode not in (0, 0o100000) or member.flag_bits & 1 or
                    member.compress_type not in (ZIP_STORED, ZIP_DEFLATED) or
                    not 0 < member.file_size <= MAX_CSV_BYTES or
                    not 0 < member.compress_size <= MAX_ARCHIVE_BYTES):
                raise BinanceArchiveError("unexpected Binance ZIP member")
            with archive.open(member) as csv_file:
                while True:
                    check()
                    line = csv_file.readline(MAX_LINE_BYTES + 1)
                    if not line:
                        break
                    used += len(line)
                    count += 1
                    if len(line) > MAX_LINE_BYTES or used > MAX_CSV_BYTES or count > max_rows:
                        raise BinanceArchiveError("Binance CSV exceeds archive bounds")
                    parts = line.removesuffix(b"\n").removesuffix(b"\r").split(b",")
                    if len(parts) != 12:
                        raise BinanceArchiveError("invalid Binance Spot kline field count")
                    raw_open = _uint(parts[0])
                    raw_close = _uint(parts[6])
                    open_ms = raw_open // unit
                    end_ms = open_ms + width
                    if (raw_open % unit or raw_close != end_ms * unit - 1 or
                            not start <= open_ms < end or end_ms > end or
                            open_ms % width or open_ms <= latest):
                        raise BinanceArchiveError("invalid Binance candle timestamp or ordering")
                    o, h, lo, c = tuple(_positive_decimal(item) for item in parts[1:5])
                    o_num, h_num, lo_num, c_num = map(Decimal, (o, h, lo, c))
                    if lo_num > min(o_num, c_num) or h_num < max(o_num, c_num):
                        raise BinanceArchiveError("invalid Binance OHLC range")
                    volume = _positive_decimal(parts[5], permit_zero=True)
                    _uint(parts[8])
                    quote_volume, taker_base, taker_quote, _ = (
                        _positive_decimal(parts[index], permit_zero=True)
                        for index in (7, 9, 10, 11)
                    )
                    # Taker-buy turnover is a subset of total turnover in
                    # the same asset. Compare decimals without rounding.
                    if (Decimal(taker_base) > Decimal(volume) or
                            Decimal(taker_quote) > Decimal(quote_volume)):
                        raise BinanceArchiveError("Binance taker-buy volume exceeds candle total")
                    latest = open_ms
                    yield open_ms, end_ms, o, h, lo, c, volume
    except (BadZipFile, NotImplementedError, EOFError, zlib.error) as exc:
        raise BinanceArchiveError("corrupt Binance ZIP or CRC mismatch") from exc
    if used != member.file_size or count == 0:
        raise BinanceArchiveError("incomplete Binance CSV member")


@dataclass(frozen=True)
class VerifiedBinanceArchive:
    key: BinanceArchiveKey
    sha256: str
    row_count: int
    _spool: object

    @property
    def provenance_id(self):
        return self.key.provenance_id

    def iter_rows(self, *, check_cancelled=lambda: None):
        """Read trusted rows while the archive context is open.

        The entire immutable spool, including ZIP CRC and candle shape,
        was validated before issuing this handle. Consume serially.
        """
        return _rows(self.key, self._spool, check_cancelled)


@contextmanager
def verify_binance_archive(
    key, binary_source, checksum, *, expected_sha256=None, now=None,
    check_cancelled=lambda: None, spool_directory=None,
):
    """Validate a local seekless binary input, never extracting ZIP paths."""
    key.require_closed(now)
    expected = _parse_checksum(key, checksum, expected_sha256)
    digest = hashlib.sha256()
    with tempfile.SpooledTemporaryFile(max_size=512 * 1024, mode="w+b", dir=spool_directory) as stage:
        size = 0
        while True:
            check_cancelled()
            block = binary_source.read(_CHUNK)
            if not block:
                break
            if not isinstance(block, bytes):
                raise BinanceArchiveError("expected Binance ZIP bytes")
            size += len(block)
            if size > MAX_ARCHIVE_BYTES:
                raise BinanceArchiveError("Binance ZIP exceeds archive limit")
            digest.update(block)
            stage.write(block)
        if expected != digest.hexdigest():
            raise BinanceArchiveError("Binance ZIP SHA-256 mismatch")
        _inspect_eocd(stage)
        count = sum(1 for _ in _rows(key, stage, check_cancelled))
        yield VerifiedBinanceArchive(key, expected, count, stage)


class _NoRedirect(HTTPRedirectHandler):
    def redirect_request(self, request, fp, code, message, headers, newurl):
        return None


@contextmanager
def _official_response(opener, url, timeout):
    request = Request(url, headers={"Accept-Encoding": "identity"}, method="GET")
    try:
        response = opener.open(request, timeout=timeout)
    except HTTPError as exc:
        exc.close()
        raise BinanceArchiveError("Binance archive transport failed") from exc
    except (URLError, TimeoutError, OSError) as exc:
        raise BinanceArchiveError("Binance archive transport failed") from exc
    with response:
        if (response.getcode() != 200 or response.geturl() != url or
                response.headers.get("Content-Encoding", "identity").lower() != "identity"):
            raise BinanceArchiveError("unexpected Binance archive response")
        yield response


class _HttpChunks:
    def __init__(self, response, check):
        # HTTPResponse.read1 lets the outer deadline detect a slow-drip
        # response between socket reads rather than after a full archive block.
        self._read = getattr(response, "read1", response.read)
        self._check = check

    def read(self, size):
        self._check()
        try:
            return self._read(size)
        except (URLError, TimeoutError, OSError) as exc:
            raise BinanceArchiveError("Binance archive transport failed") from exc


@contextmanager
def download_binance_archive(
    key, *, expected_sha256=None, now=None, timeout=10.0,
    deadline_seconds=60.0, check_cancelled=lambda: None,
    tls_context=None, spool_directory=None,
):
    """One public checksum and one public archive GET; no redirects/retries."""
    if not 0 < timeout <= 15 or not 0 < deadline_seconds <= 120:
        raise BinanceArchiveError("invalid Binance download budget")
    key.require_closed(now)
    deadline = time.monotonic() + deadline_seconds

    def check():
        check_cancelled()
        if time.monotonic() >= deadline:
            raise BinanceArchiveError("Binance archive deadline elapsed")

    # The Android caller uses system CA roots and no inherited proxy or
    # custom cert environment. The offline host keeps its current transport.
    handlers = [_NoRedirect()]
    if tls_context is not None:
        handlers.extend((ProxyHandler({}), HTTPSHandler(context=tls_context)))
    opener = build_opener(*handlers)
    check()
    with _official_response(opener, key.url + ".CHECKSUM", timeout) as response:
        incoming = _HttpChunks(response, check)
        parts = bytearray()
        while len(parts) <= MAX_CHECKSUM_BYTES:
            chunk = incoming.read(MAX_CHECKSUM_BYTES + 1 - len(parts))
            if not chunk:
                break
            parts.extend(chunk)
        checksum = bytes(parts)
    # Reject mismatch before starting even one archive streaming request.
    _parse_checksum(key, checksum, expected_sha256)
    check()
    with _official_response(opener, key.url, timeout) as response:
        # Close the HTTP connection as soon as verified staging is complete;
        # consuming the dataset later does not keep an upstream socket open.
        with verify_binance_archive(
            key, _HttpChunks(response, check), checksum, expected_sha256=expected_sha256,
            now=now, check_cancelled=check, spool_directory=spool_directory,
        ) as archive:
            response.close()
            yield archive
