import unittest

from PIL import Image, ImageDraw

from native_chart_geometry import calibrate, fit, nearest_tip, verify_grid


class GeometryTests(unittest.TestCase):
    def test_fit_accepts_rounded_observations_with_residual(self):
        answer = fit([(0, 10), (10, 31), (30, 73), (50, 114)], 1)
        self.assertAlmostEqual(answer.slope, 2.0814, places=3)
        self.assertLess(answer.max_residual, 0.5)
        self.assertAlmostEqual(answer.at(20), 51.8, places=0)

    def test_reject_duplicate_or_reverse_or_inconsistent_ticks(self):
        for points in ([(1, 1), (1, 2), (2, 3)],
                       [(1, 3), (2, 2), (3, 1)],
                       [(1, 10), (2, 20), (3, 12)]):
            with self.subTest(points=points), self.assertRaises(ValueError):
                fit(points, 1)

    def test_require_independent_grid_support(self):
        image = Image.new("RGB", (100, 100), "white")
        grid = ImageDraw.Draw(image)
        grid.line((0, 11, 80, 11), fill="#bdbdbd")
        grid.line((44, 0, 44, 99), fill="#bdbdbd")
        verify_grid(image.load(), [(500, 11)], "y", (0, 0, 100, 100))
        verify_grid(image.load(), [(1, 44)], "x", (0, 0, 100, 100))
        with self.assertRaisesRegex(ValueError, "Missing observed"):
            verify_grid(image.load(), [(500, 12)], "y", (0, 0, 100, 100))

    def test_nearby_rgb_at_likely_tip_is_not_candle_identification(self):
        image = Image.new("RGB", (100, 100), "white")
        image.putpixel((10, 20), (8, 130, 110))
        self.assertEqual(nearest_tip(image.load(), 10.1, 20.8, True, (0, 0, 100, 100)), (10, 20))
        self.assertIsNone(nearest_tip(image.load(), 10.1, 20.8, False, (0, 0, 100, 100)))
        self.assertIsNone(nearest_tip(image.load(), 10.1, 20.8, True, (0, 21, 100, 100)))

    def test_different_source_bytes_refused_before_decode(self):
        with self.assertRaisesRegex(ValueError, "exact audited capture"):
            calibrate({"raw_audit_sha256": "unexpected"}, "", (b"a", b"b"),
                      b"c", b"d", {"reference_sha256": "e"})


if __name__ == "__main__":
    unittest.main()
