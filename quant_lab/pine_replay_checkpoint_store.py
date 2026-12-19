"""Host-opt-in owner-only durable Replay checkpoint store (POSIX).

Files are authenticated before decompression/JSON parsing. There are no caller
paths in the Replay wire protocol. Local admin/owner code must choose a private
directory; contents are not encrypted or suitable for sharing.
"""
from contextlib import contextmanager
import errno
import fcntl
from hashlib import sha256
import hmac
import json
from math import isfinite
import os
import re
import secrets
import stat
from struct import Struct
from time import monotonic, sleep
import zlib

from pine_replay_checkpoint_codec import CheckpointError, check_cancelled

_MAGIC = b"TLREP001"
_HEADER = Struct(">8s32sIII")
_TAG = 32
_RECORD = re.compile(r"([0-9a-f]{64})\.([0-9]{6})\.tlc\Z")
_TEMP = re.compile(r"\.write\.[0-9a-f]{24}\Z")
_MAX_SCAN = 1024
_DEFAULT_DURABLE = 64 * 1024 * 1024
_DEFAULT_FILE = 8 * 1024 * 1024
_DEFAULT_RAW = 32 * 1024 * 1024
_BLOCK = 64 * 1024
_NOFOLLOW = os.O_NOFOLLOW | os.O_CLOEXEC


def _valid_id(provenance, cursor):
    if (type(provenance) is not str or not re.fullmatch(r"[0-9a-f]{64}", provenance) or
            type(cursor) is not int or not 1 <= cursor <= 100_000):
        raise CheckpointError("invalid Replay checkpoint route")


def _unique_items(pairs):
    result = {}
    for k, v in pairs:
        if k in result:
            raise CheckpointError("duplicate JSON key in Replay checkpoint")
        result[k] = v
    return result


def _bounded_json(data, cancelled):
    depth = 0
    quoted = escaped = False
    for i, ch in enumerate(data):
        if i % _BLOCK == 0:
            check_cancelled(cancelled)
        if quoted:
            if escaped:
                escaped = False
            elif ch == 92:  # backslash
                escaped = True
            elif ch == 34:
                quoted = False
        elif ch == 34:
            quoted = True
        elif ch in (91, 123):
            depth += 1
            if depth > 16:
                raise CheckpointError("Replay checkpoint JSON nesting exceeds schema")
        elif ch in (93, 125):
            depth -= 1
            if depth < 0:
                raise CheckpointError("invalid Replay checkpoint JSON nesting")
    if quoted or depth:
        raise CheckpointError("incomplete Replay checkpoint JSON")


def _parse_int(text):
    if len(text) > 20:
        raise CheckpointError("Replay checkpoint integer exceeds schema")
    return int(text)


def _parse_float(text):
    result = float(text)
    if not isfinite(result):
        raise CheckpointError("nonfinite Replay checkpoint value")
    return result


def _constant(_):
    raise CheckpointError("nonfinite JSON value")


class ReplayCheckpointStore:
    """Bounded on-disk checkpoints; one stage record can coexist during atomic write."""
    def __init__(self, directory, *, max_bytes=_DEFAULT_DURABLE, max_entries=24,
                 max_file_bytes=_DEFAULT_FILE, max_raw_bytes=_DEFAULT_RAW):
        for size, low, high in ((max_bytes, 1024, 256 * 1024 * 1024),
                                (max_entries, 1, 64),
                                (max_file_bytes, 256, 32 * 1024 * 1024),
                                (max_raw_bytes, 256, 64 * 1024 * 1024)):
            if type(size) is not int or not low <= size <= high:
                raise CheckpointError("invalid durable Replay storage limits")
        self.max_entries = max_entries
        self.max_bytes = max_bytes
        self.max_file_bytes = min(max_file_bytes, max_bytes)
        self.max_raw_bytes = max_raw_bytes
        try:
            os.mkdir(directory, mode=0o700)
        except FileExistsError:
            pass
        self._fd = os.open(directory, os.O_RDONLY | os.O_DIRECTORY | _NOFOLLOW)
        info = os.fstat(self._fd)
        if info.st_uid != os.geteuid() or info.st_mode & 0o077:
            self.close()
            raise CheckpointError("Replay checkpoint directory must be owner-only")
        try:
            with self._locked(None):
                if type(self) is ReplayCheckpointStore:
                    try:
                        os.stat(".pack_format", dir_fd=self._fd, follow_symlinks=False)
                    except FileNotFoundError:
                        pass
                    else:
                        raise CheckpointError("legacy Replay cannot open a packed checkpoint directory")
                    try:
                        self._read(".legacy_format", 1)
                    except FileNotFoundError:
                        self._write_atomic(".legacy_format", b"1", None)
                try:
                    self._key = self._read(".seal", 32)
                except FileNotFoundError:
                    self._key = secrets.token_bytes(32)
                    self._write_atomic(".seal", self._key, None)
                if len(self._key) != 32:
                    raise CheckpointError("invalid local Replay checkpoint seal")
        except BaseException:
            self.close()
            raise

    def close(self):
        if self._fd >= 0:
            os.close(self._fd)
            self._fd = -1

    def __enter__(self):
        return self

    def __exit__(self, *_):
        self.close()

    @staticmethod
    def _owner_file(fd):
        info = os.fstat(fd)
        if (not stat.S_ISREG(info.st_mode) or info.st_uid != os.geteuid() or
                info.st_mode & 0o077 or info.st_nlink != 1):
            raise CheckpointError("Replay checkpoint path is not an owner-only regular file")
        return info

    @contextmanager
    def _locked(self, cancelled):
        fd = os.open(".lock", os.O_RDWR | os.O_CREAT | _NOFOLLOW | os.O_NONBLOCK, 0o600, dir_fd=self._fd)
        try:
            self._owner_file(fd)
            deadline = monotonic() + 1.0
            while True:
                check_cancelled(cancelled)
                try:
                    fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
                    break
                except BlockingIOError:
                    if monotonic() >= deadline:
                        raise CheckpointError("Replay checkpoint store busy")
                    sleep(.01)
            yield
        finally:
            os.close(fd)

    def _read(self, name, maximum, cancelled=None):
        fd = os.open(name, os.O_RDONLY | _NOFOLLOW | os.O_NONBLOCK, dir_fd=self._fd)
        try:
            info = self._owner_file(fd)
            if info.st_size > maximum:
                raise CheckpointError("Replay checkpoint file exceeds its size bound")
            out = bytearray()
            while True:
                check_cancelled(cancelled)
                chunk = os.read(fd, min(_BLOCK, maximum - len(out) + 1))
                if not chunk:
                    return bytes(out)
                out.extend(chunk)
                if len(out) > maximum:
                    raise CheckpointError("Replay checkpoint file grew past its size bound")
        finally:
            os.close(fd)

    @staticmethod
    def _write_parts(fd, value, cancelled):
        # Immutable pack fragments already have their canonical wire bytes.
        # Fill one cancellation window without assembling the whole pack.
        parts = tuple(memoryview(part) for part in value if part)
        writev = getattr(os, "writev", None)
        index = offset = 0
        while index < len(parts):
            check_cancelled(cancelled)
            piece = parts[index][offset:offset + _BLOCK]
            if writev is not None and len(piece) < _BLOCK and index + 1 < len(parts):
                views = [piece]
                size = len(piece)
                for i in range(index + 1, min(index + 16, len(parts))):
                    next_piece = parts[i][:_BLOCK - size]
                    views.append(next_piece)
                    size += len(next_piece)
                    if size == _BLOCK:
                        break
                try:
                    written = writev(fd, views)
                except OSError as err:
                    if err.errno != errno.ENOSYS:
                        raise
                    # Some Android Python builds do not expose writev in libc.
                    # ENOSYS cannot have written data; retry the same window.
                    writev = None
                    continue
            else:
                size = len(piece)
                written = os.write(fd, piece)
            if not 0 < written <= size:
                raise OSError(errno.EIO, "Replay checkpoint write did not make progress")
            offset += written
            while index < len(parts) and offset >= len(parts[index]):
                offset -= len(parts[index])
                index += 1

    def _write_atomic(self, name, value, cancelled):
        temporary = ".write." + secrets.token_hex(12)
        try:
            fd = os.open(temporary, os.O_WRONLY | os.O_CREAT | os.O_EXCL | _NOFOLLOW, 0o600,
                         dir_fd=self._fd)
            try:
                self._write_parts(fd, value if type(value) is tuple else (value,), cancelled)
                os.fsync(fd)
            finally:
                os.close(fd)
            check_cancelled(cancelled)
            os.replace(temporary, name, src_dir_fd=self._fd, dst_dir_fd=self._fd)
            os.fsync(self._fd)
        finally:
            try:
                os.unlink(temporary, dir_fd=self._fd)
            except FileNotFoundError:
                pass

    def _files(self, cancelled, *, remove_staged=False):
        with os.scandir(self._fd) as entries:
            result = {}
            for count, entry in enumerate(entries):
                if count >= _MAX_SCAN:
                    raise CheckpointError("Replay checkpoint directory entry limit exceeded")
                if not count % 32:
                    check_cancelled(cancelled)
                name = entry.name
                if not (_RECORD.fullmatch(name) or remove_staged and _TEMP.fullmatch(name)):
                    continue
                try:
                    info = os.stat(name, dir_fd=self._fd, follow_symlinks=False)
                except FileNotFoundError:
                    continue
                if (not stat.S_ISREG(info.st_mode) or info.st_uid != os.geteuid() or
                        info.st_mode & 0o077 or info.st_nlink != 1):
                    continue
                if _TEMP.fullmatch(name):
                    os.unlink(name, dir_fd=self._fd)
                else:
                    result[name] = (info.st_size, info.st_mtime_ns)
        return result

    def candidates(self, provenance, target, *, cancelled=None, limit=None):
        _valid_id(provenance, target)
        with self._locked(cancelled):
            entries = self._files(cancelled)
        return tuple(sorted((int(name[65:71]) for name in entries
                            if name.startswith(provenance + ".") and 0 < int(name[65:71]) <= target),
                            reverse=True))[:self.max_entries if limit is None else min(limit, self.max_entries)]

    def put(self, provenance, cursor, graph, *, cancelled=None):
        _valid_id(provenance, cursor)
        dst = f"{provenance}.{cursor:06d}.tlc"
        # Stream bounded JSON into a single compressed member. No concatenated
        # streams or externally supplied encoders are accepted.
        comp = zlib.compressobj(level=3)
        output = bytearray()
        pending = bytearray()
        raw_size = 0
        enc = json.JSONEncoder(ensure_ascii=True, separators=(",", ":"), allow_nan=False)
        overhead = _HEADER.size + _TAG
        for text in enc.iterencode(graph):
            buf = text.encode("ascii")
            raw_size += len(buf)
            if raw_size > self.max_raw_bytes:
                raise CheckpointError("Replay checkpoint raw payload exceeds bound")
            pending.extend(buf)
            if len(pending) >= _BLOCK:
                check_cancelled(cancelled)
                output.extend(comp.compress(pending))
                pending.clear()
                if len(output) + overhead > self.max_file_bytes:
                    raise CheckpointError("Replay checkpoint compressed payload exceeds bound")
        check_cancelled(cancelled)
        output.extend(comp.compress(pending))
        output.extend(comp.flush())
        if len(output) + overhead > self.max_file_bytes:
            raise CheckpointError("Replay checkpoint compressed payload exceeds bound")
        header = _HEADER.pack(_MAGIC, bytes.fromhex(provenance), cursor, raw_size, len(output))
        body = header + bytes(output)
        encoded = body + hmac.new(self._key, body, sha256).digest()
        with self._locked(cancelled):
            files = self._files(cancelled, remove_staged=True)
            others = sorted((name for name in files if name != dst),
                            key=lambda name: (files[name][1], name))
            total = len(encoded) + sum(files[name][0] for name in others)
            victim = []
            while total > self.max_bytes or len(others) + 1 > self.max_entries:
                name = others.pop(0)
                total -= files[name][0]
                victim.append(name)
            # Evict cache-only objects before publishing a new entry to keep
            # the durable cap constant even on process death just after rename.
            for name in victim:
                check_cancelled(cancelled)
                os.unlink(name, dir_fd=self._fd)
            self._write_atomic(dst, encoded, cancelled)
        return len(encoded)

    def get(self, provenance, cursor, *, cancelled=None):
        _valid_id(provenance, cursor)
        name = f"{provenance}.{cursor:06d}.tlc"
        with self._locked(cancelled):
            try:
                encoded = self._read(name, self.max_file_bytes, cancelled)
            except OSError as error:
                if error.errno in (errno.ENOENT, errno.ELOOP):
                    raise CheckpointError("Replay checkpoint unavailable") from None
                raise
        if len(encoded) <= _HEADER.size + _TAG:
            raise CheckpointError("truncated Replay checkpoint")
        body, mac = encoded[:-_TAG], encoded[-_TAG:]
        if not hmac.compare_digest(mac, hmac.new(self._key, body, sha256).digest()):
            raise CheckpointError("unauthenticated Replay checkpoint")
        magic, route, recorded, expected, compressed = _HEADER.unpack(body[:_HEADER.size])
        if (magic != _MAGIC or route.hex() != provenance or recorded != cursor or
                not 0 < expected <= self.max_raw_bytes or compressed != len(body) - _HEADER.size):
            raise CheckpointError("wrong Replay checkpoint provenance or payload bounds")
        data = bytearray()
        dec = zlib.decompressobj()
        try:
            for pos in range(_HEADER.size, len(body), _BLOCK):
                check_cancelled(cancelled)
                piece = body[pos:pos + _BLOCK]
                while piece:
                    check_cancelled(cancelled)
                    budget = min(_BLOCK, expected - len(data) + 1)
                    data.extend(dec.decompress(piece, budget))
                    if len(data) > expected or dec.unused_data:
                        raise CheckpointError("Replay checkpoint decompression exceeds its declared envelope")
                    piece = dec.unconsumed_tail
            if not dec.eof or len(data) != expected:
                raise CheckpointError("invalid Replay checkpoint compressed stream")
            check_cancelled(cancelled)
            _bounded_json(data, cancelled)
            # Token/value restrictions are applied by the data-only decoder.
            result = json.loads(data, object_pairs_hook=_unique_items, parse_int=_parse_int,
                                parse_float=_parse_float, parse_constant=_constant)
        except (ValueError, RecursionError, zlib.error) as err:
            if isinstance(err, CheckpointError):
                raise
            raise CheckpointError("invalid Replay checkpoint encoding") from None
        check_cancelled(cancelled)
        return result
