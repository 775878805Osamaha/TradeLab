from copy import deepcopy
from random import Random
from unittest import TestCase

from pine_compact_fields import CompactFields
from pine_graph import PineObject, object_ids
from pine_object_journal import ObjectMutationJournal
from test_pine_graph_walk_stage7 import reference_ids


class CompactScalarSlots(TestCase):
    def test_differential_cyclic_graph_keeps_exact_live_charges_and_nodes(self):
        rng = Random(20)
        for _ in range(20):
            nodes = [
                PineObject("T", CompactFields({"a": i, "b": None, "c": "x", "next": None},
                                            scalar_names=("a", "b", "c")))
                for i in range(12)]
            for node in nodes:
                node.fields["next"] = rng.choice(nodes)
            stats = {}
            refs = object_ids(nodes, stats=stats)
            self.assertEqual(refs, reference_ids(nodes))
            self.assertEqual((stats["cells"], stats["references"]), (48, 12))
            sample = deepcopy(nodes)
            self.assertEqual(len(object_ids(sample)), 12)

    def test_scalar_slot_promotes_conservatively_and_survives_rollback(self):
        owner = PineObject("T", CompactFields({"a": 1, "edge": None},
                                            scalar_names=("a",)))
        child = PineObject("T", {"back": owner})
        self.assertIsNotNone(owner.fields._graph_hint)
        journal = ObjectMutationJournal({id(owner)})
        journal.record_fields(owner)
        owner.fields["a"] = child
        self.assertIsNone(owner.fields._graph_hint)
        stats = {}
        self.assertEqual(len(object_ids([owner], stats=stats)), 2)
        self.assertEqual(stats["cells"], 3)
        journal.rollback()
        self.assertIsNone(owner.fields._graph_hint)
        self.assertEqual(len(object_ids([owner], stats=stats)), 1)
        self.assertEqual(stats["cells"], 2)

    def test_nonatomic_construction_cannot_hide_references(self):
        leaf = PineObject("T", {})
        root = PineObject("T", CompactFields({"a": leaf}, scalar_names=("a",)))
        self.assertIsNone(root.fields._graph_hint)
        self.assertEqual(len(object_ids([root])), 2)
