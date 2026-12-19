import hashlib
import json
import unittest

from runtime_probe.android_frame_receipt_verify import audit, TIMEBASE
from runtime_probe.android_frame_timeline import summarize
from runtime_probe.test_android_frame_timeline import CAPTURE, export, row


def _pack(value):
    return json.dumps(value).encode()


class FrameAuditTest(unittest.TestCase):
    def setUp(self):
        self.export = export(row(i) for i in range(30))
        self.scope = {"capture": CAPTURE, "surface_kind": "non-surfaceview", "timebase": TIMEBASE,
                      "frames_csv_sha256": hashlib.sha256(self.export).hexdigest()}
        self.summary = summarize(self.export, CAPTURE)

    def audit(self):
        envelope = _pack(self.scope)
        return audit(self.export, envelope, _pack(self.summary), hashlib.sha256(envelope).hexdigest())

    def test_recomputes_metrics_not_a_device_attestation(self):
        result = self.audit()
        self.assertEqual(result["metrics"]["sampled_app_frames"], 30)
        self.assertIsNone(result["metrics"]["p99_app_duration_ms"])
        self.assertIsNone(result["touch_to_present_ms"])
        self.assertFalse(result["raw_trace_validated"])
        self.assertFalse(result["surface_and_clock_association_validated"])
        self.assertNotIn("package", result)
        self.assertNotIn("layer", result)

    def test_reject_wrong_independent_pin(self):
        with self.assertRaisesRegex(ValueError, "envelope SHA"):
            audit(self.export, _pack(self.scope), _pack(self.summary), "0" * 64)

    def test_reject_changed_csv(self):
        self.export += b"\n"
        with self.assertRaisesRegex(ValueError, "CSV export differs"):
            self.audit()

    def test_reject_claimed_touch_or_wrong_aggregate(self):
        self.summary["touch_to_present_ms"] = 1
        with self.assertRaisesRegex(ValueError, "receipt differs"):
            self.audit()
        self.summary["sampled_app_frames"] = 29
        with self.assertRaisesRegex(ValueError, "receipt differs"):
            self.audit()

    def test_reject_unknown_surface_and_clock(self):
        for kind in ("surfaceview", "unknown"):
            self.scope["surface_kind"] = kind
            with self.assertRaisesRegex(ValueError, "SurfaceView"):
                self.audit()
        self.scope["surface_kind"] = "non-surfaceview"
        self.scope["timebase"] = "device-wall"
        with self.assertRaisesRegex(ValueError, "Perfetto trace clock"):
            self.audit()

    def test_reject_duplicate_json_keys(self):
        envelope = _pack(self.scope)
        bad = b'{"protocol":"x",' + _pack(self.summary)[1:]
        with self.assertRaisesRegex(ValueError, "duplicate JSON key"):
            audit(self.export, envelope, bad, hashlib.sha256(envelope).hexdigest())
