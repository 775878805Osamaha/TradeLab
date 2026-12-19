"""Opt-in segmented causal checkpoint store.

A pack uses one authenticated bounded index and independently authenticated
records, each of which is either full or a delta against the pack's earliest
full checkpoint. Forward references and delta chains are not permitted.
Disk quota, pack count and per-file bounds are inherited unchanged.
"""
import errno
from hashlib import sha256
from itertools import groupby
import hmac
import json
import os
import re
import stat
from struct import Struct
import zlib

from pine_replay_checkpoint_binary import decode_binary, encode_binary
from pine_replay_checkpoint_codec import CheckpointCancelled, CheckpointError, check_cancelled
from pine_replay_checkpoint_delta import _delta_against_chunks, _index_base_chunks, compress, restore_delta
from pine_replay_checkpoint_store import (
    ReplayCheckpointStore, _BLOCK, _MAX_SCAN, _NOFOLLOW, _TAG,
    _constant, _parse_float, _parse_int, _unique_items, _valid_id,
)

_PACK_MAGIC = b"TLRPACK1"
_RECORD_MAGIC = b"TLRSEG01"
_BINARY_RECORD_MAGIC = b"TLRSEGB1"
_PACK = Struct(">8s32sIII")  # version, provenance, bucket, span, count
_ENTRY = Struct(">III")  # cursor, byte position, byte length
_BODY = Struct(">8s32sIIII32s")  # version, route, cursor, base, raw size, delta size, base SHA
_SUFFIX = re.compile(r"([0-9a-f]{64})\.([0-9]{6})\.tlp\Z")
_MAX_PER_PACK = 32
_JSON_MARKER = re.compile(rb'[\[\]{}"\\]')
_MAX_DELTA_OVERHEAD = 8 * 65_536
_native_restore_delta = None  # owner-local native Graph preview only


def _bounded_json(data, cancelled):
    # Scan only structural punctuation in C; restrict each regex scan to one
    # cancellation block. Escaped structural bytes never affect depth.
    depth = 0
    quoted, skip = False, -1
    for start in range(0, len(data), _BLOCK):
        check_cancelled(cancelled)
        for match in _JSON_MARKER.finditer(data, start, start + _BLOCK):
            pos = match.start()
            if pos == skip:
                continue
            token = data[pos]
            if quoted:
                if token == 92:
                    skip = pos + 1
                elif token == 34:
                    quoted = False
            elif token == 34:
                quoted = True
            elif token in (91, 123):
                depth += 1
                if depth > 16:
                    raise CheckpointError("packed checkpoint JSON nesting exceeds schema")
            elif token in (93, 125):
                depth -= 1
                if depth < 0:
                    raise CheckpointError("invalid packed checkpoint JSON nesting")
    if quoted or depth:
        raise CheckpointError("incomplete packed checkpoint JSON")


def _inflate(data, total, cancelled):
    decompressor = zlib.decompressobj()
    if cancelled is None:
        # Bound output even without a callback. A single native invocation
        # avoids incrementally recopying the result and has the same strict
        # limits and envelope validation as the cancellable reader below.
        result = decompressor.decompress(data, total + 1)
        if len(result) > total or decompressor.unused_data:
            raise CheckpointError("invalid packed checkpoint compressed bounds")
        if len(result) != total or not decompressor.eof or decompressor.unconsumed_tail:
            raise CheckpointError("invalid packed checkpoint compressed envelope")
        return result
    result = bytearray()
    for start in range(0, len(data), _BLOCK):
        part = data[start:start + _BLOCK]
        while part:
            check_cancelled(cancelled)
            result.extend(decompressor.decompress(part, min(_BLOCK, total - len(result) + 1)))
            if len(result) > total or decompressor.unused_data:
                raise CheckpointError("invalid packed checkpoint compressed bounds")
            part = decompressor.unconsumed_tail
    if len(result) != total or not decompressor.eof:
        raise CheckpointError("invalid packed checkpoint compressed envelope")
    return result


class ReplayCheckpointSegmentStore(ReplayCheckpointStore):
    """Opt-in exact index within the unextended Stage18 disk budget."""
    def __init__(self, directory, *, segment_span, use_delta=True, binary_payload=False,
                 compact_binary_delta=False, **limits):
        if (type(segment_span) is not int or not 1 <= segment_span <= 100_000 or
                type(use_delta) is not bool or type(binary_payload) is not bool or
                type(compact_binary_delta) is not bool or compact_binary_delta and not (use_delta and binary_payload)):
            raise CheckpointError("invalid Replay pack configuration")
        self.segment_span = segment_span
        self.use_delta = use_delta
        self.binary_payload = binary_payload
        self._compact_binary_delta = compact_binary_delta
        self._record_magic = _BINARY_RECORD_MAGIC if binary_payload else _RECORD_MAGIC
        self.last_put = None
        self._base_cache = None
        super().__init__(directory, **limits)
        try:
            with self._locked(None):
                try:
                    os.stat(".legacy_format", dir_fd=self._fd, follow_symlinks=False)
                except FileNotFoundError:
                    pass
                else:
                    raise CheckpointError("legacy Replay directory cannot be converted in place")
                if self._files(None):
                    raise CheckpointError("packed Replay checkpoints need a separate legacy-free directory")
                # Partitioning changes the bytes sealed for a dependent
                # record but not their interpretation. Keep writers for each
                # packing profile in a distinct private directory.
                codec = b"C" if compact_binary_delta else b"B" if binary_payload else b""
                required = segment_span.to_bytes(4, "big") + codec
                try:
                    marker = self._read(".pack_format", 5)
                except FileNotFoundError:
                    marker = required
                    self._write_atomic(".pack_format", marker, None)
                if marker != required:
                    raise CheckpointError("Replay pack directory must retain its original segment width and codec")
        except BaseException:
            self.close()
            raise

    @property
    def index_limit(self):
        return self.max_entries * _MAX_PER_PACK

    def close(self):
        self._base_cache = None
        super().close()

    def _name(self, provenance, cursor):
        return f"{provenance}.{self._bucket(cursor):06d}.tlp"

    def _bucket(self, cursor):
        return (cursor - 1) // self.segment_span

    def _known_packs(self, cancelled, *, remove_staged=False):
        # A sealed format marker prevents mixed legacy/packed writers.
        legacy = self._files(cancelled, remove_staged=remove_staged)
        with os.scandir(self._fd) as entries:
            for count, entry in enumerate(entries):
                if count >= _MAX_SCAN:
                    raise CheckpointError("Replay checkpoint directory entry limit exceeded")
                if not count % 32:
                    check_cancelled(cancelled)
                if not _SUFFIX.fullmatch(entry.name):
                    continue
                try:
                    info = entry.stat(follow_symlinks=False)
                except FileNotFoundError:
                    continue
                # Even a damaged oversized owner record still occupies its
                # bytes until the cache evicts it.
                if (stat.S_ISREG(info.st_mode) and info.st_uid == os.geteuid() and
                        not info.st_mode & 0o077 and info.st_nlink == 1):
                    legacy[entry.name] = (info.st_size, info.st_mtime_ns)
        return legacy

    def _open_pack(self, name):
        fd = os.open(name, os.O_RDONLY | _NOFOLLOW | os.O_NONBLOCK, dir_fd=self._fd)
        try:
            info = self._owner_file(fd)
            if not _PACK.size + _TAG + _ENTRY.size < info.st_size <= self.max_file_bytes:
                raise CheckpointError("packed checkpoint file size exceeds bounds")
            return fd
        except BaseException:
            os.close(fd)
            raise

    def _read_at(self, fd, pos, length, cancelled, *, private_buffer=False):
        if length == 0:
            return b""
        check_cancelled(cancelled)
        first = os.pread(fd, min(_BLOCK, length), pos)
        if len(first) == length:
            return first
        if not first:
            raise CheckpointError("truncated packed checkpoint")
        value = bytearray(first)
        while len(value) < length:
            check_cancelled(cancelled)
            part = os.pread(fd, min(_BLOCK, length - len(value)), pos + len(value))
            if not part:
                raise CheckpointError("truncated packed checkpoint")
            value.extend(part)
        return value if private_buffer else bytes(value)

    def _mac(self, data):
        return hmac.new(self._key, data, sha256).digest()

    def _manifest(self, fd, route, bucket, cancelled):
        head = self._read_at(fd, 0, _PACK.size, cancelled)
        magic, recorded_route, recorded_bucket, span, count = _PACK.unpack(head)
        if (magic != _PACK_MAGIC or recorded_route.hex() != route or recorded_bucket != bucket or
                span != self.segment_span or not 1 <= count <= _MAX_PER_PACK):
            raise CheckpointError("invalid or incompatible Replay checkpoint pack header")
        payload = self._read_at(fd, _PACK.size, _ENTRY.size * count + _TAG, cancelled)
        if not hmac.compare_digest(payload[-_TAG:], self._mac(head + payload[:-_TAG])):
            raise CheckpointError("unauthenticated Replay checkpoint pack")
        cursor_map = {}
        end = _PACK.size + _ENTRY.size * count + _TAG
        last = 0
        actual_size = os.fstat(fd).st_size
        for cursor, start, length in _ENTRY.iter_unpack(payload[:-_TAG]):
            if (not last < cursor <= 100_000 or self._bucket(cursor) != bucket or start != end or
                    not _BODY.size + _TAG < length <= self.max_file_bytes or start + length > actual_size):
                raise CheckpointError("invalid Replay checkpoint pack record range")
            last = cursor
            end = start + length
            cursor_map[cursor] = (start, length)
        if end != actual_size:
            raise CheckpointError("invalid packed checkpoint trailing data")
        return cursor_map

    def candidates(self, provenance, target, *, cancelled=None, limit=None):
        _valid_id(provenance, target)
        result = []
        bucket = self._bucket(target)
        with self._locked(cancelled):
            names = self._known_packs(cancelled)
            for name in sorted(names, reverse=True):
                match = _SUFFIX.fullmatch(name)
                if match is None or match[1] != provenance or int(match[2]) > bucket:
                    continue
                try:
                    fd = self._open_pack(name)
                    try:
                        positions = self._manifest(fd, provenance, int(match[2]), cancelled)
                    finally:
                        os.close(fd)
                except CheckpointCancelled:
                    raise
                except (OSError, CheckpointError):
                    continue
                result.extend(x for x in reversed(positions) if x <= target)
                if limit is not None and len(result) >= limit:
                    return tuple(result[:limit])
        return tuple(result)

    def _seal(self, route, cursor, base_cursor, raw_len, delta_len, content, *, base_sha=bytes(32)):
        body = _BODY.pack(self._record_magic, bytes.fromhex(route), cursor, base_cursor, raw_len, delta_len, base_sha) + content
        return body + self._mac(body)

    def _read_record(self, fd, positions, route, cursor, cancelled, *, verified_base=None):
        if cursor not in positions:
            raise CheckpointError("packed checkpoint is unavailable")
        # Read into process-owned bytes, never views of a mutable file. The
        # exact captured body authenticated here is also the decompressor's
        # input, so zero-copy slices do not introduce a file data race.
        value = memoryview(self._read_at(fd, *positions[cursor], cancelled,
                                         private_buffer=True)).toreadonly()
        body = value[:-_TAG]
        if not hmac.compare_digest(value[-_TAG:], self._mac(body)):
            raise CheckpointError("unauthenticated packed checkpoint record")
        magic, record, index, base, raw_len, delta_len, base_sha = _BODY.unpack_from(body)
        if (magic != self._record_magic or record.hex() != route or index != cursor or
                not 0 < raw_len <= self.max_raw_bytes or
                (base and not (base == next(iter(positions)) < cursor and
                               0 < delta_len <= min(self.max_raw_bytes + _MAX_DELTA_OVERHEAD,
                                                    raw_len + _MAX_DELTA_OVERHEAD))) or
                (not base and (delta_len != 0 or base_sha != bytes(32)))):
            raise CheckpointError("invalid packed checkpoint record provenance or bounds")
        try:
            content = _inflate(body[_BODY.size:], delta_len or raw_len, cancelled)
            # Drop the sealed record before restoring an independent base so
            # a dependent read doesn't keep both compressed records live.
            del value, body
            if not base:
                return bytes(content), False
            if verified_base is None:
                base_data, is_delta = self._read_record(fd, {base: positions[base]}, route, base, cancelled)
                digest = sha256(base_data).digest()
            else:
                base_data, digest = verified_base
                is_delta = False
            if is_delta or not hmac.compare_digest(base_sha, digest):
                raise CheckpointError("Replay checkpoint delta base was replaced or is not independent")
            if (self.binary_payload and cancelled is None and _native_restore_delta is not None
                    and type(base_data) is bytes and type(content) is bytes):
                return _native_restore_delta(base_data, content, raw_len, CheckpointError), True
            return restore_delta(base_data, content, raw_len, cancelled), True
        except zlib.error:
            raise CheckpointError("invalid packed checkpoint compressed state") from None

    def _audit_binary_tapes(self, provenance, positions, *, cancelled=None):
        """Stream authenticated wire tapes, retaining only the current pack's base.

        This is for a full, ordered binary audit with separate directory
        inventory checks. Individual seeks still independently authenticate
        and restore their base. No graph is exposed or mutated here.
        """
        if not self.binary_payload:
            raise CheckpointError("packed tape audit requires a binary store")
        last = 0
        for bucket, points in groupby(positions, key=self._bucket):
            first = next(points)
            _valid_id(provenance, first)
            if first <= last:
                raise CheckpointError("packed tape audit requires ascending positions")
            with self._locked(cancelled):
                fd = self._open_pack(self._name(provenance, first))
            try:
                initial = os.fstat(fd)
                index = self._manifest(fd, provenance, bucket, cancelled)
                base = next(iter(index))
                # Reject partial-pack lists rather than reading an unselected base.
                if first != base:
                    raise CheckpointError("packed tape audit requires a complete pack")
                raw, nested = self._read_record(fd, index, provenance, base, cancelled)
                if nested:
                    raise CheckpointError("packed checkpoint base is not independent")
                verified_base = raw, sha256(raw).digest()
                last = base
                count = 1
                yield base, raw
                del raw
                for point in points:
                    _valid_id(provenance, point)
                    if point <= last:
                        raise CheckpointError("packed tape audit requires ascending positions")
                    raw, _ = self._read_record(
                        fd, index, provenance, point, cancelled, verified_base=verified_base)
                    last = point
                    count += 1
                    yield point, raw
                    del raw
                if count != len(index):
                    raise CheckpointError("packed tape audit requires a complete pack")
                final = os.fstat(fd)
                if (initial.st_size, initial.st_mtime_ns, initial.st_ctime_ns) != (
                        final.st_size, final.st_mtime_ns, final.st_ctime_ns):
                    raise CheckpointError("packed checkpoint changed during tape audit")
            finally:
                os.close(fd)
                # Do not hold two independent pack bases during group transitions.
                verified_base = None

    def get(self, provenance, cursor, *, cancelled=None):
        _valid_id(provenance, cursor)
        filename = self._name(provenance, cursor)
        with self._locked(cancelled):
            try:
                fd = self._open_pack(filename)
            except OSError as err:
                if err.errno in (errno.ENOENT, errno.ELOOP):
                    raise CheckpointError("packed checkpoint unavailable") from None
                raise
        try:
            positions = self._manifest(fd, provenance, self._bucket(cursor), cancelled)
            data, _ = self._read_record(fd, positions, provenance, cursor, cancelled)
        finally:
            os.close(fd)
        if self.binary_payload:
            return decode_binary(data, cancelled=cancelled)
        _bounded_json(data, cancelled)
        try:
            graph = json.loads(data, object_pairs_hook=_unique_items, parse_int=_parse_int,
                               parse_float=_parse_float, parse_constant=_constant)
        except (ValueError, RecursionError) as exc:
            if isinstance(exc, CheckpointError):
                raise
            raise CheckpointError("invalid packed checkpoint encoding") from None
        check_cancelled(cancelled)
        return graph

    def _validate_base_repair(self, fd, positions, provenance, cursor, raw, records, cancelled):
        """Replace only a corrupt base reconstructed by causal Replay.

        A valid base must not be replaced, and every independently authenticated
        dependent must commit to the exact bytes of the reconstructed base.
        Unauthenticated records remain unusable until independently regenerated.
        """
        try:
            self._read_record(fd, {cursor: positions[cursor]}, provenance, cursor, cancelled)
        except CheckpointCancelled:
            raise
        except CheckpointError:
            pass
        else:
            raise CheckpointError("cannot replace a nontrivial Replay pack base")
        regenerated = sha256(raw).digest()
        for position, record in records.items():
            check_cancelled(cancelled)
            body, tag = record[:-_TAG], record[-_TAG:]
            if not hmac.compare_digest(tag, self._mac(body)):
                # Untrusted bytes cannot dictate what a valid base should be.
                continue
            magic, route, saved, base, _, _, expected_base = _BODY.unpack_from(body)
            if (magic != self._record_magic or route.hex() != provenance or saved != position or
                    base not in (0, cursor)):
                raise CheckpointError("invalid authenticated Replay checkpoint dependent")
            if base and not hmac.compare_digest(expected_base, regenerated):
                raise CheckpointError("regenerated Replay checkpoint base differs from authenticated dependents")

    def put(self, provenance, cursor, graph, *, cancelled=None):
        _valid_id(provenance, cursor)
        check_cancelled(cancelled)
        # json.dumps is C-accelerated, but an entire call is one cancellation
        # interval. The graph encoder and authenticated I/O remain cancellable
        # at their own finer-grained bounds, and only runtime-owned graphs are supplied.
        raw = (encode_binary(graph, self.max_raw_bytes, cancelled=cancelled) if self.binary_payload else
               json.dumps(graph, ensure_ascii=True, separators=(",", ":"), allow_nan=False).encode("ascii"))
        return self._put_wire(provenance, cursor, raw, cancelled=cancelled)

    def _put_binary_tape(self, provenance, cursor, raw, *, cancelled=None):
        """Synchronous lab-owned encoder only; never use an external tape here."""
        if not self.binary_payload or type(raw) is not bytes or not raw.startswith(b"TLRBN002"):
            raise CheckpointError("binary checkpoint build requires the canonical local tape")
        return self._put_wire(provenance, cursor, raw, cancelled=cancelled)

    def _put_wire(self, provenance, cursor, raw, *, cancelled):
        _valid_id(provenance, cursor)
        fname = self._name(provenance, cursor)
        bucket = self._bucket(cursor)
        check_cancelled(cancelled)
        if not raw or len(raw) > self.max_raw_bytes:
            raise CheckpointError("packed checkpoint raw payload exceeds bound")
        full = compress(raw, cancelled)
        entry = self._seal(provenance, cursor, 0, len(raw), 0, full)
        shared = 0
        with self._locked(cancelled):
            packs = self._known_packs(cancelled, remove_staged=True)
            records = {}
            if fname in packs:
                fd = self._open_pack(fname)
                try:
                    pos = self._manifest(fd, provenance, bucket, cancelled)
                    base_cursor = next(iter(pos))
                    if cursor < base_cursor:
                        raise CheckpointError("packed checkpoints must be added in ascending order")
                    if cursor not in pos and len(pos) >= _MAX_PER_PACK:
                        raise CheckpointError("too many Replay anchors in one packed segment")
                    records = {point: self._read_at(fd, *where, cancelled)
                               for point, where in pos.items() if point != cursor}
                    if cursor == base_cursor and len(pos) > 1:
                        self._validate_base_repair(fd, pos, provenance, cursor, raw, records, cancelled)
                    if self.use_delta and cursor > base_cursor:
                        base_stamp = hmac.digest(self._key, records[base_cursor], "sha256")
                        cached = self._base_cache
                        if cached is None or cached[0] != base_stamp:
                            # Keep only the current authenticated independent
                            # base's chunk index. Reads and the base-repair
                            # validator still authenticate actual pack bytes.
                            self._base_cache = None
                            base_data, nested = self._read_record(
                                fd, {base_cursor: pos[base_cursor]}, provenance, base_cursor, cancelled)
                            if nested:
                                raise CheckpointError("packed checkpoint base is not independent")
                            chunks = _index_base_chunks(base_data, cancelled, self.binary_payload,
                                                        compact=self._compact_binary_delta)
                            cached = self._base_cache = (base_stamp, chunks, sha256(base_data).digest())
                        delta, copied = _delta_against_chunks(cached[1], raw, cancelled, self.binary_payload,
                                                              compact=self._compact_binary_delta)
                        packed = compress(delta, cancelled)
                        if len(packed) < len(full):
                            entry = self._seal(provenance, cursor, base_cursor, len(raw), len(delta), packed,
                                               base_sha=cached[2])
                            shared = copied
                finally:
                    os.close(fd)
            records[cursor] = entry
            indexed = _PACK.pack(_PACK_MAGIC, bytes.fromhex(provenance), bucket, self.segment_span, len(records))
            start = _PACK.size + len(records) * _ENTRY.size + _TAG
            pieces = []
            ordered = sorted(records.items())
            for point, value in ordered:
                pieces.append(_ENTRY.pack(point, start, len(value)))
                start += len(value)
            indexed += b"".join(pieces)
            if start > self.max_file_bytes:
                raise CheckpointError("packed checkpoint segment exceeds its size bound")
            # Emit the existing sealed records as fragments rather than
            # allocating a second contiguous pack including every record.
            written = (indexed + self._mac(indexed), *(value for _, value in ordered))
            victims = sorted((p for p in packs if p != fname), key=lambda p: (packs[p][1], p))
            total = start + sum(packs[p][0] for p in victims)
            to_evict = []
            while total > self.max_bytes or len(victims) + 1 > self.max_entries:
                if not victims:
                    raise CheckpointError("consolidated Replay pack exceeds disk budget")
                removed = victims.pop(0)
                to_evict.append(removed)
                total -= packs[removed][0]
            for name in to_evict:
                check_cancelled(cancelled)
                os.unlink(name, dir_fd=self._fd)
            self._write_atomic(fname, written, cancelled)
        self.last_put = {"full_record_bytes": _BODY.size + len(full) + _TAG,
                         "stored_record_bytes": len(entry), "copied_bytes": shared,
                         "raw_bytes": len(raw), "durable_disk_bytes": total,
                         "evicted_packs": len(to_evict)}
        return len(entry)
