"""Single edition durable staging for the Android *public* Binance reader.

Only fixed reviewed keys and pins enter this transport. A private staging
file is not a published price source: hash the complete ZIP before parsing,
then require the same strict structural/row validation as the offline path.
"""
from contextlib import ExitStack, contextmanager
import hashlib
from http.client import HTTPException, IncompleteRead
import json
import os
import re
import stat
import time
from urllib.error import HTTPError, URLError
from urllib.request import HTTPSHandler, ProxyHandler, Request, build_opener

from .binance_archive import (
    MAX_ARCHIVE_BYTES, MAX_CHECKSUM_BYTES, BinanceArchiveError, VerifiedBinanceArchive,
    _CHUNK, _NoRedirect, _inspect_eocd, _parse_checksum,
    _rows, verify_binance_archive,
)

_DIRECTORY = "public-archive-resume-v1"
_STAGE = "partial.zip"
_HEADER = 512
_CONTENT_RANGE = re.compile(r"bytes ([0-9]{1,9})-([0-9]{1,9})/([0-9]{1,9})\Z")
_CONTENT_LENGTH = re.compile(r"[0-9]{1,9}\Z")
_ETAG = re.compile(r'"[!#-~]{1,128}"\Z')
_DIRECTORY_FLAGS = os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW | os.O_CLOEXEC
_STAGE_FLAGS = os.O_RDWR | os.O_NOFOLLOW | os.O_NONBLOCK | os.O_CLOEXEC


class _Interrupted(BinanceArchiveError):
    """A transfer interruption can retain the unverified prefix."""


class _Payload:
    """Seekable view of ZIP bytes after the bounded fixed-size journal header."""

    def __init__(self, raw, size):
        self._raw = raw
        self._size = size
        self.seek(0)

    def tell(self):
        return self._raw.tell() - _HEADER

    def seek(self, offset, mode=0):
        if mode == 1:
            offset += self.tell()
        elif mode == 2:
            offset += self._size
        elif mode != 0:
            raise ValueError("wrong archive seek mode")
        if offset < 0:
            raise ValueError("negative ZIP payload seek")
        self._raw.seek(_HEADER + offset)
        return offset

    def read(self, count=-1):
        left = max(0, self._size - self.tell())
        return self._raw.read(left if count < 0 else min(count, left))

    def seekable(self):
        return True


def _length(response):
    value = response.headers.get("Content-Length", "")
    if not _CONTENT_LENGTH.fullmatch(value):
        return None
    return int(value)


def _strong_etag(response):
    value = response.headers.get("ETag", "")
    return value if _ETAG.fullmatch(value) else None


def _remove(directory):
    try:
        os.unlink(_STAGE, dir_fd=directory)
    except FileNotFoundError:
        return
    os.fsync(directory)


def _disk_header(raw, identity):
    raw.seek(0)
    prefix = raw.read(_HEADER)
    try:
        version, stored, tag, total = json.loads(prefix.rstrip(b"\x00"))
    except (ValueError, TypeError):
        return None
    if (len(prefix) != _HEADER or type(version) is not int or version != 1
            or stored != identity or type(tag) is not str or not _ETAG.fullmatch(tag)
            or type(total) is not int or not 0 < total <= MAX_ARCHIVE_BYTES - _HEADER):
        return None
    raw_size = os.fstat(raw.fileno()).st_size
    size = raw_size - _HEADER
    return (tag, total, size) if 0 < size <= total else None


def _write_header(raw, identity, tag, total):
    header = json.dumps([1, identity, tag, total], separators=(",", ":")).encode("ascii")
    if len(header) >= _HEADER:
        raise BinanceArchiveError("public history staging identity too long")
    raw.seek(0)
    raw.truncate()
    raw.write(header.ljust(_HEADER, b"\x00"))
    raw.flush()
    os.fsync(raw.fileno())


@contextmanager
def _locked_staging(root):
    import fcntl

    parent = os.open(root, _DIRECTORY_FLAGS)
    try:
        try:
            os.mkdir(_DIRECTORY, 0o700, dir_fd=parent)
            os.fsync(parent)
        except FileExistsError:
            pass
        directory = os.open(_DIRECTORY, _DIRECTORY_FLAGS, dir_fd=parent)
    finally:
        os.close(parent)
    try:
        meta = os.fstat(directory)
        if meta.st_uid != os.getuid() or stat.S_IMODE(meta.st_mode) != 0o700:
            raise BinanceArchiveError("public history staging directory unavailable")
        try:
            fcntl.flock(directory, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except OSError as exc:
            raise BinanceArchiveError("public history staging busy") from exc
        yield directory
    finally:
        os.close(directory)


def _open_stage(directory):
    fd = os.open(_STAGE, _STAGE_FLAGS | os.O_CREAT, 0o600, dir_fd=directory)
    try:
        meta = os.fstat(fd)
        if (not stat.S_ISREG(meta.st_mode) or stat.S_IMODE(meta.st_mode) != 0o600
                or meta.st_uid != os.getuid() or meta.st_nlink != 1):
            raise BinanceArchiveError("public history staging file unavailable")
        raw = os.fdopen(fd, "r+b")
        fd = None
        return raw
    finally:
        if fd is not None:
            os.close(fd)


@contextmanager
def _archive_response(opener, url, timeout, previous):
    headers = {"Accept-Encoding": "identity"}
    if previous is not None:
        headers.update({"Range": f"bytes={previous[2]}-", "If-Range": previous[0]})
    request = Request(url, headers=headers, method="GET")
    try:
        response = opener.open(request, timeout=timeout)
    except HTTPError as exc:
        code = exc.code
        exc.close()
        if code in (408, 429, 500, 502, 503, 504):
            raise _Interrupted("public history transfer interrupted") from exc
        raise BinanceArchiveError("public history transfer response rejected") from exc
    except (OSError, TimeoutError, URLError, HTTPException) as exc:
        raise _Interrupted("public history transfer interrupted") from exc
    with response:
        if (response.getcode() not in (200, 206) or response.geturl() != url
                or response.headers.get("Content-Encoding", "identity").lower() != "identity"):
            raise BinanceArchiveError("public history transfer response rejected")
        yield response


def _partial_response(response, previous):
    if previous is None:
        raise BinanceArchiveError("unexpected public history Range response")
    tag, total, size = previous
    header = response.headers.get("Content-Range", "")
    match = _CONTENT_RANGE.fullmatch(header)
    if (not match or tuple(map(int, match.groups())) != (size, total-1, total)
            or _strong_etag(response) != tag or _length(response) != total-size):
        raise BinanceArchiveError("public history Range response changed")
    return tag, total, size


class _ChunkReader:

    def __init__(self, response, check, *, retain_partial=False):
        self._retain_partial = retain_partial
        self._interrupted = False
        self._read = getattr(response, "read1", response.read)
        self._check = check

    def read(self, size):
        self._check()
        if self._interrupted:
            raise _Interrupted("public history transfer interrupted")
        try:
            return self._read(size)
        except IncompleteRead as exc:
            if not self._retain_partial or not exc.partial:
                raise _Interrupted("public history transfer interrupted") from exc
            if not isinstance(exc.partial, bytes) or len(exc.partial) > size:
                raise BinanceArchiveError("public history response exceeds declared length") from exc
            # Preserve only bytes actually returned by this interrupted read.
            # The staging writer separately checks the declared suffix length.
            # Do not read the dead response again or treat this as EOF/success.
            self._interrupted = True
            return exc.partial
        except (OSError, TimeoutError, URLError, HTTPException) as exc:
            raise _Interrupted("public history transfer interrupted") from exc


def _staging_bytes(response, raw, size, total, check):
    raw.seek(_HEADER + size)
    synced = size
    reader = _ChunkReader(response, check, retain_partial=True)
    try:
        while True:
            chunk = reader.read(min(_CHUNK, total-size+1))
            if not isinstance(chunk, bytes) or len(chunk) > total-size:
                raise BinanceArchiveError("public history response exceeds declared length")
            if not chunk:
                if size != total:
                    raise _Interrupted("incomplete public history transfer")
                break
            raw.write(chunk)
            size += len(chunk)
            if size - synced >= (1 << 20):
                raw.flush()
                os.fsync(raw.fileno())
                synced = size
    finally:
        raw.flush()
        os.fsync(raw.fileno())


def _seal(raw, total, key, expected_sha256, check):
    payload = _Payload(raw, total)
    digest = hashlib.sha256()
    while True:
        check()
        block = payload.read(_CHUNK)
        if not block:
            break
        digest.update(block)
    if digest.hexdigest() != expected_sha256:
        raise BinanceArchiveError("public history ZIP SHA-256 mismatch")
    _inspect_eocd(payload)
    count = sum(1 for _ in _rows(key, payload, check))
    return VerifiedBinanceArchive(key, expected_sha256, count, payload)


@contextmanager
def resume_binance_archive(
    key, *, expected_sha256, now, check_cancelled,
    tls_context, work_directory, timeout=3.0, deadline_seconds=11.0, opener=None,
):
    """Keep one invisible prefix; consume only after original pin and ZIP check.

    Transport timeouts/incomplete responses retain the prefix. A changed
    edition, malformed response, bad digest or explicit cancel discards it.
    Reissue the same window to resume; there is no new UI wire state.
    """
    key.require_closed(now)
    if not 0 < timeout <= 3.0 or not 0 < deadline_seconds <= 11.0:
        raise BinanceArchiveError("invalid public history transport budget")
    deadline = time.monotonic() + deadline_seconds

    def check():
        check_cancelled()
        if time.monotonic() >= deadline:
            raise _Interrupted("public history transfer interrupted")

    if opener is None:
        opener = build_opener(_NoRedirect(), ProxyHandler({}), HTTPSHandler(context=tls_context))
    identity = f"{key.provenance_id}@{expected_sha256}"
    with _locked_staging(work_directory) as directory, ExitStack() as cleanup:
        try:
            check()
            with _archive_response(opener,key.url+".CHECKSUM",timeout,None) as checksum_body:
                if (checksum_body.getcode() != 200
                        or checksum_body.headers.get("Content-Range") is not None):
                    raise BinanceArchiveError("unexpected public history checksum response")
                reader = _ChunkReader(checksum_body,check)
                checksum = bytearray()
                while len(checksum) <= MAX_CHECKSUM_BYTES:
                    block = reader.read(MAX_CHECKSUM_BYTES+1-len(checksum))
                    if not block:
                        break
                    checksum.extend(block)
            checksum = bytes(checksum)
            _parse_checksum(key, checksum, expected_sha256)
            raw = cleanup.enter_context(_open_stage(directory))
            previous = _disk_header(raw, identity)
            if previous is not None and previous[2] == previous[1]:
                verified = _seal(raw,previous[1],key,expected_sha256,check)
            else:
                if previous is None:
                    raw.truncate(0)
                with _archive_response(opener,key.url,timeout,previous) as response:
                    if response.getcode() == 206:
                        _, total, size = _partial_response(response,previous)
                    else:
                        if response.headers.get("Content-Range") is not None:
                            raise BinanceArchiveError("unexpected public history Range header")
                        total,tag,size = _length(response),_strong_etag(response),0
                        if total is not None and not 0 < total <= MAX_ARCHIVE_BYTES:
                            raise BinanceArchiveError("invalid public history Content-Length")
                        if tag is None or total is None or total > MAX_ARCHIVE_BYTES-_HEADER:
                            # No trustworthy resume metadata; use the same
                            # single-use verified spool as before.
                            raw.close()
                            raw = None
                            _remove(directory)
                            verified = cleanup.enter_context(verify_binance_archive(
                                key,_ChunkReader(response,check),checksum,
                                expected_sha256=expected_sha256,now=now,
                                check_cancelled=check,spool_directory=work_directory))
                        else:
                            _write_header(raw,identity,tag,total)
                            os.fsync(directory)
                    if raw is not None:
                        _staging_bytes(response,raw,size,total,check)
                        verified = _seal(raw,total,key,expected_sha256,check)
            _remove(directory)
        except _Interrupted:
            # An incomplete prefix remains inaccessible to applications.
            raise
        except BaseException:
            _remove(directory)
            raise
        check()
        yield verified
