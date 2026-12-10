"""Bounded binary token tape for the established data-only Replay graph.

The caller must authenticate the packed record before decoding. This format
has no maps from the wire, executable objects, imports, or user-selected
types. The checked graph decoder still validates the reconstructed tokens
and binds only its fixed schema. Numeric lanes use little-endian widths.
"""
from array import array
from math import isfinite
from struct import Struct
from sys import byteorder

from pine_replay_checkpoint_codec import CheckpointError, check_cancelled

MAGIC = b"TLRBN002"
HEAD = Struct("<8sIIIII")  # token, floats, wide ints, strings, string lane bytes
LENGTH = Struct("<I")
MAX_DEPTH = 16
MAX_VALUES = 2_000_000
MAX_STRING = 131072
MAX_DICT = 300_000
MAX_REF = 300_000
MASK = (1 << 28) - 1
BLOCK_VALUES = 4096
SINT, F64, LIST, REF, TEXT, CONST, I64, F64S = range(8)
_I64_MIN, _I64_MAX = -(1 << 63), (1 << 63) - 1


def _lanes_supported():
    if (array("I").itemsize, array("d").itemsize, array("q").itemsize) != (4, 8, 8):
        raise CheckpointError("this platform cannot represent Replay binary lanes")


def _bytes(lane):
    if byteorder != "little":
        lane.byteswap()
    return lane.tobytes()


def _read_lane(kind, buffer, offset, count, width, cancelled):
    result = array(kind)
    stop = offset + count*width
    block = BLOCK_VALUES*width
    for point in range(offset, stop, block):
        check_cancelled(cancelled)
        result.frombytes(buffer[point:min(point+block, stop)])
    if byteorder != "little":
        result.byteswap()
    return result, stop


def encode_binary(graph, limit, *, cancelled=None):
    _lanes_supported()
    tape, numbers, wide = array("I"), array("d"), array("q")
    strings, seen = bytearray(), {}
    edge_count = 0

    def used():
        return HEAD.size + len(tape)*4 + (len(numbers)+len(wide))*8 + len(strings)

    def emit(value, depth):
        nonlocal edge_count
        edge_count += 1
        if not len(tape) % 1024:
            check_cancelled(cancelled)
            if used() > limit or edge_count > MAX_VALUES:
                raise CheckpointError("binary checkpoint exceeds bounds")
        kind = type(value)
        payload = 0
        if kind is list:
            if depth >= MAX_DEPTH or len(value) > MAX_VALUES - edge_count:
                raise CheckpointError("binary checkpoint vector depth or length exceeds bound")
            if len(value) == 1 and type(value[0]) is int and 0 <= value[0] < MAX_REF:
                tag, payload = REF, value[0]
                edge_count += 1
            elif len(value) >= 16 and type(value[0]) is float and all(type(x) is float for x in value):
                tag, payload = F64S, len(value)
                if used() + payload*8 + 4 > limit:
                    raise CheckpointError("binary checkpoint float lane exceeds bound")
                for i in range(0, len(value), BLOCK_VALUES):
                    check_cancelled(cancelled)
                    block = value[i:i+BLOCK_VALUES]
                    if not all(map(isfinite, block)):
                        raise CheckpointError("nonfinite binary checkpoint float")
                    numbers.extend(block)
                edge_count += payload
            else:
                tape.append((LIST << 28) | len(value))
                for child in value:
                    emit(child, depth + 1)
                return
        elif kind is int:
            if not _I64_MIN <= value <= _I64_MAX:
                raise CheckpointError("binary checkpoint integer exceeds signed 64-bit")
            zigzag = (value << 1) ^ (value >> 63)
            if zigzag <= MASK:
                tag, payload = SINT, zigzag
            else:
                tag = I64
                wide.append(value)
        elif kind is float:
            if not isfinite(value):
                raise CheckpointError("nonfinite binary checkpoint float")
            tag = F64
            numbers.append(value)
        elif kind is str:
            if len(value) > MAX_STRING:
                raise CheckpointError("binary checkpoint string exceeds bound")
            tag, payload = TEXT, seen.get(value)
            if payload is None:
                payload = len(seen)
                if payload >= MAX_DICT:
                    raise CheckpointError("binary checkpoint dictionary exceeds bound")
                utf = value.encode("utf-8", errors="surrogatepass")
                if used() + LENGTH.size + len(utf) + 4 > limit:
                    raise CheckpointError("binary checkpoint string lane exceeds bound")
                seen[value] = payload
                strings.extend(LENGTH.pack(len(utf)))
                strings.extend(utf)
        elif value is None:
            tag, payload = CONST, 0
        elif kind is bool:
            tag, payload = CONST, 1 if value else 2
        else:
            raise CheckpointError("unsupported binary checkpoint graph value")
        tape.append((tag << 28) | payload)

    check_cancelled(cancelled)
    try:
        emit(graph, 0)
    finally:
        # The recursive emitter holds the temporary byte lanes and input
        # graph. Break its private cycle on success and cancellation alike.
        emit = None
    check_cancelled(cancelled)
    if used() > limit or edge_count > MAX_VALUES:
        raise CheckpointError("binary checkpoint exceeds bounds")
    return b"".join((HEAD.pack(MAGIC, len(tape), len(numbers), len(wide), len(seen), len(strings)),
                     _bytes(tape), _bytes(numbers), _bytes(wide), bytes(strings)))


def decode_binary(raw, *, cancelled=None):
    _lanes_supported()
    check_cancelled(cancelled)
    if len(raw) <= HEAD.size:
        raise CheckpointError("truncated binary checkpoint")
    view = memoryview(raw)
    magic, nwords, nfloats, nwide, nstrings, ntext = HEAD.unpack_from(view)
    if (magic != MAGIC or not 1 <= nwords <= MAX_VALUES or
            nfloats > MAX_VALUES or nwide > nwords or nstrings > min(MAX_DICT, nwords) or
            nstrings*LENGTH.size > ntext or HEAD.size + nwords*4 + (nfloats+nwide)*8+ntext != len(view)):
        raise CheckpointError("invalid binary checkpoint lane bounds")
    tape, p = _read_lane("I", view, HEAD.size, nwords, 4, cancelled)
    numbers, p = _read_lane("d", view, p, nfloats, 8, cancelled)
    wide, p = _read_lane("q", view, p, nwide, 8, cancelled)
    strings = []
    for i in range(nstrings):
        if not i % 256:
            check_cancelled(cancelled)
        if p+LENGTH.size > len(view):
            raise CheckpointError("truncated binary checkpoint text length")
        u, = LENGTH.unpack_from(view, p)
        p += LENGTH.size
        if u > MAX_STRING*4 or p + u > len(view):
            raise CheckpointError("invalid binary checkpoint text bounds")
        try:
            value = bytes(view[p:p+u]).decode("utf-8", errors="surrogatepass")
        except UnicodeError:
            raise CheckpointError("invalid binary checkpoint text encoding") from None
        if len(value) > MAX_STRING:
            raise CheckpointError("binary checkpoint string exceeds bound")
        strings.append(value)
        p += u
    if p != len(view):
        raise CheckpointError("binary checkpoint text lane has trailing bytes")

    # Explicit stack: scalar-heavy history/reference lanes do not need a
    # Python call or closure allocation per token. Count logical values,
    # including children represented implicitly by REF/F64S.
    pos = f = w = edges = 0
    stack = []
    current, left = [], 1  # virtual parent holds the single graph root
    while True:
        word = tape[pos]
        if not pos % 1024:
            check_cancelled(cancelled)
            if edges >= MAX_VALUES:
                raise CheckpointError("binary checkpoint graph value limit exceeded")
        pos += 1
        edges += 1
        tag, payload = word >> 28, word & MASK
        if tag == SINT:
            value = (payload >> 1) ^ -(payload & 1)
        elif tag == REF and len(stack) < MAX_DEPTH and payload < MAX_REF and edges < MAX_VALUES:
            edges += 1
            value = [payload]
        elif tag == TEXT and payload < nstrings:
            value = strings[payload]
        elif tag == F64 and payload == 0 and f < nfloats:
            value = numbers[f]
            f += 1
            if not isfinite(value):
                raise CheckpointError("nonfinite binary checkpoint float")
        elif tag == LIST and len(stack) < MAX_DEPTH and payload <= nwords-pos and payload <= MAX_VALUES-edges:
            value = []
            if payload:
                current.append(value)
                stack.append((current, left-1))
                current, left = value, payload
                continue
        elif tag == CONST and payload <= 2:
            value = (None, True, False)[payload]
        elif tag == I64 and payload == 0 and w < nwide:
            value = wide[w]
            w += 1
        elif tag == F64S and len(stack) < MAX_DEPTH and 16 <= payload <= nfloats-f and payload <= MAX_VALUES-edges:
            stop = f + payload
            value = []
            for p in range(f, stop, BLOCK_VALUES):
                check_cancelled(cancelled)
                part = numbers[p:min(p+BLOCK_VALUES, stop)]
                if not all(map(isfinite, part)):
                    raise CheckpointError("nonfinite binary checkpoint float")
                value.extend(part)
            f = stop
            edges += payload
        else:
            raise CheckpointError("invalid binary checkpoint opcode or value bounds")
        current.append(value)
        left -= 1
        while left == 0 and stack:
            current, left = stack.pop()
        if left == 0:
            break
        if pos == nwords:
            raise CheckpointError("binary checkpoint tape ended prematurely")

    if pos != nwords or f != nfloats or w != nwide or edges > MAX_VALUES:
        raise CheckpointError("binary checkpoint did not consume its exact lanes")
    result = current[0]
    check_cancelled(cancelled)
    return result
