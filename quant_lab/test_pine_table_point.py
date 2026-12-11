"""Pine chart point and table mechanics. No broker, renderer, or network."""
import copy
import json
import unittest

from pine_drawings import PineDrawingStore
from pine_table_point import (
    PineChartPoint, PineTablePointError, PineTableStore, call_chart_point,
    dispatch_point_drawing,
)


class TableTests(unittest.TestCase):
    def setUp(self):
        self.store = PineTableStore(max_tables=3, max_cells=12, max_events=40)

    def call(self, name, *args, **kwargs):
        return self.store.call("table." + name, args, kwargs, bar_index=22)

    def new(self, position="position.top_right", **kwargs):
        return self.call("new", position, 2, 2, **kwargs)

    def test_cell_recreation_replaces_all_properties_but_setter_keeps_them(self):
        table = self.new()
        self.assertEqual(self.store.visible(), [])
        self.call("cell", table, 0, 0, "مرحبا", width=60, bgcolor="color.red")
        self.call("cell_set_text", table, 0, 0, text="Updated")
        cell = self.store.visible()[0]["cells"][0]
        self.assertEqual((cell["text"], cell["width"], cell["bgcolor"]), ("Updated", 60, "color.red"))
        self.call("cell", table, 0, 0, "Fresh")
        cell = self.store.visible()[0]["cells"][0]
        self.assertEqual((cell["text"], cell["width"], cell["bgcolor"]), ("Fresh", 0, None))

    def test_position_replacement_movement_and_two_panes(self):
        previous = self.new()
        self.call("cell", previous, 0, 0, "Old")
        newer = self.new()
        self.call("cell", newer, 0, 0, "New")
        overlay = self.new(force_overlay=True)
        self.call("cell", overlay, 0, 0, "Overlay")
        self.assertEqual([record["id"] for record in self.store.visible()], [newer.id, overlay.id])
        self.call("delete", newer)
        self.assertEqual([record["id"] for record in self.store.visible()], [overlay.id])
        self.call("set_position", previous, "position.bottom_left")
        self.assertEqual([record["id"] for record in self.store.visible()], [previous.id, overlay.id])

    def test_merge_structure_and_clear_rectangle(self):
        table = self.new()
        for x in range(2):
            for y in range(2):
                self.call("cell", table, x, y, f"{x}-{y}")
        self.call("merge_cells", table, 0, 0, 1, 0)
        with self.assertRaisesRegex(PineTablePointError, "overlaps"):
            self.call("merge_cells", table, 0, 0, 0, 1)
        self.call("clear", table, 0, 0)
        record = self.store.inspect(table)
        self.assertEqual(record["merges"], [[0, 0, 1, 0]])
        self.assertEqual([c["text"] for c in record["cells"]], ["0-1", "1-0", "1-1"])
        self.call("clear", table, 0, 0, end_column=1, end_row=1)
        self.assertEqual(self.store.visible(), [])

    def test_caps_validation_and_no_unsupported_fake_getter(self):
        table = self.new()
        with self.assertRaisesRegex(PineTablePointError, "cell budget"):
            self.call("new", "position.top_left", 3, 3)
        with self.assertRaisesRegex(PineTablePointError, "bounds"):
            self.call("cell", table, 2, 0, "invalid")
        with self.assertRaises(PineTablePointError):
            self.call("cell", table, True, 0, "invalid")
        with self.assertRaisesRegex(PineTablePointError, "populate"):
            self.call("cell_set_text", table, 0, 1, "not initialized")
        with self.assertRaisesRegex(PineTablePointError, "after its end"):
            self.call("clear", table, 1, 1, 0, 0)
        with self.assertRaisesRegex(PineTablePointError, "unsupported"):
            self.call("get_cell", table, 1, 1)
        self.assertEqual([e["action"] for e in self.store.events], ["new"])

    def test_keyword_error_precedence_and_table_state_remain_stable(self):
        table = self.new()
        self.call("cell", table, 0, 0, text="committed")
        before, events = self.store.inspect(table), self.store.events
        for args, kwargs, error in (
            ((table, 0), {}, "missing argument: row"),
            ((table, 0), {"column": 1}, "unknown or duplicate argument: column"),
            ((table, 0, 0, "text"), {"width": float("inf")}, "width must be a finite Pine number"),
            ((table, 0, 0, "text"), {"text_size": 0}, "invalid integer text_size"),
            ((table, 0, 0, "text"), {"text_size": True}, "invalid text_size"),
        ):
            with self.subTest(kwargs=kwargs):
                with self.assertRaisesRegex(PineTablePointError, error):
                    self.call("cell", *args, **kwargs)
                self.assertEqual(self.store.inspect(table), before)
                self.assertEqual(self.store.events, events)

    def test_snapshot_clone_event_json_and_stale_ids_after_rollback(self):
        first = self.new()
        self.call("cell", first, 0, 0, "Committed")
        snapshot = self.store.snapshot()
        self.call("cell_set_text", first, 0, 0, "Provisional")
        phantom = self.new(position="position.bottom_right")
        fork = self.store.clone()
        fork.call("table.cell_set_text", (first, 0, 0, "Fork"), bar_index=25)
        self.assertEqual(self.store.inspect(first)["cells"][0]["text"], "Provisional")
        self.store.restore(snapshot)
        self.assertIsNone(self.store.inspect(phantom))
        self.assertEqual(self.store.inspect(first)["cells"][0]["text"], "Committed")
        later = self.new(position="position.bottom_right")
        self.assertGreater(later.id, phantom.id)
        self.assertEqual([e["action"] for e in self.store.events], ["new", "cell", "new"])
        output = self.store.visible()
        output[0]["cells"][0]["text"] = "not through"
        self.assertEqual(self.store.visible()[0]["cells"][0]["text"], "Committed")
        json.dumps([self.store.visible(), self.store.events], allow_nan=False)


    def test_trace_wrap_and_reusable_snapshots_keep_table_placement_isolated(self):
        store = PineTableStore(max_events=33)
        first = store.call("table.new", ("position.top_left", 1, 1), bar_index=20)
        second = store.call("table.new", ("position.bottom_right", 1, 1), bar_index=20)
        store.call("table.cell", (first, 0, 0, "first"), bar_index=20)
        store.call("table.cell", (second, 0, 0, "second"), bar_index=20)
        saved = store.snapshot()
        old_events = store.events
        for i in range(300):
            store.call("table.cell_set_text", (first, 0, 0, str(i)), bar_index=20)
        self.assertEqual(
            [e["values"]["text"] for e in store.events],
            [str(i) for i in range(300 - 33, 300)],
        )
        latest = store.snapshot()
        clone = store.clone()
        store.call("table.set_position", (first, "position.bottom_right"), bar_index=20)
        store.call("table.delete", (first,), bar_index=20)
        self.assertEqual(store.visible(), [])
        self.assertEqual([r["id"] for r in clone.visible()], [first.id, second.id])
        store.restore(saved)
        self.assertEqual(store.events, old_events)
        self.assertEqual(store.inspect(first)["cells"][0]["text"], "first")
        store.restore(latest)
        self.assertEqual(store.inspect(first)["cells"][0]["text"], "299")


class PointTests(unittest.TestCase):
    def point(self, name, *args, **kwargs):
        return call_chart_point("chart.point." + name, args, kwargs, bar_index=22, bar_time=1_700_000_000_000)

    def test_factories_copy_and_field_semantics(self):
        point = self.point("now", 98)
        self.assertEqual((point.index, point.time, point.price), (22, 1_700_000_000_000, 98))
        by_index = self.point("from_index", 2, None)
        by_time = self.point("from_time", 1_700_000_000_000, 111)
        self.assertIsNone(by_index.time)
        self.assertIsNone(by_time.index)
        self.assertEqual(by_time.coordinates("xloc.bar_index"), (None, 111))
        another = self.point("new", None, 11, 45)
        clone = self.point("copy", another)
        clone.set_field("price", 205)
        self.assertEqual(another.price, 45)
        self.assertNotEqual(clone, another)
        after = copy.deepcopy([point, point])
        self.assertIs(after[0], after[1])
        self.assertIsNot(after[0], point)

    def test_points_are_copied_by_line_box_label_and_selected_by_xloc(self):
        dra = PineDrawingStore()
        a = self.point("now", 98)
        b = self.point("new", 1_700_000_060_000, 23, 110)
        line = dispatch_point_drawing(dra, "line.new", (a, b, "xloc.bar_time"), bar_index=22)
        box = dispatch_point_drawing(
            dra, "box.new", (), {"top_left": a, "bottom_right": b, "text": "Box"}, bar_index=22
        )
        label = dispatch_point_drawing(dra, "label.new", (a, "Note"), bar_index=22)
        a.index, a.price = 8, 777
        self.assertEqual(dra.call("line.get_x1", (line,), bar_index=22), 1_700_000_000_000)
        self.assertEqual(dra.call("box.get_left", (box,), bar_index=22), 22)
        self.assertEqual(dra.call("label.get_y", (label,), bar_index=22), 98)
        dispatch_point_drawing(dra, "line.set_first_point", (line, a), bar_index=22)
        self.assertEqual(dra.call("line.get_y1", (line,), bar_index=22), 777)

    def test_missing_point_coordinate_remains_na(self):
        dra = PineDrawingStore()
        only_index = PineChartPoint(index=20, price=100)
        label = dispatch_point_drawing(dra, "label.new", (only_index, "No fabricated time", "xloc.bar_time"),
                                       bar_index=22)
        self.assertIsNone(dra.call("label.get_x", (label,), bar_index=22))
        self.assertNotIn(label.id, {item["id"] for item in dra.visible()})
        actual_time = self.point("from_time", 1_700_000_060_000, 101)
        dispatch_point_drawing(dra, "label.set_point", (label, actual_time), bar_index=22,
                               xloc_of=lambda _: "xloc.bar_time")
        self.assertEqual(dra.visible()[0]["x"], 1_700_000_060_000)

    def test_point_validation_and_scalar_overload_unchanged(self):
        with self.assertRaises(PineTablePointError):
            self.point("new", True, 1, 10)
        with self.assertRaises(PineTablePointError):
            self.point("now", float("nan"))
        a = self.point("from_index", 10, 40)
        with self.assertRaises(PineTablePointError):
            a.set_field("junk", 40)
        with self.assertRaises(PineTablePointError):
            self.point("copy", "not a point")
        dra = PineDrawingStore()
        line = dispatch_point_drawing(dra, "line.new", (10, 12, 15, 17), bar_index=22)
        self.assertEqual(dra.call("line.get_y2", (line,), bar_index=22), 17)
        with self.assertRaises(PineTablePointError):
            dispatch_point_drawing(dra, "line.new", (a, 20), bar_index=22)


if __name__ == "__main__":
    unittest.main()
