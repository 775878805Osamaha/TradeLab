"""Opt-in fixed-layout Pine UDT fields; sharing a layout does not share values."""
from collections.abc import Mapping, ValuesView
from copy import deepcopy
from functools import lru_cache


@lru_cache(maxsize=256)
def _field_indices(names):
    # The index is private and never mutated. Eviction leaves existing
    # objects' layout references alive; it does not change their value storage.
    return {name: ordinal for ordinal, name in enumerate(names)}


class _CompactValues(ValuesView):
    __slots__ = ()

    def __iter__(self):
        return iter(self._mapping._cells)


class CompactFields(Mapping):
    """One cell per declared field, using a shared immutable logical layout.

    Pine declares all fields at construction; adding/removing field names is
    not a language operation. Values are mutable and alias preserving.
    """

    __slots__ = ("_indices", "_cells")

    def __init__(self, fields):
        self._indices = _field_indices(tuple(fields))
        self._cells = list(fields.values())

    def __len__(self):
        return len(self._cells)

    def __iter__(self):
        return iter(self._indices)

    def __contains__(self, name):
        return name in self._indices

    def __getitem__(self, name):
        return self._cells[self._indices[name]]

    def __setitem__(self, name, value):
        self._cells[self._indices[name]] = value

    def values(self):
        return _CompactValues(self)

    def copy(self):
        result = object.__new__(type(self))
        result._indices = self._indices
        result._cells = self._cells.copy()
        return result

    def __deepcopy__(self, memo):
        result = object.__new__(type(self))
        memo[id(self)] = result
        result._indices = self._indices
        result._cells = deepcopy(self._cells, memo)
        return result
