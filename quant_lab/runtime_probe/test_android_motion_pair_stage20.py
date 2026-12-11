from copy import deepcopy
from unittest import TestCase

from runtime_probe.android_frame_timeline import PROTOCOL
from runtime_probe.android_gesture_frames import METHOD
from runtime_probe.android_motion_pair_stage20 import compare


def receipt(package, pin, count=200):
    return {
        "protocol": PROTOCOL, "package": package, "trace_sha256": pin*64,
        "frames_csv_sha256": "a"*64, "window_duration_ms": 1000,
        "sampled_app_frames": count, "charted_presentations_per_window_second": 60,
        "median_app_duration_ms": 5, "p95_app_duration_ms": 8 if count >= 20 else None,
        "p99_app_duration_ms": 16 if count >= 100 else None,
        "late_surface_frames": 2, "dropped_surface_frames": 1,
        "janky_app_frames": 3, "app_duration_over_budget": 2,
        "device_and_workload": {
            "protocol": METHOD, "gesture": "pinch_zoom", "gesture_plan_sha256": "9"*64,
            "market_fixture_sha256": "7"*64, "workload_sha256": "3"*64,
            "device_build_fingerprint": "build", "viewport_px": [640, 720],
            "refresh_millihz": 120000, "animation_profile": "default",
            "thermal_profile": "cool", "input_method": "device measurement",
            "orientation": "portrait", "theme": "dark", "surface_role": "chart",
        },
    }


class MotionPairTest(TestCase):
    def test_rate_normalizes_distinct_frame_totals(self):
        a = receipt("com.native.chart", "1")
        b = receipt("com.experiment.chart", "2", 100)
        x = compare(a, b)
        self.assertEqual(x["metrics"]["dropped_surface_frames_percent"]["candidate_minus_reference"], .5)
        self.assertEqual(x["estimated_one_frame_budget_ms"], 25/3)
        self.assertIsNone(x["touch_to_present"])

    def test_rejects_mismatch_or_identical_telemetry(self):
        a = receipt("com.native.chart", "1")
        b = receipt("com.experiment.chart", "2")
        for field, value in (("market_fixture_sha256", "8"*64),
                             ("gesture_plan_sha256", "6"*64), ("refresh_millihz", 60000),
                             ("viewport_px", [600, 720])):
            c = deepcopy(b)
            c["device_and_workload"][field] = value
            with self.subTest(field=field), self.assertRaisesRegex(ValueError, field):
                compare(a, c)
        with self.assertRaisesRegex(ValueError, "independent"):
            compare(a, dict(b, trace_sha256=a["trace_sha256"]))
        with self.assertRaisesRegex(ValueError, "same duration"):
            compare(a, dict(b, window_duration_ms=1001))

    def test_does_not_fabricate_p99_on_small_sample(self):
        a = receipt("com.native.chart", "1", 70)
        b = receipt("com.experiment.chart", "2")
        result = compare(a, b)
        self.assertIsNone(result["metrics"]["p99_app_duration_ms"]["candidate_minus_reference"])
        with self.assertRaisesRegex(ValueError, "floor"):
            compare(dict(a, p99_app_duration_ms=6), b)
