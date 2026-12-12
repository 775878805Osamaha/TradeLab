"""Opt-in fixed-layout Pine UDT fields; sharing a layout does not share values."""
from collections.abc import Mapping, ValuesView
from copy import deepcopy
from functools import lru_cache


@lru_cache(maxsize=256)
def _field_indices(names):
    # The index is private and never mutated. Eviction leaves existing
    # objects' layout references alive; it does not change their value storage.
    return {name: ordinal for ordinal, name in enumerate(names)}


# These exact immutable types cannot be Pine graph references. The hint
# is conservative: unsupported host values disable it, not the traversal.
_NO_REFERENCE = frozenset((int, float, bool, str, type(None)))


@lru_cache(maxsize=256)
def _graph_layout(names, scalar_names):
    mask = sum(1 << i for i, name in enumerate(names) if name in scalar_names)
    slots = tuple(i for i in range(len(names)) if not mask & (1 << i))
    return (mask, slots) if mask else None


class _CompactValues(ValuesView):
    __slots__ = ()

    def __iter__(self):
        return iter(self._mapping._cells)


class CompactFields(Mapping):
    """One cell per declared field, using a shared immutable logical layout.

    Pine declares all fields at construction; adding/removing field names is
    not a language operation. Values are mutable and alias preserving.
    """

    __slots__ = ("_indices", "_cells", "_graph_hint")

    def __init__(self, fields, *, scalar_names=()):
        names = tuple(fields)
        self._indices = _field_indices(names)
        self._cells = list(fields.values())
        hint = _graph_layout(names, frozenset(scalar_names)) if scalar_names else None
        if hint and any(hint[0] & (1 << i) and type(value) not in _NO_REFERENCE
                        for i, value in enumerate(self._cells)):
            hint = None
        self._graph_hint = hint

    def __len__(self):
        return len(self._cells)

    def __iter__(self):
        return iter(self._indices)

    def __contains__(self, name):
        return name in self._indices

    def __getitem__(self, name):
        return self._cells[self._indices[name]]

    def __setitem__(self, name, value):
        i = self._indices[name]
        hint = self._graph_hint
        if hint is not None and type(value) not in _NO_REFERENCE and hint[0] & (1 << i):
            # Once relaxed, rollback to any previously valid list also
            # remains safe without journaling this non-semantic hint.
            self._graph_hint = None
        self._cells[i] = value

    def values(self):
        return _CompactValues(self)

    def copy(self):
        result = object.__new__(type(self))
        result._indices = self._indices
        result._graph_hint = self._graph_hint
        result._cells = self._cells.copy()
        return result

    def __deepcopy__(self, memo):
        result = object.__new__(type(self))
        memo[id(self)] = result
        result._indices = self._indices
        result._graph_hint = self._graph_hint
        result._cells = deepcopy(self._cells, memo)
        return result
