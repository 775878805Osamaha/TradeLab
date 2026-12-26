"""Bounded one-base byte deltas for authenticated causal checkpoint payloads.

This is a plain data format, not a deserializer. A caller must authenticate the
delta and its exact base record before invoking restore_delta.
"""
import re
from struct import Struct
import zlib

from pine_replay_checkpoint_codec import CheckpointError, check_cancelled

_OP = Struct(">II")
_MIN_CHUNK = 512
_COMPACT_BINARY_MIN_CHUNK = 256
_MAX_CHUNKS = 65_536
_BLOCK = 64 * 1024
_ANCHOR = re.compile(rb"(?:2[6-9]|7[0-3])(?=[,\]])")


# Legacy and compact variants use exactly the same bounded delta format.
_BINARY_ANCHOR = re.compile(rb"[\x11\x29\x47\x91\xd5]...[\x00\x30]", re.DOTALL)

# Sample four-byte little-endian words near small integer, reference,
# or dictionary indices. Text-heavy event journals now retain more matching
# spans whose locations shifted after a small state change. This is a
# compression heuristic only, never an input grammar or validation.
_COMPACT_BINARY_ANCHOR = re.compile(rb"[\x11\x29\x47\x61\x71\x91\xb1\xd5\xef]..[\x00\x30\x40]", re.DOTALL)


def _chunks(data, cancelled, binary=False, *, compact=False):
    start = 0
    count = 0
    if compact:
        minimum, anchor = _COMPACT_BINARY_MIN_CHUNK, _COMPACT_BINARY_ANCHOR
    else:
        minimum, anchor = _MIN_CHUNK, _BINARY_ANCHOR if binary else _ANCHOR
    for match in anchor.finditer(data):
        end = match.end()
        if end - start < minimum:
            continue
        if not count % 128:
            check_cancelled(cancelled)
        yield start, end
        count += 1
        start = end
        if count == _MAX_CHUNKS - 1:
            break
    if start < len(data):
        yield start, len(data)


def _index_base_chunks(base, cancelled, binary, *, compact=False):
    # Keys borrow immutable authenticated bytes. Building the index pays one
    # native hash per span but does not retain a duplicate raw byte buffer.
    view = memoryview(base)
    chunks = {}
    for start, end in _chunks(base, cancelled, binary, compact=compact):
        chunks.setdefault(view[start:end], start)
    return chunks


def create_delta(base, raw, cancelled=None, *, binary=False):
    return _delta_against_chunks(_index_base_chunks(bytes(base), cancelled, binary),
                                 raw, cancelled, binary)


def _delta_against_chunks(chunks, raw, cancelled, binary, *, compact=False):
    copied = 0
    operations, literals = [], bytearray()

    def flush():
        if literals:
            operations.append(_OP.pack(0, len(literals)) + bytes(literals))
            literals.clear()

    for start, end in _chunks(raw, cancelled, binary, compact=compact):
        chunk = raw[start:end]
        where = chunks.get(chunk)
        if where is None:
            literals.extend(chunk)
        else:
            flush()
            operations.append(_OP.pack(where + 1, len(chunk)))
            copied += len(chunk)
    flush()
    check_cancelled(cancelled)
    return b"".join(operations), copied


def restore_delta(base, delta, expected, cancelled=None):
    pos = count = 0
    result = bytearray()
    while pos < len(delta):
        if not count % 128:
            check_cancelled(cancelled)
        count += 1
        if count > _MAX_CHUNKS or len(delta) - pos < _OP.size:
            raise CheckpointError("invalid checkpoint delta command length")
        offset, length = _OP.unpack_from(delta, pos)
        pos += _OP.size
        if not 0 < length <= expected - len(result):
            raise CheckpointError("invalid checkpoint delta output bounds")
        if offset:
            offset -= 1
            if offset + length > len(base):
                raise CheckpointError("invalid checkpoint delta base bounds")
            result.extend(base[offset:offset + length])
        else:
            if pos + length > len(delta):
                raise CheckpointError("invalid checkpoint delta literal bounds")
            result.extend(delta[pos:pos + length])
            pos += length
    if len(result) != expected:
        raise CheckpointError("incomplete checkpoint delta output")
    check_cancelled(cancelled)
    return result


def compress(data, cancelled=None):
    obj = zlib.compressobj(3)
    parts = []
    for pos in range(0, len(data), _BLOCK):
        check_cancelled(cancelled)
        parts.append(obj.compress(data[pos:pos + _BLOCK]))
    parts.append(obj.flush())
    return b"".join(parts)
