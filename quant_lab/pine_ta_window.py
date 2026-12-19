"""Runtime-owned scalar storage for large TA windows, not a Pine collection.

Ordinary or restored deques are admitted only after checking every sample.
Subsequent append/update APIs reject non-scalars at the boundary, allowing a
snapshot to share immutable samples without rescanning the entire window.
Checkpoint encoding remains the ordinary deque tag and decoder.
"""
from collections import deque

_ATOMIC = frozenset((type(None), bool, int, float, str))
_is_atomic_type = _ATOMIC.__contains__


def atomic_samples(values):
    return all(map(_is_atomic_type, map(type, values)))


def _scalar(value):
    if not _is_atomic_type(type(value)):
        raise ValueError("a TA scalar window cannot contain a mutable or foreign sample")
    return value


class TAScalarWindow(deque):
    __slots__ = ()

    def __init__(self, iterable=(), maxlen=None):
        super().__init__(map(_scalar, iterable), maxlen)

    @classmethod
    def _from_validated(cls, values, limit):
        # This protocol's only callers hold either an already typed source
        # or the just-checked plain deque. The public constructor checks.
        result = deque.__new__(cls)
        deque.__init__(result, values, limit)
        return result

    def copy(self):
        return TAScalarWindow._from_validated(self, self.maxlen)

    __copy__ = copy

    def __deepcopy__(self, memo):
        result = self.copy()
        memo[id(self)] = result
        return result

    def append(self, value):
        return super().append(_scalar(value))

    def appendleft(self, value):
        return super().appendleft(_scalar(value))

    def extend(self, values):
        return super().extend(map(_scalar, tuple(self) if values is self else values))

    def extendleft(self, values):
        return super().extendleft(map(_scalar, tuple(self) if values is self else values))

    def insert(self, position, value):
        return super().insert(position, _scalar(value))

    def __setitem__(self, position, value):
        return super().__setitem__(position, _scalar(value))

    def __iadd__(self, values):
        self.extend(values)
        return self
