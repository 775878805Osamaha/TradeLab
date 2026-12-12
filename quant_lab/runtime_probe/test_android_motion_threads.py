import csv
import io
import sqlite3
import unittest

from runtime_probe.android_frame_timeline import capture_settings
from runtime_probe.android_motion_threads import COLUMNS, query, summarize
from runtime_probe.test_android_frame_timeline import CAPTURE

CONTRACT = {
    "frame_capture": capture_settings(CAPTURE),
    "roles": {"ui": {"tid": 864, "name": "1.ui"},
              "raster": {"tid": 869, "name": "1.raster"}}
}


def export(conn, spec=CONTRACT):
    rows = conn.execute(query(spec))
    stream = io.StringIO()
    writer = csv.writer(stream)
    writer.writerow(COLUMNS)
    writer.writerows(rows)
    return stream.getvalue().encode()


class ThreadMotionTest(unittest.TestCase):
    def setUp(self):
        self.db = sqlite3.connect(":memory:")
        self.addCleanup(self.db.close)
        self.db.executescript("""
        CREATE TABLE process (upid INT, name TEXT);
        CREATE TABLE thread (upid INT, utid INT, tid INT, name TEXT);
        CREATE TABLE sched (utid INT, ts INT, dur INT, cpu INT);
        CREATE TABLE stats (name TEXT, severity TEXT, value INT);
        """)
        self.db.execute("INSERT INTO process VALUES(12,?)", (CAPTURE["package"],))
        self.db.executemany("INSERT INTO thread VALUES (?,?,?,?)",
                            [(12, 4, 864, "1.ui"), (12, 5, 869, "1.raster"),
                             (12, 6, 872, "worker")])

    def test_sql_clips_exact_window_and_excludes_unrelated_work(self):
        self.db.executemany("INSERT INTO sched VALUES (?,?,?,?)", [
            (4, 999_000_000, 3_000_000, 0), (4, 3_029_000_000, 2_000_000, 1),
            (5, 1_500_000_000, 3_000_000, 2), (6, 1_200_000_000, 100_000_000, 3),
            (5, 3_030_000_000, 5_000_000, 0), (4, 850_000_000, 1_000_000, 0)])
        receipt = summarize(export(self.db), CONTRACT)
        self.assertEqual(receipt["threads"]["ui"]["scheduled_cpu_ms"], 3)
        self.assertEqual(receipt["threads"]["ui"]["distinct_cpus"], 2)
        self.assertEqual(receipt["threads"]["raster"]["scheduled_cpu_ms"], 3)
        self.assertIsNone(receipt["touch_to_present_ms"])
        self.db.execute("INSERT INTO stats VALUES ('ftrace_cpu_overrun_end','info',2)")
        with self.assertRaisesRegex(ValueError, "lossy"):
            summarize(export(self.db), CONTRACT)

    def test_unavailable_class_does_not_become_zero(self):
        self.db.execute("INSERT INTO sched VALUES (4,1030000000,100,0)")
        result = summarize(export(self.db), CONTRACT)
        self.assertIsNone(result["threads"]["raster"]["scheduled_cpu_ms"])
        self.db.execute("INSERT INTO sched VALUES (5,1300000000,-1,0)")
        with self.assertRaisesRegex(ValueError, "duration"):
            summarize(export(self.db), CONTRACT)

    def test_reused_tid_and_overlaps_fail_closed(self):
        self.db.executemany("INSERT INTO sched VALUES (?,?,?,?)", [
            (4, 1_200_000_000, 2_000_000, 0), (4, 1_201_000_000, 4_000_000, 1)])
        with self.assertRaisesRegex(ValueError, "overlapping"):
            summarize(export(self.db), CONTRACT)
        self.db.execute("DELETE FROM sched")
        self.db.execute("INSERT INTO thread VALUES (12,42,864,'1.ui')")
        with self.assertRaisesRegex(ValueError, "reused"):
            summarize(export(self.db), CONTRACT)


if __name__ == "__main__":
    unittest.main()
