"""Compact-field parity against the ordinary mapping/object graph engine."""
from copy import deepcopy
import unittest

from pine_compact_fields import CompactFields
from pine_graph import PineObject, object_ids
from pine_graph_receipt import describe_persistent_graph
from pine_runtime import Bar, PineRuntime
from pine_frontend import PineError


SCRIPT = """//@version=6
indicator("storage parity")
type Item
    float score
type Outer
    array<Item> items
var Item item = Item.new(0.0)
var Outer outer = Outer.new(array.new<Item>(2, item))
Item alias = outer.items.get(0)
Item independent = item.copy()
alias.score += close
varip int ticks = 0
ticks += 1
if close == 9
    outer.items.get(50)
plot(item.score, "root")
plot(outer.items.get(1).score, "alias")
plot(independent.score, "copy")
plot(ticks, "ticks")
"""


class CompactFieldsTests(unittest.TestCase):
    def test_storage_aliases_mutation_and_recursive_snapshots(self):
        node = PineObject("Node", CompactFields({"link": None, "slots": None}))
        child = PineObject("Node", CompactFields({"link": node, "slots": node.fields}))
        node.fields["link"] = child
        node.fields["slots"] = node.fields
        self.assertIs(node.fields._indices, child.fields._indices)
        copy = node.fields.copy()
        self.assertIs(copy["link"], child)
        self.assertIs(copy["slots"], node.fields)
        copy["link"] = None
        self.assertIs(node.fields["link"], child)
        actual = deepcopy(node)
        self.assertIs(actual.fields["slots"], actual.fields)
        self.assertIs(actual.fields["link"].fields["link"], actual)
        self.assertIs(actual.fields["link"].fields["slots"], actual.fields)

    def test_candidate_lifecycle_is_alias_preserving_with_and_without_journal(self):
        def run(compact, journal):
            vm = PineRuntime(SCRIPT, compact_object_storage=compact,
                             object_mutation_journal=journal)
            vm.measure_operations = True

            def step(i, close, volume, confirmed):
                bar = Bar(i*60_000, (i+1)*60_000, 10, 12, 8, close, volume)
                got = vm.step(bar, mode="realtime", confirmed=confirmed).plots
                return got, vm.last_operation_counts["persistent_graph_cells"]

            rows = [step(0, 10, 10, True), step(1, 10, 10, False)]
            with self.assertRaisesRegex(PineError, "outside size"):
                step(1, 9, 11, False)
            rows.append(step(1, 11, 12, False))
            # Replay checkpoints deepcopy the trusted runtime and re-derive IDs.
            vm = deepcopy(vm)
            rows.extend((step(1, 12, 13, True), step(2, 10, 10, True)))
            return rows

        ordinary = run(False, False)
        self.assertEqual(ordinary, run(True, False))
        self.assertEqual(ordinary, run(False, True))
        self.assertEqual(ordinary, run(True, True))

    def test_exact_auditing_counts_self_aliases_and_distinct_root_overlap(self):
        child = PineObject("Child", {"atom": None})
        left = PineObject("Parent", CompactFields({"child": child, "alias": child}))
        right = PineObject("Parent", CompactFields({"child": child}))
        child.fields["self"] = child
        bank = {"left": left, "left_alias": left, "right": right}
        stats = {}
        object_ids(bank.values(), stats=stats)
        receipt = describe_persistent_graph(bank, cell_budget=100_000)
        self.assertEqual(stats, {"cells": 5, "references": 3})
        self.assertEqual(receipt["counts_by_type"]["udt:Child"]["cells"], 2)
        self.assertEqual(receipt["counts_by_type"]["udt:Parent"]["cells"], 3)
        self.assertEqual(receipt["overlapping_cells"], 2)
        self.assertEqual(receipt["root_groups"][0]["bindings"], ["left", "left_alias"])
        self.assertEqual(receipt["root_groups"][0]["exclusive_cells"], 2)
        self.assertEqual(receipt["root_groups"][1]["exclusive_cells"], 1)
        self.assertEqual(receipt["edges_by_type"][-1]["occurrences"], 3)
