"""Host-only accounting of what committed Pine roots actually keep alive.

Does not change a resource limit, count logical cells differently or retain
objects past the call. Reports no values, times, object IDs or market data.
"""
from collections import Counter, defaultdict
from sys import getsizeof

from pine_collections import PineArray
from pine_compact_fields import CompactFields
from pine_drawings import PineDrawingRef
from pine_graph import PineObject, _FLAT_ARRAY_TYPES, _REFERENCE_TYPES, object_ids
from pine_table_point import PineChartPoint
from pine_tabular_collections import PineMap, PineMatrix


def _describe(value):
    """Logical children and owned shallow storage, with no extra strong refs."""
    if isinstance(value, PineObject):
        fields = value.fields
        if type(fields) is CompactFields:
            return f"udt:{value.kind}", fields._cells, fields._cells
        return f"udt:{value.kind}", fields.values(), fields
    if isinstance(value, PineChartPoint):
        return "chart.point", value.fields.values(), value.fields
    if isinstance(value, PineDrawingRef):
        return "drawing-ref", (), None
    if type(value) is PineMap:
        return "map", value._pairs.values(), value._pairs
    if isinstance(value, PineMap):
        return "map", tuple(item for _, item in value.entries), None
    if isinstance(value, PineMatrix):
        return f"matrix:{value.element_type}", tuple(item for row in value.row_arrays()
                                                        for item in row.values), value._items
    if type(value) is PineArray:
        return f"array:{value.element_type}", value._items, value._items
    return f"array:{value.element_type}", value.values, None


def _owned_graph_storage(value, backing):
    """Enumerate shallow storage, never recursive Python/scalar payloads."""
    yield "node_wrappers", value
    state = getattr(value, "__dict__", None)
    if state is not None:
        yield "instance_state", state
    if backing is not None:
        yield "backing_stores", backing
    if isinstance(value, PineObject) and type(value.fields) is CompactFields:
        fields = value.fields
        yield "compact_field_wrappers", fields
        yield "compact_shared_layouts", fields._indices
        if fields._graph_hint is not None:
            yield "compact_shared_layouts", fields._graph_hint
            yield "compact_shared_layouts", fields._graph_hint[1]


def describe_persistent_graph(bank, *, cell_budget):
    """Audit each distinct reachable node and non-transitive edge by type.

    Distinct UUIDs are not produced. The type bucket sums count each node
    once; each cell counts once even when two slots alias the same object.
    Root ownership is a union with explicit overlap, not a first-path
    assignment. Cost is shallow Python wrapper/backing-store bytes only,
    excluding scalar payloads, histories, and VM memory. A second, unique
    shallow-byte tally includes per-instance dictionaries and shared object
    layouts that the legacy type buckets omit; neither tally is worker RSS.
    """
    expected = {}
    identities = object_ids(bank.values(), cell_budget=cell_budget, stats=expected)
    stats = defaultdict(Counter)
    edges = Counter()
    root_owners = defaultdict(set)
    node_cells, adjacency = {}, {}
    types = {}
    todo = [value for value in bank.values() if isinstance(value, _REFERENCE_TYPES)]
    counted_storage = set()
    accounted_storage = set()
    physical_bytes = Counter()
    while todo:
        value = todo.pop()
        key = id(value)
        if key in node_cells:
            continue
        kind, children, storage = _describe(value)
        types[key] = kind
        line = stats[kind]
        line["references"] += 1
        line["cells"] += len(children)
        line["wrapper_bytes"] += getsizeof(value)
        if storage is not None and id(storage) not in counted_storage:
            counted_storage.add(id(storage))
            line["backing_store_bytes"] += getsizeof(storage)
        for category, obj in _owned_graph_storage(value, storage):
            storage_id = id(obj)
            if storage_id not in accounted_storage:
                accounted_storage.add(storage_id)
                physical_bytes[category] += getsizeof(obj)
        node_cells[key] = len(children)
        links = []
        if not isinstance(value, PineArray) or value.element_type not in _FLAT_ARRAY_TYPES:
            for child in children:
                if isinstance(child, _REFERENCE_TYPES):
                    child_id = id(child)
                    links.append(child_id)
                    if child_id not in node_cells:
                        todo.append(child)
        adjacency[key] = links
    if identities != node_cells.keys() or sum(node_cells.values()) != expected["cells"]:
        raise RuntimeError("object graph receipt disagrees with the resource validator")
    for key, links in adjacency.items():
        for child in links:
            edges[(types[key], types[child])] += 1
    for name, value in bank.items():
        root = id(value)
        if root in identities:
            root_owners[root].add(name)
    roots = []
    ownership = {}
    # Track at most one first owner per node, plus a shared sentinel. Releasing
    # the group's traversal set avoids retaining duplicate graphs in the audit.
    groups = sorted(root_owners.items(), key=lambda kv: sorted(kv[1]))
    for key, names in groups:
        seen = set()
        walk = [key]
        owner_index = len(roots)
        total_cells = exclusive_cells = 0
        while walk:
            item = walk.pop()
            if item in seen:
                continue
            seen.add(item)
            walk.extend(adjacency[item])
            cost = node_cells[item]
            total_cells += cost
            prior = ownership.get(item)
            if prior is None:
                ownership[item] = owner_index
                exclusive_cells += cost
            elif prior >= 0:
                roots[prior]["exclusive_cells"] -= cost
                ownership[item] = -1
        roots.append(dict(bindings=sorted(names), type=types[key], references=len(seen),
                          cells=total_cells, exclusive_cells=exclusive_cells))
    return {
        **expected,
        "counts_by_type": {kind: dict(count) for kind, count in sorted(stats.items())},
        "edges_by_type": [{"owner": a, "child": b, "occurrences": count}
                          for (a, b), count in sorted(edges.items())],
        "root_groups": sorted(roots, key=lambda x: (-x["cells"], x["bindings"])),
        "unique_shallow_python_storage": {
            "total_bytes": sum(physical_bytes.values()),
            "categories": dict(sorted(physical_bytes.items())),
            "includes_worker_rss": False,
        },
        "overlapping_cells": sum(node_cells[item] for item, count in ownership.items() if count == -1),
    }
