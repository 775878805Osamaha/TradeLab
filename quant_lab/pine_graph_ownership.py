"""Opt-in forensic census; never changes graph reachability or application limits."""
from collections import Counter, defaultdict, deque

from pine_collections import PineArray
from pine_graph import _FLAT_ARRAY_TYPES, _REFERENCE_TYPES, object_ids
from pine_graph_receipt import _describe, describe_persistent_graph


def audit_reachable_cells(bank, *, cell_budget):
    """Prove a partition of the charged identity graph by root, depth, and shape.

    Counts refer only to the persistent graph visible to the existing guard.
    Neither absence of an extra root nor an alias proves a node is dead.
    No live object, scalar value, object ID, or edge path is returned.
    """
    distance = {}
    incoming = Counter()
    root_occurrences = Counter()
    pending = deque()
    for value in bank.values():
        if isinstance(value, _REFERENCE_TYPES):
            key = id(value)
            root_occurrences[key] += 1
            if key not in distance:
                distance[key] = 0
                pending.append(value)

    nodes = {}
    contents = defaultdict(Counter)
    depth_counts = defaultdict(Counter)
    while pending:
        value = pending.popleft()
        key = id(value)
        kind, children, _ = _describe(value)
        counts = contents[kind]
        depth = distance[key]
        depth_counts[depth]["references"] += 1
        depth_counts[depth]["cells"] += len(children)
        counts["references"] += 1
        counts["cells"] += len(children)
        edges = 0
        if not isinstance(value, PineArray) or value.element_type not in _FLAT_ARRAY_TYPES:
            for v in children:
                if not isinstance(v, _REFERENCE_TYPES):
                    continue
                edges += 1
                child = id(v)
                incoming[child] += 1
                if child not in distance:
                    distance[child] = depth + 1
                    pending.append(v)
        counts["reference_slots"] += edges
        counts["scalar_or_empty_slots"] += len(children) - edges
        nodes[key] = (kind, len(children))
    link_counts = defaultdict(Counter)
    for identity, (kind, slots) in nodes.items():
        occurrences = incoming[identity] + root_occurrences[identity]
        if occurrences == 0:
            raise RuntimeError("unwitnessed reachable node")
        label = "single_inbound" if occurrences == 1 else "multiple_inbound"
        link_counts[label]["references"] += 1
        link_counts[label]["cells"] += slots
        contents[kind][label + "_references"] += 1
        contents[kind][label + "_cells"] += slots
    cells = sum(n for _, n in nodes.values())
    references = len(nodes)
    validator_counts = {}
    validated = object_ids(bank.values(), cell_budget=cell_budget, stats=validator_counts)
    if validated != nodes.keys() or validator_counts != {"cells": cells, "references": references}:
        raise RuntimeError("ownership audit disagrees with validated reachable identities")
    del validated
    # Release the BFS identity maps before invoking the separate DFS and
    # root-ownership auditor so the two scratch graphs do not coexist.
    del nodes, incoming, root_occurrences, distance, pending
    checked = describe_persistent_graph(bank, cell_budget=cell_budget)
    if (cells != checked["cells"] or references != checked["references"]
            or {k: (v["cells"], v["references"]) for k, v in contents.items()}
            != {k: (v["cells"], v["references"]) for k, v in checked["counts_by_type"].items()}):
        raise RuntimeError("ownership audit disagrees with the reference graph guard")
    groups = checked["root_groups"]
    common = checked["overlapping_cells"]
    if common + sum(row["exclusive_cells"] for row in groups) != cells:
        raise RuntimeError("root ownership does not partition logical cells")
    return {
        "scope": "persistent guard graph; no information about unreachable or uncharged allocations",
        "all_charged_slots_witnessed_from_roots": True,
        "unreachable_charged_cells": 0,
        "cells": cells,
        "references": references,
        "root_groups": groups,
        "overlapping_root_cells": common,
        "by_kind_and_slot_role": {k: dict(v) for k, v in sorted(contents.items())},
        "by_minimum_root_hops": {k: dict(v) for k, v in sorted(depth_counts.items())},
        "by_inbound_multiplicity": {k: dict(v) for k, v in sorted(link_counts.items())},
    }
