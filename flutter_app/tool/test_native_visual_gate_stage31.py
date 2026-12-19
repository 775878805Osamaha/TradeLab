from io import BytesIO
import json
import unittest

from PIL import Image, ImageDraw

from native_visual_gate_stage31 import calibrate, qualify


class Stage31VisualWitnessTest(unittest.TestCase):
    start = 1796922900000
    end = start + 600_000
    times = (start, start + 300_000, end)

    def native(self, *, size=3):
        return "".join(f'[info] TL31|{s}|100.25|101.00|100.00|100.75|10.125\n'
                       for s in self.times[:size]).encode()

    def candidate(self, *, volume="10.125", sealed=True):
        return json.dumps([[s, "100.2500", "101", "100", "100.75000000", volume,
                            s + 299999 + (not sealed)] for s in self.times]).encode()

    def test_consumes_independent_exact_decimal_sources(self):
        report = qualify(self.native(), self.candidate(), start=self.start, end=self.end)
        self.assertTrue(report["exact_source_ohlcv"])
        self.assertEqual(report["fields_compared"], 15)
        self.assertNotEqual(report["native_logs_sha256"], report["candidate_ohlcv_sha256"])

    def test_different_volume_or_missing_window_cannot_pass(self):
        report = qualify(self.native(), self.candidate(volume="10.12499999"),
                         start=self.start, end=self.end)
        self.assertFalse(report["exact_source_ohlcv"])
        self.assertEqual(report["mismatches"], [
            {"open_utc_ms": s, "fields": ["volume"]} for s in self.times])
        with self.assertRaisesRegex(ValueError, "every ordered closed candle"):
            qualify(self.native(size=2), self.candidate(), start=self.start, end=self.end)
        with self.assertRaisesRegex(ValueError, "unsealed"):
            qualify(self.native(), self.candidate(sealed=False), start=self.start, end=self.end)
        with self.assertRaisesRegex(ValueError, "repeated"):
            qualify(self.native() + self.native(), self.candidate(),
                    start=self.start, end=self.end)

    def chart(self, theme):
        img = Image.new("RGB", (153, 109), "white" if theme == "light" else "black")
        draw = ImageDraw.Draw(img)
        gray = (211, 211, 211) if theme == "light" else (47, 47, 47)
        for y in (20, 40, 60):
            draw.line([(1, y), (151, y)], fill=gray)
        for x in (25, 75, 125):
            draw.line([(x, 1), (x, 107)], fill=gray)
        png = BytesIO()
        img.save(png, format="PNG")
        return png.getvalue()

    def spec(self, theme):
        return {"start_open_ms": self.start, "end_open_ms": self.end,
                "symbol": "BINANCE:BTCUSDT", "timeframe": "5", "timezone": "UTC",
                "theme": theme, "plot_box": [1, 1, 152, 108], "image_size": [153, 109],
                "price_marks": [["101", 20], ["100", 40], ["99", 60]],
                "time_marks": [[t, x] for t, x in zip(self.times, (25, 75, 125))]}

    def test_grid_calibration_does_not_claim_market_or_candidate_parity(self):
        for theme in ("light", "dark"):
            report = calibrate(self.chart(theme), self.spec(theme))
            self.assertEqual(report["viewport"]["bar_spacing_px"], 50)
            self.assertEqual(report["viewport"]["price_fit_px_per_unit"], -20)
            self.assertIsNone(report["exact_source_ohlcv"])
            self.assertEqual(report["tradelab_pixel_parity"], "not_tested")

    def test_unmeasured_mark_cannot_calibrate(self):
        spec = self.spec("dark")
        spec["price_marks"][2][1] += 1
        with self.assertRaisesRegex(ValueError, "no independently measured"):
            calibrate(self.chart("dark"), spec)


if __name__ == "__main__":
    unittest.main()
