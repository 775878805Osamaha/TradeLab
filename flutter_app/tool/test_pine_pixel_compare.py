from copy import deepcopy
import json
from pathlib import Path
import tempfile
import unittest

from PIL import Image

from pine_pixel_compare import compare, pixels, sha


class PixelComparatorTest(unittest.TestCase):
    def setUp(self):
        td = tempfile.TemporaryDirectory()
        self.addCleanup(td.cleanup)
        self.root = Path(td.name)
        self.manifest = self.root / "captures.json"
        calibration = dict(symbol="TEST:PAIR", timeframe="1", theme="light",
                           timezone="Etc/UTC", price_min=1, price_max=100,
                           price_scale="linear", start_utc="2026-01-01T00:00Z",
                           end_utc="2026-01-01T00:02Z", pane_width=2, pane_height=2,
                           device_pixel_ratio=1, data_sha256="a" * 64,
                           configuration_sha256="b" * 64)
        a = Image.new("RGBA", (4, 4), (255, 255, 255, 255))
        b = a.copy()
        b.putpixel((1, 2), (10, 255, 255, 255))
        self.spec = {}
        for name, image in (("reference", a), ("candidate", b)):
            p = self.root / f"{name}.png"
            image.save(p)
            self.spec[name] = dict(origin="TradeLab", file=p.name,
                                   sha256=sha(p.read_bytes()), crop=[1, 1, 3, 3],
                                   calibration=deepcopy(calibration))

    def capture(self, tol=0, geometry_tol=None):
        self.manifest.write_text(json.dumps(self.spec))
        return compare(self.manifest, channel_tolerance=tol, geometry_tolerance=geometry_tol)

    def test_exact_diff_crop_and_mask(self):
        result, mask = self.capture()
        self.assertEqual(result["scope"], "local_regression")
        self.assertFalse(result["parity_certified"])
        self.assertEqual(result["total_pixels"], 4)
        self.assertEqual(result["changed_pixels"], 1)
        self.assertEqual(result["max_rgba_channel_delta"], 245)
        self.assertEqual(result["mae_per_rgba_channel"], 245 / 16)
        self.assertEqual(result["difference_bounds"], [0, 1, 1, 2])
        self.assertEqual(list(pixels(mask)), [0, 0, 255, 0])

    def test_tolerance_is_explicit_without_hiding_changed_pixels(self):
        result, _ = self.capture(245)
        self.assertEqual(result["changed_pixels"], 1)
        self.assertEqual(result["changed_pixels_outside_tolerance"], 0)
        self.assertIsNone(result["difference_bounds"])

    def test_rejects_alignment_dimensions_and_sha_mismatch(self):
        original = deepcopy(self.spec)
        self.spec["candidate"]["calibration"]["theme"] = "dark"
        with self.assertRaisesRegex(ValueError, "calibrations"):
            self.capture()
        self.spec = deepcopy(original)
        self.spec["candidate"]["crop"][2] -= 1
        with self.assertRaisesRegex(ValueError, "sizes differ"):
            self.capture()
        self.spec = deepcopy(original)
        self.spec["candidate"]["sha256"] = "0" * 64
        with self.assertRaisesRegex(ValueError, "fingerprint"):
            self.capture()

    def test_does_not_infer_native_parity_even_for_claimed_native_origin(self):
        self.spec["reference"]["origin"] = "TradingView"
        out, _ = self.capture()
        self.assertEqual(out["scope"], "declared_native_capture")
        self.assertFalse(out["parity_certified"])


    def test_geometry_deltas_and_missing_entries_are_explicit(self):
        self.spec["reference"]["anchors"] = {
            "wick": {"kind": "wick", "x": 0.25, "y": 0.5}}
        self.spec["candidate"]["anchors"] = {
            "wick": {"kind": "wick", "x": 0.75, "y": 0.5}}
        result, _ = self.capture(geometry_tol=.2)
        self.assertEqual(result["geometry"]["max_distance_pixels"], .5)
        self.assertEqual(result["geometry"]["anchors"][0]["delta_x"], .5)
        self.assertEqual(result["changed_pixels"], 1)
        self.spec["candidate"]["anchors"].clear()
        with self.assertRaisesRegex(ValueError, "missing or extra"):
            self.capture(geometry_tol=.2)

    def test_missing_geometry_invalid_dates_and_pixel_sizes_fail_closed(self):
        with self.assertRaisesRegex(ValueError, "requires both"):
            self.capture(geometry_tol=0)
        for update, error in [
            ({"start_utc": "2026-01-01T00:00"}, "explicit UTC"),
            ({"end_utc": "2025-01-01T00:00Z"}, "time range"),
            ({"pane_width": 2.0}, "pane size"),
            ({"price_max": -1}, "price limits"),
            ({"device_pixel_ratio": True}, "pixel ratio"),
            ({"device_pixel_ratio": float("nan")}, "pixel ratio"),
        ]:
            original = deepcopy(self.spec)
            for which in ("reference", "candidate"):
                self.spec[which]["calibration"].update(update)
            with self.assertRaisesRegex(ValueError, error):
                self.capture()
            self.spec = original

    def test_native_anchor_kind_and_bounds_cannot_change_silently(self):
        self.spec["reference"]["anchors"] = {
            "labels:0": {"kind": "label", "x": 0, "y": 0}}
        self.spec["candidate"]["anchors"] = {
            "labels:0": {"kind": "label", "x": 2, "y": 0}}
        with self.assertRaisesRegex(ValueError, "inside the exact crop"):
            self.capture()
        self.spec["candidate"]["anchors"]["labels:0"].update(x=0, kind="line")
        with self.assertRaisesRegex(ValueError, "kinds differ"):
            self.capture()

    def test_duplicate_receipt_keys_rejected(self):
        self.manifest.write_text('{"reference":{},"reference":{}}')
        with self.assertRaisesRegex(ValueError, "Duplicate receipt"):
            compare(self.manifest, channel_tolerance=0)
