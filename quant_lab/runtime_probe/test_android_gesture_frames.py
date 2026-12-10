import dataclasses
from pathlib import Path
import subprocess
import unittest
from unittest.mock import patch

from runtime_probe.android_gesture_frames import (
    Frame, METHOD, compare_receipts, gesture_receipt, parse_profiles, snapshot,
)


SETTINGS = {
    "protocol": METHOD, "gesture": "pinch_zoom", "gesture_plan_sha256": "a" * 64,
    "market_fixture_sha256": "b" * 64, "workload_sha256": "c" * 64,
    "device_build_fingerprint": "Android/emulator-reference", "viewport_px": [800, 450],
    "refresh_millihz": 60_000, "animation_profile": "1x", "thermal_profile": "warm",
    "input_method": "fixed touch fixture", "orientation": "landscape", "theme": "dark",
    "surface_role": "main-chart",
}
TARGET = "com.example.tradelab"
WINDOW = f"{TARGET}/Panel"


def profile(rows, window=WINDOW, *, header="Flags,IntendedVsync,Vsync,FrameCompleted,"):
    body = [header] + [
        f"{frame.flags},{frame.intended},{frame.intended},{frame.complete}," for frame in rows
    ]
    return (f"Window: {window}\n---PROFILEDATA---\n" + "\n".join(body) +
            "\n---PROFILEDATA---\n").encode()


def trial(offset=0):
    rows = [Frame(0, 1_000_000_000 + offset + i * 20_000_000,
                  1_010_000_000 + offset + i * 20_000_000) for i in range(27)]
    rows[9] = dataclasses.replace(rows[9], flags=1)
    rows[-1] = dataclasses.replace(rows[-1], complete=rows[-1].intended + 30_000_000)
    return rows


class AndroidGestureFrameTest(unittest.TestCase):
    def test_bounded_analytics_excludes_flags_and_does_not_invent_p99(self):
        rows = trial()
        before, after = profile(rows[:3]), profile(rows[1:])
        report = gesture_receipt(before, after, SETTINGS, package=TARGET)
        self.assertEqual(report["frame_count"], 23)
        self.assertEqual(report["flagged_frames_excluded"], 1)
        self.assertEqual(report["common_before_after_frames"], 2)
        self.assertEqual(report["median_pipeline_ms"], 10.0)
        self.assertEqual(report["p95_pipeline_ms"], 10.0)
        self.assertIsNone(report["p99_pipeline_ms"])
        self.assertEqual(report["over_one_refresh_budget_frames"], 1)

    def test_nonoverlapping_reset_or_tampered_overlap_cannot_measure(self):
        rows = trial()
        for after in (profile(rows[3:]), profile([dataclasses.replace(rows[2], flags=1), *rows[3:]])):
            with self.subTest(after=after), self.assertRaisesRegex(ValueError, "history reset"):
                gesture_receipt(profile(rows[:3]), after, SETTINGS, package=TARGET)

    def test_requires_native_window_choice_when_ambiguous(self):
        rows = trial()
        extra = "com.example.tradelab/Dialog"
        before = profile(rows[:3]) + profile(rows[:3], extra)
        after = profile(rows[1:]) + profile(rows[1:], extra)
        with self.assertRaisesRegex(ValueError, "exactly one"):
            gesture_receipt(before, after, SETTINGS, package=TARGET)
        self.assertEqual(gesture_receipt(before, after, SETTINGS, package=TARGET, window=WINDOW)["window"], WINDOW)

    def test_header_or_timestamps_change_fail_closed(self):
        rows = trial()
        for bad in (profile(rows[1:], header="Flags,IntendedVsync,Unknown,FrameCompleted,"),
                    profile([rows[2], rows[2], *rows[3:]])):
            with self.assertRaises(ValueError):
                gesture_receipt(profile(rows[:3]), bad, SETTINGS, package=TARGET)
        with self.assertRaises(ValueError):
            parse_profiles(profile([Frame(0, 42, (1 << 63) - 1)]).decode())

    def test_fewer_than_twenty_normal_frames_is_not_a_sample(self):
        rows = trial()
        with self.assertRaisesRegex(ValueError, "normal new frames"):
            gesture_receipt(profile(rows[:3]), profile(rows[:5]), SETTINGS, package=TARGET)

    def test_comparison_excludes_unlike_conditions_and_replayed_captures(self):
        rows_a, rows_b = trial(), trial(1_000)
        reference = gesture_receipt(profile(rows_a[:3]), profile(rows_a), SETTINGS, package=TARGET)
        candidate = gesture_receipt(profile(rows_b[:3]), profile(rows_b), SETTINGS, package="com.example.reference")
        self.assertEqual(compare_receipts(reference, candidate)["median_pipeline_delta_ms"], 0)
        with self.assertRaisesRegex(ValueError, "reuse"):
            compare_receipts(reference, reference)
        for key, other in (("refresh_millihz", 120_000), ("theme", "light"), ("viewport_px", [810, 450]),
                           ("gesture_plan_sha256", "e" * 64), ("workload_sha256", "d" * 64)):
            with self.subTest(key=key), self.assertRaisesRegex(ValueError, "unlike captures"):
                compare_receipts(reference, {**candidate, "settings": {**SETTINGS, key: other}})

    def test_snapshot_only_uses_authorized_read_commands(self):
        sample = profile(trial())
        adb = Path("adb")
        def command(argv, **kwargs):
            self.assertEqual(argv[:3], ["adb", "-s", "unit-01"])
            self.assertEqual(kwargs["timeout"], 25)
            output = {
                ("get-state",): b"device\n",
                ("shell", "getprop", "ro.build.fingerprint"): SETTINGS["device_build_fingerprint"].encode(),
                ("shell", "dumpsys", "-t", "12", "gfxinfo", TARGET, "framestats"): sample,
            }[tuple(argv[3:])]
            return subprocess.CompletedProcess(argv, 0, output, b"")
        with patch("runtime_probe.android_gesture_frames.subprocess.run", side_effect=command) as adb_mock:
            self.assertEqual(snapshot(adb, "unit-01", TARGET, SETTINGS["device_build_fingerprint"]), sample)
            self.assertEqual(adb_mock.call_count, 3)
        with patch("runtime_probe.android_gesture_frames.subprocess.run") as adb_mock:
            with self.assertRaises(ValueError):
                snapshot(adb, "unit-01", "com.bad;touch", SETTINGS["device_build_fingerprint"])
            adb_mock.assert_not_called()
