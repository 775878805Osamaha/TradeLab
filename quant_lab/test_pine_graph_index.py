"""Differential validation for the exact, opt-in dirty-store graph index."""
from copy import deepcopy
import gc
from weakref import ref
from random import Random
import unittest

from pine_collections import PineArray, dispatch_array
from pine_compact_fields import CompactFields
from pine_frontend import PineError
from pine_graph import PineObject, object_ids
from pine_graph_index import indexed_object_graph
from pine_object_journal import ObjectMutationJournal
from pine_runtime import Bar, PineRuntime
from pine_tabular_collections import PineMap, PineMatrix, dispatch_map, dispatch_matrix

BUDGET = 100_000


def array(values=()):
    return PineArray("Item", values, lambda item: item.kind)


def validate(roots, old=None, dirty=None, *, compact=False):
    stat = {}
    exact = object_ids(roots, stats=stat)
    packets, seen, count = indexed_object_graph(roots, cell_budget=BUDGET, previous=old, dirty=dirty, pack_leaves=compact)
    assert exact == seen == set(packets)
    assert stat == {k: count[k] for k in stat}
    return packets, count


class GraphIndexTests(unittest.TestCase):
    def test_dynamic_aliases_removals_and_unreachable_cycles(self):
        shared = PineObject("Item", {"cost": 1})
        inner = PineObject("Item", {"back": None})
        inner.fields["back"] = inner
        owner = PineObject("Item", CompactFields({"items": array([shared, inner, shared])}))
        root = owner.fields["items"]
        graph, _ = validate([owner, shared])
        # Old adjacency packets contain only integer tokens, not Pine nodes.
        self.assertEqual(graph[id(root)].edges, (id(shared), id(inner), id(shared)))

        journal = ObjectMutationJournal(set(graph))
        journal.record_collection(root, "remove")
        dispatch_array("remove", root, 1)
        replacement = PineObject("Item", {"child": None})
        journal.record_fields(shared)
        shared.fields["cost"] = replacement
        result, stats = validate([owner, shared], graph, journal.touched_storages())
        self.assertNotIn(id(inner), result)
        self.assertIn(id(replacement), result)
        self.assertIs(result[id(owner)], graph[id(owner)])
        self.assertTrue(stats["indexed_graph_reused_nodes"])
        journal.rollback()
        validate([owner, shared], graph)

    def test_old_index_does_not_pin_unreachable_udt_cycles(self):
        victim = PineObject("Item", {})
        victim.fields["cycle"] = victim
        watch = ref(victim)
        roots = array([victim])
        old, _ = validate([roots])
        journal = ObjectMutationJournal(set(old))
        journal.record_collection(roots, "pop")
        dispatch_array("pop", roots)
        next_index, _ = validate([roots], old, journal.touched_storages())
        identity = id(victim)
        self.assertIn(identity, old)
        self.assertNotIn(identity, next_index)
        del victim
        gc.collect()
        # Rollback pre-image, not the index, deliberately owns the old node.
        self.assertIsNotNone(watch())
        del journal
        gc.collect()
        self.assertIsNone(watch())

    def test_shared_field_storage_invalidates_both_owners(self):
        values = {"direction": 1}
        left, right = PineObject("Item", values), PineObject("Item", values)
        graph, _ = validate([left, right])
        journal = ObjectMutationJournal(set(graph))
        journal.record_fields(left)
        child = PineObject("Item", {})
        values["direction"] = child
        result, stats = validate([left, right], graph, journal.touched_storages())
        self.assertEqual(result[id(left)].edges, (id(child),))
        self.assertEqual(result[id(right)].edges, (id(child),))
        self.assertEqual(stats["indexed_graph_reshaped_nodes"], 3)

    def test_compact_leaf_packet_decodes_dirty_storage_and_promotes_to_branch(self):
        shared = CompactFields({"x": None})
        left = PineObject("Item", shared)
        right = PineObject("Item", shared)
        cached, _ = validate([left, right], compact=True)
        self.assertIs(type(cached[id(left)]), int)
        self.assertIs(type(cached[id(right)]), int)
        journal = ObjectMutationJournal(set(cached))
        journal.record_fields(left)
        child = PineObject("Item", {"payload": 1})
        shared["x"] = child
        branch, _ = validate([left, right], cached, journal.touched_storages(), compact=True)
        self.assertEqual(branch[id(left)].edges, (id(child),))
        self.assertEqual(branch[id(right)].edges, (id(child),))
        self.assertIs(type(branch[id(child)]), int)
        journal = ObjectMutationJournal(set(branch))
        journal.record_fields(right)
        shared["x"] = None
        leaf, _ = validate([left, right], branch, journal.touched_storages(), compact=True)
        self.assertIs(type(leaf[id(left)]), int)
        self.assertIs(type(leaf[id(right)]), int)
        self.assertNotIn(id(child), leaf)

    def test_compact_primitive_leaf_uses_exact_hard_cap(self):
        numbers = PineArray("int", [1]*BUDGET)
        packed, _ = validate([numbers], compact=True)
        self.assertIs(type(packed[id(numbers)]), int)
        with self.assertRaisesRegex(PineError, "100000 cells"):
            indexed_object_graph([numbers, PineObject("Item", {"x":1})],
                                 cell_budget=BUDGET, previous=packed, pack_leaves=True)

    def test_compact_packets_are_not_available_without_explicit_index(self):
        with self.assertRaisesRegex(PineError, "requires incremental graph validation"):
            PineRuntime('//@version=6\nindicator("guard")',
                        compact_graph_leaf_packets=True)

    def test_maps_matrices_and_root_order_match_full_scanner(self):
        checker = lambda p: p.kind
        one = PineObject("Item", {"x": 1})
        two = PineObject("Item", {"y": 2})
        mapping = PineMap("string", "Item", checker)
        dispatch_map("put", mapping, "a", one)
        matrix = PineMatrix("Item", 1, 2, one, checker)
        graph, _ = validate([mapping, matrix])
        journal = ObjectMutationJournal(set(graph))
        journal.record_collection(mapping, "put")
        journal.record_collection(matrix, "set")
        dispatch_map("put", mapping, "b", two)
        dispatch_matrix("set", matrix, 0, 0, two)
        result, _ = validate([matrix, mapping], graph, journal.touched_storages())
        self.assertIs(result[id(one)], graph[id(one)])
        journal.rollback()
        validate([mapping, matrix], graph)

    def test_depth_order_is_unchanged_and_unsupported_subclass_falls_back(self):
        end = PineObject("Item", {})
        current = end
        for _ in range(33):
            current = PineObject("Item", {"link": current})
        graph, _ = validate([current, end])
        with self.assertRaisesRegex(PineError, "depth 32"):
            indexed_object_graph([end, current], cell_budget=BUDGET, previous=graph)
        with self.assertRaisesRegex(PineError, "depth 32"):
            object_ids([end, current])
        class CustomArray(PineArray):
            @property
            def values(self):
                return (end,)
        self.assertIsNone(indexed_object_graph([CustomArray("Item")], cell_budget=BUDGET))

    def test_cell_budget_with_cached_dirty_and_fresh_paths(self):
        item = PineObject("Item", {})
        a = array([item] * BUDGET)
        graph, _ = validate([a])
        a._items[0] = PineObject("Item", {"scalar": 1})
        with self.assertRaisesRegex(PineError, "100000 cells"):
            indexed_object_graph([a], cell_budget=BUDGET, previous=graph, dirty={id(a._items):a._items})
        with self.assertRaisesRegex(PineError, "100000 cells"):
            object_ids([a])

    def test_seeded_differential_edge_mutations(self):
        for seed in range(60):
            rng = Random(seed)
            nodes = [PineObject("Item", CompactFields({"value": None})) for _ in range(32)]
            roots = array(nodes)
            graph, _ = validate([roots])
            for _ in range(6):
                journal = ObjectMutationJournal(set(graph))
                for node in rng.sample(nodes, 12):
                    journal.record_fields(node)
                    node.fields["value"] = rng.choice(nodes + [None])
                graph, _ = validate([roots], graph, journal.touched_storages())

    def test_intrabar_error_rollback_confirmed_commit_copy_and_aliased_views(self):
        script = """//@version=6
indicator("indexed bank")
type Item
    float x
var array<Item> items = array.new<Item>()
var int iterations = 0
iterations += 1
items.push(Item.new(close))
if close == 9
    items.get(100)
if array.size(items) > 2
    items.shift()
plot(items.get(0).x, "first")
plot(array.size(items), "size")
plot(iterations, "iterations")
"""
        def trace(index, compact=False):
            runtime = PineRuntime(script, object_mutation_journal=True, compact_object_storage=True,
                                  incremental_graph_validation=index, compact_graph_leaf_packets=compact)
            runtime.measure_operations = True
            counts, rows = [], []
            def step(i, value, vol, close):
                rows.append(runtime.step(Bar(i*60_000, (i+1)*60_000, 10, 12, 8, value, vol),
                                         mode="realtime", confirmed=close).plots)
                op = runtime.last_operation_counts
                counts.append((op["persistent_graph_cells"], op["persistent_graph_references"],
                               op["indexed_graph_reused_nodes"]))
            step(0, 10, 2, True)
            step(1, 11, 2, False)
            with self.assertRaisesRegex(PineError, "outside size"):
                step(1, 9, 3, False)
            step(1, 12, 4, True)
            # A cloned runtime must not retain pre-clone identity packets.
            prior_runtime = runtime
            prior_ids = prior_runtime._committed_reference_ids
            runtime = deepcopy(prior_runtime)
            step(2, 10, 2, True)
            step(3, 11, 2, True)
            self.assertTrue(prior_ids.isdisjoint(runtime._committed_reference_ids))
            return counts, rows
        full, want = trace(False)
        incremental, got = trace(True)
        self.assertEqual(want, got)
        self.assertEqual([r[:2] for r in full], [r[:2] for r in incremental])
        self.assertGreater(sum(r[2] for r in incremental), 0)
        self.assertEqual(sum(r[2] for r in full), 0)
        compact, packed_got = trace(True, True)
        self.assertEqual(got, packed_got)
        self.assertEqual(incremental, compact)
