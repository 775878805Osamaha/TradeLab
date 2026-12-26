from copy import deepcopy
import csv
import io
import json
from pathlib import Path
import tempfile
import unittest

from PIL import Image

from native_chart_viewport import hash_bytes, parse_logs, parse_meta, read_calibrated_capture


class NativeCaptureTest(unittest.TestCase):
    meta = "OMXV18META|BINANCE:BTCUSDT|5|1,767,225,600,000|1,767,225,900,000|0.01"
    rows = (
        ("2026-01-01T00:00:00.000-00:00",
         "OMXV18|sealed|1767225600000|1767225900000|100.00|105.00|99.00|103.00|12.25"),
        ("2026-01-01T00:05:00.000-00:00",
         "OMXV18|sealed|1767225900000|1767226200000|103.00|106.00|102.00|105.00|2.37"),
        ("2026-01-03T12:00:00.000-00:00", meta),
    )

    @staticmethod
    def encode(rows):
        raw = io.StringIO()
        out = csv.writer(raw)
        out.writerow(("Date", "Message"))
        out.writerows(rows)
        return raw.getvalue().encode("utf-8-sig")

    def test_valid_original_capture_and_properly_blocked_comparison(self):
        with tempfile.TemporaryDirectory() as path:
            root = Path(path)
            image = root / "native-viewport-full.private.jpg"
            Image.new("RGB", (477, 600), (252, 250, 248)).save(image)
            raw = self.encode(self.rows)
            (root / "native-viewport-logs.csv").write_bytes(raw)
            receipt = {"full_jpeg_sha256": hash_bytes(image.read_bytes()),
                       "log_sha256": hash_bytes(raw), "before_meta": self.meta,
                       "after_meta": self.meta, "utc_control": "12:00:05 UTC",
                       "clip": {"x": 3, "y": 12, "width": 301, "height": 420}}
            (root / "native-capture.json").write_text(json.dumps(receipt))
            proof = read_calibrated_capture(root, root / "out")
            self.assertEqual(proof["row_count"], 2)
            self.assertFalse(proof["exact_pixel_parity_eligible"])
            with Image.open(root / "out/native-viewport-crop.from-jpeg.png") as cropped:
                self.assertEqual(cropped.size, (301, 420))
            with (root / "out/private-candidate-render-input.json").open() as file:
                candidate = json.load(file)
            self.assertEqual(candidate["rows"][0][3], "105.00")
            self.assertFalse(candidate["viewport_matched"])
            bad = deepcopy(receipt)
            bad["after_meta"] = bad["after_meta"].replace("1,767,225,900,000", "1,767,226,200,000")
            (root / "native-capture.json").write_text(json.dumps(bad))
            with self.assertRaisesRegex(ValueError, "changed around"):
                read_calibrated_capture(root, root / "bad")

    def test_truncated_misaligned_duplicate_and_unsealed_rows_fail(self):
        current = parse_meta(self.meta)
        alterations = (
            (self.rows[1:], "incomplete"),
            ((self.rows[0], *self.rows), "Repeated"),
            ((self.rows[0], (self.rows[1][0], self.rows[1][1].replace("sealed", "developing")),
              self.rows[2]), "Missing sealed"),
            ((self.rows[0], (self.rows[1][0], self.rows[1][1].replace("105.00", "105.001")),
              self.rows[2]), "native bar"),
            ((self.rows[0], self.rows[1],
              (self.rows[2][0], self.rows[2][1].replace("0.01", "0.1"))), "another viewport"),
        )
        for rows, pattern in alterations:
            with self.subTest(pattern=pattern), self.assertRaisesRegex(ValueError, "(?i)" + pattern):
                parse_logs(self.encode(rows), current)


if __name__ == "__main__":
    unittest.main()
