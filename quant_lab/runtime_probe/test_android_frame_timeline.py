import csv
import io
import sqlite3
import unittest

from runtime_probe.android_frame_timeline import COLUMNS, capture_settings, query, summarize
from runtime_probe.test_android_gesture_frames import SETTINGS, TARGET


CAPTURE = {
    "settings": SETTINGS, "package": TARGET, "layer": "chart/layer#1",
    "start_ns": 1_000_000_000, "end_ns": 3_030_000_000, "trace_sha256": "f" * 64,
}


def export(rows):
    stream = io.StringIO()
    writer = csv.writer(stream)
    writer.writerow(COLUMNS)
    writer.writerows(rows)
    return stream.getvalue().encode()


def row(i, **updates):
    values = dict(zip(COLUMNS, [CAPTURE["start_ns"] + i * 20_000_000, 10_000_000,
                                i + 1, i + 1, "None", "On-time Present",
                                TARGET, CAPTURE["layer"], 1,
                                CAPTURE["start_ns"] + i * 20_000_000 + 19_000_000, 0]))
    values.update(updates)
    return [values[k] for k in COLUMNS]


class AndroidFrameTimelineTest(unittest.TestCase):
    def test_late_dropped_jank_and_tail_remain_separate(self):
        rows = [row(i) for i in range(101)]
        rows[0] = row(0, compositor_present_ns=1_039_000_000)
        rows[1] = row(1, display=1)  # two app surfaces updates share the single display frame token
        rows[2] = row(2, display=0, present="Dropped Frame", jank="Dropped Frame")
        rows[3] = row(3, dur=18_000_000, present="Late Present", jank="App Deadline Missed")
        rows[-1] = row(100, dur=35_000_000, compositor_present_ns=3_039_000_000)
        stats = summarize(export(rows), CAPTURE)
        self.assertEqual(stats["sampled_app_frames"], 100)
        self.assertEqual(stats["unique_display_tokens"], 98)
        self.assertEqual(stats["crossing_end_excluded"], 1)
        self.assertEqual(stats["dropped_surface_frames"], 1)
        self.assertEqual(stats["late_surface_frames"], 1)
        self.assertEqual(stats["janky_app_frames"], 2)
        self.assertEqual(stats["p99_app_duration_ms"], 10)
        self.assertEqual(stats["app_duration_over_budget"], 1)
        self.assertIsNone(stats["touch_to_present_ms"])
        self.assertIsNone(stats["ui_raster_load"])

    def test_p99_is_not_reported_for_short_trace(self):
        stats = summarize(export(row(i) for i in range(90)), CAPTURE)
        self.assertEqual(stats["p95_app_duration_ms"], 10)
        self.assertIsNone(stats["p99_app_duration_ms"])

    def test_refuse_missing_attribution_or_unordered_duplicate_or_unclassified(self):
        for bad in (row(1, app=1), row(1, layer="another"),
                    row(1, present="Unspecified Present"), row(1, display=0), row(1, loss_rows=2),
                    row(1, compositor_matches=0), row(1, compositor_matches=2),
                    row(1, compositor_present_ns=1_021_000_000),
                    row(1, display=1)):
            with self.subTest(row=bad), self.assertRaises(ValueError):
                summarize(export([row(0), bad]), CAPTURE)
        with self.assertRaises(ValueError):
            summarize(export([]), CAPTURE)

    def test_query_exact_surface_clock_bounds_and_escaping_in_sqlite(self):
        conn = sqlite3.connect(":memory:")
        conn.executescript("""
        CREATE TABLE process (upid INT, name TEXT);
        CREATE TABLE stats (name TEXT, severity TEXT, value INT);
        CREATE TABLE actual_frame_timeline_slice (
          ts INT, dur INT, surface_frame_token INT, display_frame_token INT,
          jank_type TEXT, present_type TEXT, upid INT, layer_name TEXT
        );
        """)
        layer = "chart'layer"
        conn.execute("INSERT INTO process VALUES (?, ?)", (6, TARGET))
        for stamp, value in [(999_999_999, layer), (1_000_000_001, layer),
                             (1_000_000_002, "other"), (3_030_000_000, layer)]:
            conn.execute("INSERT INTO actual_frame_timeline_slice VALUES (?, ?, ?, ?, ?, ?, ?, ?)",
                         (stamp, 3, 7, 8, "None", "On-time Present", 6, value))
        conn.execute("INSERT INTO process VALUES (7, '/system/bin/surfaceflinger')")
        conn.execute("INSERT INTO actual_frame_timeline_slice VALUES (?, ?, ?, ?, ?, ?, ?, ?)",
                     (1_000_000_005, 9, 0, 8, "None", "On-time Present", 7, None))
        rows = conn.execute(query({**CAPTURE, "layer": layer})).fetchall()
        self.assertEqual(rows, [(1_000_000_001, 3, 7, 8, "None", "On-time Present", TARGET, layer, 1, 1_000_000_014, 0)])
        conn.execute("UPDATE actual_frame_timeline_slice SET surface_frame_token=NULL WHERE upid=7")
        self.assertEqual(conn.execute(query({**CAPTURE, "layer": layer})).fetchall(), rows)
        conn.execute("INSERT INTO stats VALUES ('traced_buf_chunks_overwritten', 'info', 2)")
        lossy = conn.execute(query({**CAPTURE, "layer": layer})).fetchone()
        self.assertEqual(lossy[-1], 1)

    def test_app_finishing_inside_window_does_not_imply_compositor_presentation_inside_it(self):
        tail = row(100, compositor_present_ns=3_030_000_000)
        stats = summarize(export([row(0), row(1), tail]), CAPTURE)
        self.assertEqual(stats["sampled_app_frames"], 3)
        self.assertEqual(stats["unique_display_tokens"], 2)
        self.assertEqual(stats["display_presentations_crossing_end_excluded"], 1)
        self.assertEqual(stats["median_presentation_interval_ms"], 20)
        self.assertIsNone(stats["p95_presentation_interval_ms"])

    def test_capture_requires_pinned_exact_settings_and_clock_nanos(self):
        for changed in ({"trace_sha256": "none"}, {"end_ns": -1}, {"start_ns": True},
                        {"layer": ""}, {"extra": "unknown"}):
            with self.subTest(case=changed), self.assertRaises(ValueError):
                capture_settings({**CAPTURE, **changed})


if __name__ == "__main__":
    unittest.main()
