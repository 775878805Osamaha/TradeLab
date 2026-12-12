from copy import deepcopy
from decimal import Decimal
import unittest

from ict_drawing_receipt_parity import compare_drawings
from pine_drawings import PineDrawingStore


class DrawingReceiptTests(unittest.TestCase):
    def setUp(self):
        s = PineDrawingStore(max_lines_count=2)
        original = s.call("line.new", (0, 2.5, 1, 3.0), bar_index=0)
        clone = s.call("line.copy", (original,), bar_index=1)
        s.call("line.set_y2", (clone, 2.75), bar_index=1)
        s.call("line.new", (1, 1.0, 2, 2.5), bar_index=2)
        s.call("line.delete", (clone,), bar_index=2)
        self.actual = {"truncated": False, "events": s.events}
        self.pinned = deepcopy(self.actual)
        for row in self.pinned["events"]:
            for obj, key in ((row, "id"), (row["values"], "source_id")):
                if key in obj:
                    obj[key] = f"native_{obj[key]}"
        self.pinned["events"][2]["values"]["y2"] = Decimal("2.7500")

    def compare(self, reference):
        return compare_drawings(reference, self.actual, opened_times=(0, 300_000, 600_000))

    def test_copy_gc_and_deletion_stable_across_ids(self):
        outcome = self.compare(self.pinned)
        self.assertEqual(outcome["different_bars"], 0)
        self.assertEqual(outcome["candidate_mutations"], 6)

    def test_reports_first_modified_coordinate(self):
        self.pinned["events"][2]["values"]["y2"] = Decimal("2.751")
        outcome = self.compare(self.pinned)
        self.assertEqual(outcome["first_difference"][:2], (300_000, 1))
        self.assertEqual(outcome["different_bars"], 1)

    def test_no_truncated_or_late_start(self):
        self.pinned["truncated"] = True
        with self.assertRaisesRegex(ValueError, "complete coverage"):
            self.compare(self.pinned)
        self.pinned["truncated"] = False
        self.pinned["events"].pop(0)
        with self.assertRaisesRegex(ValueError, "copy source"):
            self.compare(self.pinned)
