from pathlib import Path
from tempfile import TemporaryDirectory
import json
import unittest

from PIL import Image

from archived_chart_raster_diagnostic import raster_metrics, read_candidate
from native_chart_viewport import hash_bytes


class ArchivedRasterDiagnosticTests(unittest.TestCase):
    def test_differences_remain_separate_by_channel_and_crop(self):
        ref = Image.new("RGB", (6, 5), "white")
        other = ref.copy()
        other.putpixel((0, 0), (0, 0, 0))  # Outside calibrated crop.
        other.putpixel((2, 2), (254, 130, 255))
        stats, diff = raster_metrics(ref, other, (1, 1, 5, 4))
        self.assertEqual(stats["pixels"], 12)
        self.assertEqual(stats["nonzero_rgb_delta_pixels"], 1)
        self.assertEqual(stats["channel_max_absolute_rgb"], [1, 125, 0])
        self.assertEqual(diff.size, (4, 3))

    def test_reject_wrong_fixture_provenance_dimensions_or_alpha(self):
        with TemporaryDirectory() as folder:
            path = Path(folder) / "flutter.png"
            native = {"normalized_ohlcv_sha256": "a" * 64, "row_count": 10}
            receipt = {
                "private_market_data": True,
                "native_viewport_matched": False,
                "approximate_ruler_fit": True,
                "source_sha256": native["normalized_ohlcv_sha256"],
                "candles": 10, "chart_kind": "filledCandles", "theme": "light",
                "width": 10, "height": 8,
            }

            def write(color):
                Image.new("RGBA", (10, 8), color).save(path, format="PNG")
                receipt["output_sha256"] = hash_bytes(path.read_bytes())
                path.with_suffix(".png.json").write_text(json.dumps(receipt))

            write((0, 0, 0, 255))
            self.assertEqual(read_candidate(path, native, (10, 8), True).image.size, (10, 8))
            with self.assertRaisesRegex(ValueError, "same archived"):
                read_candidate(path, native, (10, 8), False)
            with self.assertRaisesRegex(ValueError, "sizes differ"):
                read_candidate(path, native, (10, 7), True)
            with self.assertRaisesRegex(ValueError, "same archived"):
                read_candidate(path, native | {"row_count": 8}, (10, 8), True)
            write((0, 0, 0, 254))
            with self.assertRaisesRegex(ValueError, "fully composited"):
                read_candidate(path, native, (10, 8), True)


if __name__ == "__main__":
    unittest.main()
