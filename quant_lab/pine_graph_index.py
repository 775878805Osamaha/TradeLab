"""Experimental transactional adjacency index for the journal-backed Pine bank.

Only integer identities and immutable edge packets survive a successful walk.
The journal's old roots and shallow pre-images keep old identities live until
validation ends, so ID reuse within that transaction cannot misidentify an
edge. A new runtime/checkpoint must rebuild this index. Each walk still marks
reachability in the reference validator's LIFO order: aliases, cycles, depth,
and charged cells therefore keep their existing semantics.
"""
from dataclasses import dataclass

from pine_collections import PineArray
from pine_compact_fields import CompactFields
from pine_drawings import PineDrawingRef
from pine_frontend import PineError
from pine_graph import (
    MAX_PERSISTENT_CELLS, PersistentGraphCellLimit, PineObject, _EXACT_REFERENCES, _EXACT_SCALARS,
    _FLAT_ARRAY_TYPES, _REFERENCE_TYPES, check_cell_budget,
)
from pine_table_point import PineChartPoint
from pine_tabular_collections import PineMap, PineMatrix


@dataclass(frozen=True, slots=True)
class GraphNode:
    storage_id: int | None
    primitive: bool
    cells: int
    edges: tuple[int, ...]


# Scalar-only packets need no child tuple or Python dataclass. The low
# bits hold the primitive-array marker and a bounded logical cell count;
# all higher bits hold the full identity token. Derive the width from the
# existing hard limit (no pointer-width or alignment assumption).
_LEAF_CELL_BITS = MAX_PERSISTENT_CELLS.bit_length()
_LEAF_SHIFT = _LEAF_CELL_BITS + 1
_LEAF_CELLS = (1 << _LEAF_CELL_BITS) - 1


def _packed_leaf(storage_id, cells, primitive):
    return ((storage_id or 0) << _LEAF_SHIFT) | (cells << 1) | int(primitive)


def _backing(value):
    cls = type(value)
    if cls is PineObject or cls is PineChartPoint:
        fields = value.fields
        if type(fields) is CompactFields:
            return fields._cells, False
        if type(fields) is dict:
            return fields, False
    elif cls is PineArray:
        return value._items, value._kind in _FLAT_ARRAY_TYPES
    elif cls is PineMap:
        return value._pairs, False
    elif cls is PineMatrix:
        # Exact matrices are rectangular. The ordinary validator flattens
        # copied row views; their values are the actual row-major storage.
        if len(value._items) == value.row_count * value.column_count:
            return value._items, False
    elif cls is PineDrawingRef:
        return None, False
    # Host-defined collection views or field storage are not indexable.
    return MISSING


MISSING = object()


class _GraphIndex(dict):
    def __deepcopy__(self, memo):
        # The runtime clones Pine object identities. A cloned numeric index
        # cannot be used there and rebuilding it saves copying every packet.
        return _GraphIndex()



def indexed_object_graph(values, *, cell_budget, previous=None, dirty=None, pack_leaves=False):
    """Return (index, ids, stats), or None for an unsupported host graph.

    Dirty is a mapping of backing-storage ID to live values from the current
    transaction's journal. It is keyed by storage, not by the mutating owner:
'    aliased field dictionaries invalidate all packets pointing at that store.
    With the experimental pack_leaves option, scalar-only packets retain
    the same data in an integer; branches use the same ordered edge tuples.
    """
    check_cell_budget(cell_budget)
    previous = {} if previous is None else previous
    dirty = {} if dirty is None else dirty
    classify = dict.fromkeys(_EXACT_REFERENCES, True)
    classify.update(dict.fromkeys(_EXACT_SCALARS, False))

    def reference(value):
        cls = type(value)
        known = classify.get(cls)
        if known is None:
            known = classify[cls] = isinstance(value, _REFERENCE_TYPES)
        return known

    roots = [(value, 0) for value in values if reference(value)]
    pending = roots
    found = _GraphIndex()
    cells = reused = reshaped = 0
    get_prior = previous.get
    get_dirty = dirty.get
    while pending:
        value, depth = pending.pop()
        is_token = type(value) is int  # Only cached edge packets use tokens.
        identity = value if is_token else id(value)
        if identity in found:
            continue
        if depth > 32:
            raise PineError("persistent object graph exceeds depth 32")
        node = get_prior(identity)
        packed = type(node) is int
        storage_id = node >> _LEAF_SHIFT if packed else (node.storage_id if node is not None else None)
        backing = get_dirty(storage_id, MISSING) if node is not None else MISSING
        if node is not None and backing is MISSING:
            reused += 1
            if packed:
                count, children = (node >> 1) & _LEAF_CELLS, ()
            else:
                count, children = node.cells, node.edges
        else:
            reshaped += 1
            if node is not None:
                primitive = bool(node & 1) if packed else node.primitive
            else:
                if is_token:
                    # Caller supplied an incomplete/stale adjacency index.
                    return None
                info = _backing(value)
                if info is MISSING:
                    return None
                backing, primitive = info
            if backing is None:
                count, children = 0, ()
            else:
                count = len(backing)
                sequence = backing.values() if type(backing) is dict else backing
                children = () if primitive else tuple(item for item in sequence if reference(item))
            storage_id = id(backing) if backing is not None else None
            node = (_packed_leaf(storage_id, count, primitive)
                    if pack_leaves and not children and count <= _LEAF_CELLS else
                    GraphNode(storage_id, primitive, count, tuple(id(item) for item in children)))
        found[identity] = node
        cells += count
        if cells > cell_budget:
            raise PersistentGraphCellLimit(cell_budget, cells, len(found))
        if children:
            next_depth = depth + 1
            pending.extend([(child, next_depth) for child in children])
    return found, set(found), dict(cells=cells, references=len(found),
                                   indexed_graph_reused_nodes=reused,
                                   indexed_graph_reshaped_nodes=reshaped)
