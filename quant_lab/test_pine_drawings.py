"""Focused drawing lifecycle and rollback tests, without network or chart side effects."""
import copy
import json
import unittest

from pine_drawings import DRAWING_CONSTANTS, DRAWING_OPERATIONS, PineDrawingError, PineDrawingStore


class PineDrawingTests(unittest.TestCase):
    def setUp(self):
        self.store = PineDrawingStore(max_lines_count=2, max_boxes_count=2, max_labels_count=2)

    def call(self, name, *args, bar=20, **kwargs):
        return self.store.call(name, args, kwargs, bar_index=bar)

    def test_line_setters_and_projection_extrapolate(self):
        line = self.call("line.new", 10, 100, 15, 110, width=2)
        self.assertEqual(self.call("line.get_x1", line), 10)
        self.assertEqual(self.call("line.get_price", line, 20), 120)
        self.call("line.set_xy2", line, 15, 105)
        self.assertEqual(self.call("line.get_y2", line), 105)
        self.assertEqual(self.call("line.get_price", line, 5), 95)
        self.assertEqual([e["action"] for e in self.store.events], ["new", "set"])
        self.assertEqual(self.store.visible()[0]["width"], 2)

    def test_time_coordinates_and_set_xloc(self):
        line = self.call("line.new", 200, 100, 205, 110)
        self.call("line.set_xloc", line, 1_748_821_200_000, 1_748_821_260_000,
                  DRAWING_CONSTANTS["xloc.bar_time"])
        self.assertEqual(self.call("line.get_x2", line), 1_748_821_260_000)
        with self.assertRaisesRegex(PineDrawingError, "xloc.bar_index"):
            self.call("line.get_price", line, 20)
        self.assertEqual(self.store.visible()[0]["xloc"], "xloc.bar_time")
        box = self.call("box.new", 18, 110, 20, 90)
        self.call("box.set_xloc", box, 1_748_821_200_000, 1_748_821_260_000,
                  DRAWING_CONSTANTS["xloc.bar_time"])
        self.assertEqual(self.call("box.get_right", box), 1_748_821_260_000)

    def test_box_bounds_getters_text_and_copy_are_independent(self):
        box = self.call("box.new", 18, 110, 20, 90, text="دعم", border_width=0)
        duplicate = self.call("box.copy", box)
        self.call("box.set_lefttop", duplicate, 17, 112)
        self.call("box.set_text", duplicate, "مختلف")
        self.assertEqual(self.call("box.get_top", box), 110)
        self.assertEqual(self.call("box.get_left", duplicate), 17)
        self.assertEqual(self.call("box.get_bottom", duplicate), 90)
        self.assertEqual([d["text"] for d in self.store.visible()], ["دعم", "مختلف"])
        self.assertEqual(self.store.events[1]["values"]["source_id"], box.id)

    def test_labels_relative_yloc_and_style(self):
        label = self.call("label.new", 20, None, "⬆", yloc="yloc.belowbar")
        self.assertEqual(self.call("label.get_y", label), None)
        self.assertEqual(len(self.store.visible()), 1)
        self.call("label.set_text", label, text="Updated")
        self.call("label.set_yloc", label, "yloc.price")
        self.assertEqual(self.store.visible(), [])
        self.call("label.set_xy", label, 20, 141)
        self.call("label.set_style", label, "label.style_flag")
        self.assertEqual(self.call("label.get_text", label), "Updated")
        self.assertEqual(self.store.visible()[0]["style"], "label.style_flag")

    def test_na_objects_count_and_gc_is_oldest_per_kind(self):
        invisible = self.call("line.new", None, None, None, None)
        first = self.call("line.new", 18, 95, 19, 96)
        unrelated = self.call("label.new", 20, 99)
        self.assertEqual(self.store.all("line"), (invisible, first))
        self.assertEqual([d["id"] for d in self.store.visible()], [first.id, unrelated.id])
        second = self.call("line.new", 19, 97, 20, 98)
        self.assertEqual(self.store.all("line"), (first, second))
        self.assertEqual(self.store.all("label"), (unrelated,))
        self.assertEqual(self.store.events[-1]["action"], "gc")
        self.assertEqual(self.store.events[-1]["id"], invisible.id)
        self.assertEqual(self.call("line.get_x1", invisible), None)
        self.call("line.delete", invisible)
        self.assertEqual(self.store.events[-1]["action"], "gc")

    def test_copy_gc_preserves_fresh_copy_and_delete_is_idempotent(self):
        tiny = PineDrawingStore(max_boxes_count=1)
        first = tiny.call("box.new", (2, 106, 4, 102), bar_index=5)
        again = tiny.call("box.copy", (first,), bar_index=5)
        self.assertEqual(tiny.all("box"), (again,))
        tiny.call("box.delete", (first,), bar_index=5)
        tiny.call("box.delete", (again,), bar_index=5)
        tiny.call("box.delete", (again,), bar_index=5)
        self.assertEqual(tiny.all("box"), ())
        self.assertEqual([e["action"] for e in tiny.events], ["new", "copy", "gc", "delete"])

    def test_clone_and_restore_remove_provisional_operations_without_aliases(self):
        first = self.call("line.new", 10, 103, 20, 113)
        saved = self.store.snapshot()
        self.call("line.set_y2", first, 115)
        provisional = self.call("line.new", 11, 101, 20, 102)
        branch = self.store.clone()
        self.assertIs(copy.deepcopy(first), first)
        branch.call("line.set_y2", (first, 120), bar_index=20)
        self.assertEqual(self.call("line.get_y2", first), 115)
        self.store.restore(saved)
        self.assertEqual(self.call("line.get_y2", first), 113)
        self.assertEqual([e["action"] for e in self.store.events], ["new"])
        self.assertEqual(self.store.all("line"), (first,))
        fresh = self.call("line.new", 10, 101, 20, 102)
        self.assertGreater(fresh.id, provisional.id)
        self.assertEqual(self.call("line.get_x1", provisional), None)

    def test_distinct_post_clone_ids_cannot_alias(self):
        branch = self.store.clone()
        left = self.call("line.new", 1, 2, 3, 4)
        right = branch.call("line.new", (10, 20, 30, 40), bar_index=20)
        self.assertEqual(left.id, right.id)
        self.assertIsNot(left, right)
        self.assertIsNone(self.call("line.get_x1", right))
        self.assertEqual(self.call("line.get_x1", left), 1)

    def test_returned_diagnostics_have_no_write_through(self):
        self.call("box.new", 18, 110, 20, 90, text="immutable")
        events = self.store.events
        drawings = self.store.visible()
        events[0]["values"]["text"] = "mutated"
        drawings[0]["text"] = "mutated"
        self.assertEqual(self.store.events[0]["values"]["text"], "immutable")
        self.assertEqual(self.store.visible()[0]["text"], "immutable")
        json.dumps([self.store.visible(), self.store.events], allow_nan=False)

    def test_validation_missing_duplicate_types_price_distance_and_caps(self):
        with self.assertRaises(PineDrawingError):
            self.call("line.new", 1, 100, 3)
        with self.assertRaises(PineDrawingError):
            self.call("line.new", 1, 100, 3, 111, x1=3)
        with self.assertRaises(PineDrawingError):
            self.call("line.new", True, 100, 3, 111)
        with self.assertRaises(PineDrawingError):
            self.call("line.new", 1, float("nan"), 3, 111)
        with self.assertRaises(PineDrawingError):
            self.call("line.new", 1, 100, 521, 111)
        with self.assertRaises(PineDrawingError):
            self.call("line.new", 1, 100, 3, 111, style="label.style_flag")
        with self.assertRaises(PineDrawingError):
            PineDrawingStore(max_lines_count=501)
        with self.assertRaises(PineDrawingError):
            self.call("label.new", 20, 100, "x", color="arbitrary")
        self.assertEqual(self.store.events, [])

    def test_line_created_at_a_past_bar_can_change_style(self):
        line = self.call("line.new", 1, 100, 3, 111)
        self.call("line.set_color", line, "#ff7700", bar=12000)
        self.assertEqual(self.store.visible()[0]["color"], "#ff7700")
        with self.assertRaisesRegex(PineDrawingError, "permitted drawing bar range"):
            self.call("line.set_x1", line, 10, bar=12000)

    def test_other_store_reference_wrong_types_and_unsupported_operation(self):
        line = self.call("line.new", 10, 103, 20, 113)
        foreign = PineDrawingStore()
        with self.assertRaisesRegex(PineDrawingError, "expected line"):
            foreign.call("line.delete", (line,), bar_index=20)
        with self.assertRaisesRegex(PineDrawingError, "expected box"):
            self.call("box.delete", line)
        with self.assertRaisesRegex(PineDrawingError, "different drawing store"):
            self.store.restore(foreign.snapshot())
        with self.assertRaisesRegex(PineDrawingError, "unsupported"):
            self.call("polyline.new", 1, 2)
        self.assertIn("label.set_text", DRAWING_OPERATIONS)

    def test_degenerate_and_event_ring(self):
        tiny = PineDrawingStore(max_events=2)
        same = tiny.call("line.new", (2, 100, 2, 100), bar_index=20)
        self.assertEqual(tiny.visible(), [])
        self.assertEqual(tiny.all("line"), (same,))
        self.assertIsNone(tiny.call("line.get_price", (same, 2), bar_index=20))
        tiny.call("line.set_y2", (same, 101), bar_index=20)
        tiny.call("line.set_width", (same, 3), bar_index=20)
        self.assertEqual([e["action"] for e in tiny.events], ["set", "set"])
        self.assertEqual(len(tiny.visible()), 1)


    def test_persistent_trace_is_exact_across_wrap_branch_and_restore(self):
        for limit in (1, 32, 33, 257):
            with self.subTest(limit=limit):
                store = PineDrawingStore(max_lines_count=2, max_events=limit)
                first = store.call("line.new", (1, 2, 3, 4), bar_index=20)
                last = store.call("line.new", (4, 3, 2, 1), bar_index=20)
                for i in range(300):
                    store.call("line.set_y1", (first, i), bar_index=20)
                initial_events = store.events
                saved = store.snapshot()
                fork = store.clone()
                for i in range(300, 1300):
                    store.call("line.set_y1", (first, i), bar_index=20)
                self.assertEqual(
                    [e["values"]["y1"] for e in store.events],
                    list(range(1300 - limit, 1300)),
                )
                alternate = store.snapshot()
                fresh = store.call("line.new", (5, 6, 7, 8), bar_index=20)
                self.assertEqual(store.all("line"), (last, fresh))
                self.assertEqual(store.events[-1]["action"], "gc")
                store.restore(saved)
                self.assertEqual(store.events, initial_events)
                self.assertEqual(store.all("line"), (first, last))
                store.call("line.delete", (last,), bar_index=20)
                self.assertEqual(fork.events, initial_events)
                self.assertEqual(fork.all("line"), (first, last))
                store.restore(alternate)
                again = store.call("line.new", (5, 6, 7, 8), bar_index=20)
                self.assertGreater(again.id, fresh.id)
                self.assertEqual(store.all("line"), (last, again))


if __name__ == "__main__":
    unittest.main()


class CompactTraceTests(unittest.TestCase):
    def test_shape_reuse_preserves_exact_order_types_limits_and_copy_on_restore(self):
        from pine_drawings import _BoundedEventTrace
        trace = _BoundedEventTrace(65)
        expected = []
        for n in range(220):
            row = dict(action="set" if n % 2 else "new", kind="line", id=7, bar_index=n,
                       values={"color": None, "width": n} if n % 2 else {"width": n})
            trace.append(row)
            expected.append(row)
            if n == 93:
                saved = trace.state
                saved_records = trace.records()
        got = trace.records()
        self.assertEqual(got, expected[-65:])
        self.assertEqual([tuple(row["values"]) for row in got],
                         [tuple(row["values"]) for row in expected[-65:]])
        got[0]["values"]["width"] = "mutated consumer result"
        self.assertEqual(trace.records(), expected[-65:])
        trace.state = saved
        self.assertEqual(trace.records(), saved_records)
        self.assertEqual(saved_records, expected[:94][-65:])
