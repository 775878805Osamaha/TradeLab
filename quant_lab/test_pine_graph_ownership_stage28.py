"""Prove the forensic census is not a quota weakening or data disclosure."""
import json
import unittest

from pine_collections import PineArray
from pine_graph import PineObject
from pine_graph_ownership import audit_reachable_cells


class GraphOwnershipTests(unittest.TestCase):
    def test_root_aliases_cycle_and_private_scalars(self):
        shared = PineObject("Shared", {"secret": "not-a-receipt-value"})
        hidden = PineObject("Dead", {"secret": "unreachable-data"})
        left = PineObject("Top", {"a": shared, "b": shared})
        right = PineObject("Top", {"related": shared})
        shared.fields["cycle"] = right
        g = audit_reachable_cells({"left": left, "left_alias": left, "right": right}, cell_budget=100000)
        self.assertEqual((g["cells"], g["references"]), (5, 3))
        self.assertEqual(g["by_kind_and_slot_role"]["udt:Shared"]["scalar_or_empty_slots"], 1)
        self.assertEqual(g["by_kind_and_slot_role"]["udt:Top"]["reference_slots"], 3)
        self.assertEqual(g["overlapping_root_cells"], 3)
        self.assertEqual(g["by_inbound_multiplicity"]["multiple_inbound"]["references"], 3)
        self.assertEqual(g["by_minimum_root_hops"], {0: {"cells": 3, "references": 2},
                                                       1: {"cells": 2, "references": 1}})
        text = json.dumps(g)
        for v in (str(id(left)), str(id(shared)), str(id(hidden)), hidden.kind, "unreachable-data", "not-a-receipt-value"):
            self.assertNotIn(v, text)

    def test_repeated_primitive_empty_cells_are_not_allocations_or_erasable(self):
        holder = PineArray("float", [None] * 31)
        g = audit_reachable_cells({"slots": holder, "also": holder}, cell_budget=100000)
        self.assertEqual((g["cells"], g["references"]), (31, 1))
        self.assertEqual(g["by_kind_and_slot_role"]["array:float"]["scalar_or_empty_slots"], 31)
        self.assertEqual(g["by_kind_and_slot_role"]["array:float"]["reference_slots"], 0)
        self.assertEqual(g["root_groups"][0]["exclusive_cells"], 31)
        self.assertEqual(g["overlapping_root_cells"], 0)
        self.assertEqual(g["unreachable_charged_cells"], 0)
