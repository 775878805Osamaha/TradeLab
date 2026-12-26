"""Alias-preserving snapshots for Pine user-defined records."""
from copy import deepcopy
from dataclasses import dataclass

from pine_collections import PineArray
from pine_compact_fields import CompactFields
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
_EXACT_REFERENCES = frozenset(_REFERENCE_TYPES)
_EXACT_SCALARS = _ATOMIC | {bytes, complex, tuple, list, dict, set, frozenset}
DEFAULT_PERSISTENT_CELLS = 100_000
# Explicit, bounded opt-in for isolated offline replay. Never implied by a
# script, remote request context, account setting, or statement budget.
MAX_PERSISTENT_CELLS = 250_000
_FLAT_ARRAY_TYPES = frozenset(("int", "float", "bool", "string", "color"))
# A wide Pine array can own thousands of reference slots. Keep one
# iterator over a shallow frontier snapshot at their common depth instead
# of retaining a Python work tuple for every slot until its turn.
_WIDE_FRONTIER = 256
_FRONTIER_ITER = type(reversed([]))


class PersistentGraphCellLimit(PineError):
    """A fail-fast logical quota crossing, not a worker memory measurement.

    Counts describe the visited prefix only. Do not walk rejected work
    past the limit to produce a total: doing so would defeat the guard.
    """

    def __init__(self, limit, visited_cells, visited_references):
        super().__init__(f"persistent object graph exceeds {limit} cells")
        self.limit = limit
        self.visited_cells = visited_cells
        self.visited_references = visited_references

    def receipt(self):
        return {
            "dimension": "logical_cells",
            "limit": self.limit,
            "visited_cells_at_rejection": self.visited_cells,
            "visited_references_at_rejection": self.visited_references,
            "complete_census": False,
        }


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
    # Resolve extensions once per encountered Python type. Exact runtime
    # classes account for all normal Pine values; subclass fallbacks preserve
    # custom collection views and the original resource/depth semantics.
    classify = dict.fromkeys(_EXACT_REFERENCES, True)
    classify.update(dict.fromkeys(_EXACT_SCALARS, False))

    def reference(value):
        klass = type(value)
        known = classify.get(klass)
        if known is None:
            known = classify[klass] = isinstance(value, _REFERENCE_TYPES)
        return known

    known_reference = classify.get
    todo = [(child, 0) for child in values if reference(child)]
    seen = set()
    add = seen.add
    append = todo.append
    pop = todo.pop
    cells = 0
    while todo:
        value, depth = item = pop()
        klass = type(value)
        if klass is _FRONTIER_ITER:
            child = next(value, _MISSING)
            if child is _MISSING:
                continue
            append(item)
            value = child
            klass = type(child)
        identity = id(value)
        if identity in seen:
            continue
        if depth > 32:
            raise PineError("persistent object graph exceeds depth 32")
        add(identity)

        if klass is PineObject or klass is PineChartPoint:
            fields = value.fields
            if type(fields) is CompactFields:
                children = fields._cells
                if (hint := fields._graph_hint) is not None:
                    # Charge every logical slot; skip only slots proven
                    # atomic by the compact field store. All possibly
                    # reachable edges retain original LIFO/depth order.
                    cells += len(children)
                    if cells > cell_budget:
                        raise PersistentGraphCellLimit(cell_budget, cells, len(seen))
                    next_depth = depth + 1
                    for i in hint[1]:
                        child = children[i]
                        known = known_reference(type(child))
                        if (known or (known is None and reference(child))) and id(child) not in seen:
                            append((child, next_depth))
                    continue
            else:
                children = fields.values()
        elif klass is PineArray:
            if value._kind in _FLAT_ARRAY_TYPES:
                cells += len(value._items)
                if cells > cell_budget:
                    raise PersistentGraphCellLimit(cell_budget, cells, len(seen))
                continue
            # Preserve the tight worklist path for reference arrays, which
            # commonly own distinct records rather than backward links.
            children = value._items
            cells += len(children)
            if cells > cell_budget:
                raise PersistentGraphCellLimit(cell_budget, cells, len(seen))
            next_depth = depth + 1
            if len(children) >= _WIDE_FRONTIER:
                # Classify in the original forward order. Snapshot only
                # references, preserving aliases and the same reverse visit
                # order even if a host-defined subclass exposes custom views.
                frontier = [child for child in children
                            if (known := known_reference(type(child)))
                            or (known is None and reference(child))]
                if frontier:
                    append((reversed(frontier), next_depth))
                del frontier
            else:
                for child in children:
                    known = known_reference(type(child))
                    if known or (known is None and reference(child)):
                        append((child, next_depth))
            continue
        elif klass is PineMap:
            children = value._pairs.values()
        elif klass is PineDrawingRef:
            continue
        elif isinstance(value, (PineObject, PineChartPoint)):
            fields = value.fields
            children = fields._cells if type(fields) is CompactFields else fields.values()
        elif isinstance(value, PineMap):
            children = tuple(child for _, child in value.entries)
        elif isinstance(value, PineMatrix):
            children = tuple(child for row in value.row_arrays() for child in row.values)
        elif isinstance(value, PineDrawingRef):
            continue
        elif value.element_type in _FLAT_ARRAY_TYPES:
            cells += len(value)
            if cells > cell_budget:
                raise PersistentGraphCellLimit(cell_budget, cells, len(seen))
            continue
        else:
            children = value.values

        cells += len(children)
        if cells > cell_budget:
            raise PersistentGraphCellLimit(cell_budget, cells, len(seen))
        next_depth = depth + 1
        # The graph is visited last-in first-out. Preserve exact child order,
        # including pending alias multiplicity (important for bounded depth
        # checks). An already visited child would be discarded before the
        # depth check anyway; do not allocate a work item for that back edge.
        for child in children:
            known = known_reference(type(child))
            if (known or (known is None and reference(child))) and id(child) not in seen:
                append((child, next_depth))
    if stats is not None:
        stats.update(cells=cells, references=len(seen))
    return seen
