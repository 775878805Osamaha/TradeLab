"""Alias-preserving snapshots for Pine user-defined records."""
from copy import deepcopy
from dataclasses import dataclass

from pine_collections import PineArray
from pine_drawings import PineDrawingRef
from pine_frontend import PineError
from pine_table_point import PineChartPoint
from pine_tabular_collections import PineMap, PineMatrix

_ATOMIC = frozenset((int, float, str, bool, type(None)))
_MISSING = object()


def _snapshot_fields(fields, memo):
    key = id(fields)
    previous = memo.get(key, _MISSING)
    if previous is not _MISSING:
        return previous
    if type(fields) is not dict or any(type(name) is not str for name in fields):
        return deepcopy(fields, memo)
    out = {}
    memo[key] = out
    memo.setdefault(id(memo), []).append(fields)
    for name, value in fields.items():
        out[name] = value if type(value) in _ATOMIC else deepcopy(value, memo)
    return out


@dataclass(eq=False)
class PineObject:
    """Mutable Pine record. Snapshots use a memo shared with surrounding arrays."""

    kind: str
    fields: dict

    def __deepcopy__(self, memo):
        cls = type(self)
        out = cls.__new__(cls)
        memo[id(self)] = out
        state = self.__dict__
        key = id(state)
        saved = memo.get(key, _MISSING)
        if saved is not _MISSING:
            out.__dict__ = saved
        elif (cls is PineObject and len(state) == 2 and type(self.kind) is str
              and self.fields is not state):
            # Register before descending: cycles may pass through the record,
            # an array, and any of the explicitly aliased root dictionaries.
            new_state = {}
            memo[key] = new_state
            memo.setdefault(id(memo), []).append(state)
            out.__dict__ = new_state
            out.kind = self.kind
            out.fields = _snapshot_fields(self.fields, memo)
        else:
            out.__dict__ = deepcopy(state, memo)
        if cls is not PineObject:
            from types import MemberDescriptorType
            for base in cls.__mro__:
                for entry in vars(base).values():
                    if isinstance(entry, MemberDescriptorType):
                        try:
                            value = entry.__get__(self, cls)
                        except AttributeError:
                            continue
                        entry.__set__(out, deepcopy(value, memo))
        return out


_REFERENCE_TYPES = (PineObject, PineArray, PineMap, PineMatrix, PineDrawingRef, PineChartPoint)
DEFAULT_PERSISTENT_CELLS = 100_000
# Explicit, bounded opt-in for isolated offline replay. Never implied by a
# script, remote request context, account setting, or statement budget.
MAX_PERSISTENT_CELLS = 250_000
_FLAT_ARRAY_TYPES = frozenset(("int", "float", "bool", "string", "color"))


def check_cell_budget(value):
    if type(value) is not int or not DEFAULT_PERSISTENT_CELLS <= value <= MAX_PERSISTENT_CELLS:
        raise PineError(f"persistent_cell_budget must be in [{DEFAULT_PERSISTENT_CELLS},{MAX_PERSISTENT_CELLS}]")
    return value


def persistence_root_ids(values):
    """Ordered roots as the depth/cell validator visits them (including aliases)."""
    return tuple(id(child) for child in values if isinstance(child, _REFERENCE_TYPES))


def same_persistence_topology(before, after):
    """Does a written cell container preserve count and reference walk order?"""
    if len(before) != len(after):
        return False
    prior = before.values() if type(before) is dict else before
    current = after.values() if type(after) is dict else after
    return all(a is b or (not isinstance(a, _REFERENCE_TYPES) and
                         not isinstance(b, _REFERENCE_TYPES)) for a, b in zip(prior, current))


def object_ids(values, *, cell_budget=DEFAULT_PERSISTENT_CELLS, stats=None):
    """Validate one persistence bank without materializing scalar work items.

    Every container cell is counted even when its child is scalar, missing,
    or a duplicate reference. Reference children are still visited in the
    same last-in-first-out order as the original VM validator.
    """
    check_cell_budget(cell_budget)
    refs = _REFERENCE_TYPES
    atoms = _ATOMIC
    todo = [(child, 0) for child in values if isinstance(child, refs)]
    seen = set()
    cells = 0
    while todo:
        value, depth = todo.pop()
        identity = id(value)
        if identity in seen:
            continue
        if depth > 32:
            raise PineError("persistent object graph exceeds depth 32")
        seen.add(identity)

        if isinstance(value, (PineObject, PineChartPoint)):
            children = value.fields.values()
        elif type(value) is PineMap:
            children = value._pairs.values()
        elif isinstance(value, PineMap):
            children = tuple(child for _, child in value.entries)
        elif isinstance(value, PineMatrix):
            children = tuple(child for row in value.row_arrays() for child in row.values)
        elif isinstance(value, PineDrawingRef):
            continue
        elif value.element_type in _FLAT_ARRAY_TYPES:
            cells += len(value)
            if cells > cell_budget:
                raise PineError(f"persistent object graph exceeds {cell_budget} cells")
            continue
        else:
            children = value._items if type(value) is PineArray else value.values

        cells += len(children)
        if cells > cell_budget:
            raise PineError(f"persistent object graph exceeds {cell_budget} cells")
        next_depth = depth + 1
        todo.extend((child, next_depth) for child in children
                    if type(child) not in atoms and isinstance(child, refs))
    if stats is not None:
        stats.update(cells=cells, references=len(seen))
    return seen
