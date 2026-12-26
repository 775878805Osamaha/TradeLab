"""Differential resource validation of the alias graph traversal."""
import random
import unittest

from pine_collections import PineArray
from pine_compact_fields import CompactFields
from pine_drawings import PineDrawingRef
from pine_frontend import PineError
from pine_graph import PersistentGraphCellLimit, PineObject, object_ids
from pine_table_point import PineChartPoint
from pine_tabular_collections import PineMap, PineMatrix, dispatch_map


def reference_ids(values):
    """Stage 6 walk, deliberately independent of the optimized worklist."""
    seen = set()
    todo = [(v, 0) for v in values]
    cells = 0
    while todo:
        value, depth = todo.pop()
        if not isinstance(value, (PineObject, PineArray, PineMap, PineMatrix,
                                  PineDrawingRef, PineChartPoint)) or id(value) in seen:
            continue
        if depth > 32:
            raise PineError("persistent object graph exceeds depth 32")
        seen.add(id(value))
        if isinstance(value, (PineObject, PineChartPoint)):
            children = value.fields.values()
        elif isinstance(value, PineMap):
            children = tuple(v for _, v in value.entries)
        elif isinstance(value, PineMatrix):
            children = tuple(v for row in value.row_arrays() for v in row.values)
        elif isinstance(value, PineDrawingRef):
            children = ()
        elif value.element_type in {"int", "float", "bool", "string", "color"}:
            cells += len(value)
            children = ()
        else:
            children = value.values
        cells += len(children)
        if cells > 100_000:
            raise PineError("persistent object graph exceeds 100000 cells")
        todo.extend((v, depth + 1) for v in children)
    return seen


def reference_type(value):
    return getattr(value, "kind", None)


class GraphWalkTests(unittest.TestCase):
    def parity(self, values):
        def evaluate(fn):
            try:
                return fn(values)
            except PineError as e:
                return str(e)
        self.assertEqual(evaluate(object_ids), evaluate(reference_ids))

    def test_generated_cyclic_graphs_and_scalar_heavy_fields(self):
        for seed in range(12):
            rand = random.Random(seed)
            nodes = [PineObject("Node", dict(score=i, na=None, label="fixture", ok=False))
                     for i in range(64)]
            for node in nodes:
                node.fields.update(
                    link=rand.choice(nodes),
                    edges=PineArray("Node", rand.choices(nodes, k=3), reference_type),
                )
            self.parity([None, False, nodes[0], nodes[-1], nodes[0]])

    def test_reference_order_and_depth_are_unchanged(self):
        end = PineObject("Node", {})
        chain = end
        for _ in range(33):
            chain = PineObject("Node", {"next": chain, "atom": 6})
        # Last-in first-out order determines whether a shared reference is
        # already known at the moment it is reached via a long path.
        for roots in ([chain, end], [end, chain], [chain]):
            self.parity(roots)
        self.assertEqual(len(object_ids([chain, end])), 34)
        with self.assertRaisesRegex(PineError, "depth 32"):
            object_ids([end, chain])

    def test_cell_cap_counts_atoms_na_and_repeated_aliases(self):
        shared = PineObject("Node", {})
        values = PineArray("Node", [shared] * 50000 + [None] * 50000, reference_type)
        self.parity([values, shared])
        self.assertEqual(object_ids([values]), {id(values), id(shared)})
        self.parity([values, shared, PineArray("int", [42])])
        with self.assertRaisesRegex(PineError, "100000 cells"):
            object_ids([values, PineArray("int", [42])])

    def test_seen_cycle_beyond_depth_is_not_a_new_reference(self):
        root = PineObject("Node", {"next": None})
        tip = root
        for _ in range(32):
            tip = PineObject("Node", CompactFields(
                {"next": tip, "score": 0}, scalar_names=("score",)))
        root.fields["next"] = tip
        self.parity([root])
        stats = {}
        self.assertEqual(len(object_ids([root], stats=stats)), 33)
        self.assertEqual(stats, {"cells": 65, "references": 33})
        # Replacing the back edge by an as-yet unseen leaf at depth 33
        # must still cause a depth failure even with compact scalar hints.
        cut = tip
        for _ in range(31):
            cut = cut.fields["next"]
        cut.fields["next"] = PineObject("Node", {})
        self.parity([root])
        with self.assertRaisesRegex(PineError, "depth 32"):
            object_ids([root])

    def test_visited_alias_slots_still_count_at_exact_budget_boundary(self):
        parent = PineObject("Node", {"array": None})
        child = PineObject("Node", CompactFields(
            {"owner": parent, "score": 0}, scalar_names=("score",)))
        aliases = PineArray("Node", [child] * 99_997, reference_type)
        parent.fields["array"] = aliases
        stats = {}
        self.assertEqual(object_ids([parent], stats=stats),
                         {id(parent), id(child), id(aliases)})
        self.assertEqual(stats, {"cells": 100_000, "references": 3})
        parent.fields["extra"] = 1
        with self.assertRaises(PersistentGraphCellLimit) as raised:
            object_ids([parent])
        self.assertEqual(raised.exception.receipt(), {
            "dimension": "logical_cells",
            "limit": 100_000,
            "visited_cells_at_rejection": 100_001,
            "visited_references_at_rejection": 3,
            "complete_census": False,
        })

    def test_wide_worklist_preserves_alias_order_at_depth_boundary(self):
        shared = PineObject("Node", {})
        chain = shared
        for _ in range(32):
            chain = PineObject("Node", {"next": chain})
        filler = [None] * 256
        for tail in ([chain, shared], [shared, chain]):
            array = PineArray("Node", [*filler, *tail], reference_type)
            self.parity([array])
        safe = PineArray("Node", [*filler, chain, shared], reference_type)
        self.assertEqual(len(object_ids([safe])), 34)
        too_deep_first = PineArray("Node", [*filler, shared, chain], reference_type)
        with self.assertRaisesRegex(PineError, "depth 32"):
            object_ids([too_deep_first])

    def test_nested_wide_arrays_preserve_budget_rejection_prefix(self):
        # A large array's cells are charged before any element; the order of
        # child visits still determines the fail-fast receipt's counts.
        root = PineObject("Node", {})
        heavy = PineObject("Node", {"list": PineArray("int", [0] * 99_000)})
        sibling = PineObject("Node", {"a": 1, "b": 2})
        first = PineArray("Node", [None] * 600 + [heavy, sibling], reference_type)
        second = PineArray("Node", [None] * 600 + [root], reference_type)
        root.fields.update(first=first, second=second)
        with self.assertRaises(PersistentGraphCellLimit) as raised:
            object_ids([root])
        self.assertEqual(raised.exception.receipt(), {
            "dimension": "logical_cells",
            "limit": 100_000,
            "visited_cells_at_rejection": 100_208,
            "visited_references_at_rejection": 6,
            "complete_census": False,
        })

    def test_matrix_map_drawing_chartpoint_and_shared_memos(self):
        point = PineChartPoint(100, 3, 12)
        line = PineDrawingRef("line", 7, object())
        shared = PineObject("Node", {"point": point, "line": line})
        grid = PineMatrix("Node", 2, 4, shared, reference_type)
        mapping = PineMap("int", "Node", reference_type)
        dispatch_map("put", mapping, 9, shared)
        dispatch_map("put", mapping, 8, None)
        shared.fields.update(map=mapping, matrix=grid)
        self.parity([mapping, point, grid])
        self.assertEqual(object_ids([mapping]), {id(x) for x in (mapping, shared, grid, point, line)})

    def test_preserve_subclass_views(self):
        reachable = PineObject("Node", {})
        class CustomArray(PineArray):
            @property
            def values(self):
                return (reachable,)
        class CustomMap(PineMap):
            @property
            def entries(self):
                return ((0, reachable),)
        for container in (CustomArray("Node"), CustomMap("int", "Node")):
            self.parity([container])
            self.assertEqual(object_ids([container]), {id(container), id(reachable)})
