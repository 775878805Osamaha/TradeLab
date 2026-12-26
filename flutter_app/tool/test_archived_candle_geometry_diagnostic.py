import unittest

from PIL import Image, ImageDraw

from archived_candle_geometry_diagnostic import components, measure, safe_roi


class ArchivedCandleGeometryDiagnosticTests(unittest.TestCase):
    def test_isolated_thick_body_and_thin_wick_measured_independently(self):
        image = Image.new("RGB", (13, 42), "white")
        draw = ImageDraw.Draw(image)
        draw.line((6, 5, 6, 35), fill="#089981")
        draw.rectangle((5, 15, 7, 25), fill="#089981")
        trace, error = measure(image, (4, 1, 9, 41), True)
        self.assertIsNone(error)
        self.assertEqual((trace["tip_center_x"], trace["top_y"], trace["bottom_y"]),
                         (6.5, 5, 35))
        self.assertEqual(trace["body"], {"top": 15, "bottom": 25, "width": 3})
        self.assertIsNone(measure(image, (4, 1, 9, 41), False)[0])

    def test_uniform_width_has_no_measurable_body(self):
        image = Image.new("RGB", (13, 42), "white")
        ImageDraw.Draw(image).line((6, 4, 6, 35), fill="#f23645")
        trace, error = measure(image, (4, 1, 9, 41), False)
        self.assertIsNone(error)
        self.assertEqual((trace["top_y"], trace["bottom_y"]), (4, 35))
        self.assertIsNone(trace["body"])

    def test_occluded_regions_and_duplicate_traces_are_not_scored(self):
        image = Image.new("RGB", (13, 42), "white")
        draw = ImageDraw.Draw(image)
        draw.line((6, 4, 6, 21), fill="#f23645")
        draw.line((6, 30, 6, 36), fill="#f23645")
        self.assertEqual(measure(image, (4, 1, 9, 41), False),
                         (None, "multiple_vertical_runs"))
        self.assertFalse(safe_roi((0, 0, 12, 42), [(2, 20, 9, 28)], (4, 1, 9, 41)))
        self.assertFalse(safe_roi((5, 0, 12, 42), [], (4, 1, 9, 41)))
        self.assertTrue(safe_roi((0, 0, 12, 42), [(0, 0, 3, 40)], (4, 1, 9, 41)))
        self.assertEqual(components([6, 10, 9, 23], 3), [[6, 9, 10], [23]])


if __name__ == "__main__":
    unittest.main()
