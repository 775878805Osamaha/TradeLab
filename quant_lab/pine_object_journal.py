"""Copy-on-first-write transaction for the reachable Pine persistence bank.

This is intentionally independent of Pine source identifiers. Keep the
ordinary graph guard after evaluation: structural sharing does not make
reachable Pine cells free, nor does it relax alias/depth validation.
"""
from pine_collections import PineArray
from pine_compact_fields import CompactFields
from pine_graph import same_persistence_topology
from pine_tabular_collections import PineMap, PineMatrix


_ARRAY_WRITES = frozenset(("set", "push", "pop", "shift", "unshift", "clear",
                           "remove", "insert", "reverse", "fill", "sort", "concat"))
_MAP_WRITES = frozenset(("put", "remove", "clear", "put_all"))
_MATRIX_WRITES = frozenset(("set", "swap_rows", "swap_columns", "fill", "reverse"))


class ObjectMutationJournal:
    """Save one shallow pre-image per mutable container touched in an update."""

    __slots__ = ("_committed", "_undo")

    def __init__(self, committed):
        self._committed = committed
        self._undo = {}

    def _save(self, owner, storage):
        if id(owner) not in self._committed or id(storage) in self._undo:
            return
        self._undo[id(storage)] = (storage, storage.copy())

    def record_fields(self, owner):
        fields = owner.fields
        self._save(owner, fields._cells if type(fields) is CompactFields else fields)

    def record_collection(self, owner, method):
        if type(owner) is PineArray and method in _ARRAY_WRITES:
            self._save(owner, owner._items)
        elif type(owner) is PineMap and method in _MAP_WRITES:
            self._save(owner, owner._pairs)
        elif type(owner) is PineMatrix and method in _MATRIX_WRITES:
            self._save(owner, owner._items)

    def touched_storages(self):
        return {identity: storage for identity, (storage, _) in self._undo.items()}

    def preserves_topology(self):
        return all(same_persistence_topology(old, current)
                   for current, old in self._undo.values())

    def __len__(self):
        return len(self._undo)

    def rollback(self):
        for storage, old in reversed(self._undo.values()):
            if type(storage) is list:
                storage[:] = old
            else:
                storage.clear()
                storage.update(old)
        self._undo.clear()
