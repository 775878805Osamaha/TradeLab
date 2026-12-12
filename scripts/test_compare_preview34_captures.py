from hashlib import sha256
from pathlib import Path
from tempfile import TemporaryDirectory
from unittest import TestCase

from PIL import Image
from PIL.PngImagePlugin import PngInfo

from compare_preview34_captures import compare


class VisualPairTests(TestCase):
    def setUp(self):
        t = TemporaryDirectory()
        self.addCleanup(t.cleanup)
        self.run_dir = Path(t.name)
        self.a = self.run_dir / "before.png"
        self.b = self.run_dir / "after.png"
        image = Image.new("RGB", (90, 100))
        image.save(self.a)
        image.putpixel((11, 12), (20, 3, 5))
        image.save(self.b)
        shared = dict(viewport_px=[90, 100], density_milli=2000, font_scale_milli=1000,
                      locale="ar", theme="dark", phone_class="Linux harness", screen="settings",
                      state="entry", symbol=None, interval=None, timezone=None,
                      first_open_utc_ms=None, last_open_utc_ms=None, ohlcv_sha256=None)
        self.manifest = {
            "scope": "host_regression",
            "reference": {"client": "tradelab-linux", "settings": dict(shared),
                          "capture_sha256": sha256(self.a.read_bytes()).hexdigest()},
            "candidate": {"client": "tradelab-linux", "settings": dict(shared),
                          "capture_sha256": sha256(self.b.read_bytes()).hexdigest()},
            "regions": {"toolbar": [0, 0, 20, 20], "body": [21, 21, 40, 40]},
        }

    def compare(self):
        return compare(self.a, self.b, self.manifest, self.run_dir / "output")

    def android_scope(self):
        self.manifest["scope"] = "android_reference_review"
        self.manifest["reference"]["client"] = "tradingview-android"
        self.manifest["candidate"]["client"] = "tradelab-android"

    def tag_gamma(self, path, side, gamma_times_100000):
        with Image.open(path) as source:
            rgb = source.copy()
        info = PngInfo()
        info.add(b"gAMA", gamma_times_100000.to_bytes(4, "big"))
        rgb.save(path, pnginfo=info)
        self.manifest[side]["capture_sha256"] = sha256(path.read_bytes()).hexdigest()

    def test_raw_component_change_counts_and_no_parity_claim(self):
        result = self.compare()
        self.assertEqual(result["regions"]["full"]["different_pixels"], 1)
        self.assertEqual(result["regions"]["toolbar"]["pixels_exceeding_8_rgb_levels"], 1)
        self.assertEqual(result["regions"]["body"]["different_pixels"], 0)
        self.assertFalse(result["tradingview_parity_verified"])
        self.assertTrue((self.run_dir / "output" / "difference-heat.png").is_file())

    def test_reject_mismatched_scale_or_market(self):
        self.manifest["candidate"]["settings"]["density_milli"] = 2500
        with self.assertRaisesRegex(ValueError, "density"):
            self.compare()
        for value in ("reference", "candidate"):
            self.manifest[value]["settings"]["screen"] = "chart"
        with self.assertRaisesRegex(ValueError, "market context"):
            self.compare()

    def test_reject_host_substitution_and_changed_capture(self):
        self.manifest["scope"] = "android_reference_review"
        with self.assertRaisesRegex(ValueError, "cannot substitute"):
            self.compare()
        self.manifest["scope"] = "host_regression"
        self.b.write_bytes(self.a.read_bytes())
        with self.assertRaisesRegex(ValueError, "fingerprint"):
            self.compare()

    def test_no_resize_even_when_fingerprints_are_valid(self):
        Image.new("RGB", (110, 100)).save(self.b)
        self.manifest["candidate"]["capture_sha256"] = sha256(self.b.read_bytes()).hexdigest()
        with self.assertRaisesRegex(ValueError, "never resize"):
            self.compare()

    def test_transparent_android_input_cannot_claim_display_capture(self):
        self.android_scope()
        Image.new("RGBA", (90, 100)).save(self.b)
        self.manifest["candidate"]["capture_sha256"] = sha256(self.b.read_bytes()).hexdigest()
        with self.assertRaisesRegex(ValueError, "not a raw display image"):
            self.compare()

    def test_reuse_of_same_capture_does_not_establish_independent_android_reference(self):
        self.android_scope()
        self.b.write_bytes(self.a.read_bytes())
        self.manifest["candidate"]["capture_sha256"] = self.manifest["reference"]["capture_sha256"]
        with self.assertRaisesRegex(ValueError, "independent Android"):
            self.compare()
        self.assertFalse((self.run_dir / "output").exists())

    def test_different_png_gamma_rejected_for_android_not_misrepresented_as_zero_diff(self):
        self.android_scope()
        self.b.write_bytes(self.a.read_bytes())
        self.tag_gamma(self.a, "reference", 45455)
        self.tag_gamma(self.b, "candidate", 100000)
        with self.assertRaisesRegex(ValueError, "incompatible PNG color encoding"):
            self.compare()
        self.assertFalse((self.run_dir / "output").exists())

    def test_match_png_color_encoding_still_permits_independent_android_images(self):
        self.android_scope()
        self.tag_gamma(self.a, "reference", 45455)
        self.tag_gamma(self.b, "candidate", 45455)
        out = self.compare()
        self.assertTrue(out["reported_png_color_encoding_matches"])
        self.assertEqual(out["reported_png_color_encoding"]["candidate"]["gamma"], .45455)
        self.assertEqual(out["regions"]["full"]["different_pixels"], 1)
        self.assertFalse(out["capture_provenance_manually_reviewed"])

    def test_host_regression_keeps_raw_diff_and_explicitly_flags_color_tag_mismatch(self):
        self.tag_gamma(self.a, "reference", 45455)
        self.tag_gamma(self.b, "candidate", 100000)
        out = self.compare()
        self.assertFalse(out["reported_png_color_encoding_matches"])
        self.assertEqual(out["regions"]["full"]["different_pixels"], 1)
