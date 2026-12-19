"""Resource rejection stays fail-closed and reports a prefix, not live RSS."""
import unittest

from pine_collections import PineArray
from pine_graph import DEFAULT_PERSISTENT_CELLS, PersistentGraphCellLimit, PineObject, object_ids
from pine_graph_index import indexed_object_graph
from runtime_probe.benchmark import example
from runtime_probe.contract import execute


class LogicalLimitReceiptTests(unittest.TestCase):
    def test_full_and_indexed_reject_at_the_same_prefix(self):
        first = PineArray("int", [0] * 50_000)
        second = PineArray("int", [None] * 50_000)
        tail = PineObject("Tail", {"not_visited": PineObject("Child", {})})
        roots = [tail, first, second]
        budget = DEFAULT_PERSISTENT_CELLS
        for mode in ("full", "indexed", "packed", "cached"):
            with self.subTest(mode=mode), self.assertRaises(PersistentGraphCellLimit) as raised:
                if mode == "full":
                    object_ids(roots, cell_budget=budget)
                else:
                    previous = indexed_object_graph([first, second], cell_budget=budget,
                                                    pack_leaves=True)[0] if mode == "cached" else None
                    indexed_object_graph(roots, cell_budget=budget, previous=previous,
                                         pack_leaves=mode != "indexed")
            self.assertEqual(raised.exception.receipt(), {
                "dimension": "logical_cells", "limit": budget,
                "visited_cells_at_rejection": budget + 1,
                "visited_references_at_rejection": 3, "complete_census": False,
            })

    def test_legacy_wire_unchanged_and_v2_reports_only_safe_bound(self):
        request = example(2, "historical", "events")
        request["inputs"] = {}
        script = '//@version=6\nindicator("Resource")\nvar a = array.new_int()\n'
        script += ''.join(f'var part{n} = array.new_int(10000, 0)\n' for n in range(10))
        script += 'if bar_index == 1\n    a.push(1)\nplot(a.size())\n'
        request["script"] = script
        v1 = execute(request)
        self.assertEqual(v1, {
            "version": 1, "ok": False, "error": {
                "phase": "execution", "update_index": 1, "type": "PineError",
                "message": "persistent object graph exceeds 100000 cells", "line": None, "column": None,
            },
        })
        v2 = execute(dict(request, version=2, feeds=[{"symbol": "EX:B", "timeframe": "2", "rows": [[0, 120_000, 1, 1, 1, 1, 1]]}]))
        receipt = v2["error"].pop("resource")
        self.assertEqual(receipt["visited_cells_at_rejection"], 100_001)
        self.assertEqual(receipt["visited_references_at_rejection"], 11)
        self.assertFalse(receipt["complete_census"])
        self.assertNotIn("rss", receipt)
        self.assertEqual(v2, dict(v1, version=2))
