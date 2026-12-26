import unittest
from types import SimpleNamespace

from pine_mtf import FixedTimeframeFeed, TimedValue


def feed(interval, values):
    return FixedTimeframeFeed(interval, tuple(TimedValue(*x) for x in values))


class PineMTFTest(unittest.TestCase):
    def test_htf_off_only_updates_at_confirmation(self):
        source = feed(60, [(0, 5), (60, 8), (120, 13)])
        chart = (0, 15, 30, 45, 60, 75, 90, 105, 120)
        self.assertEqual([source.security(t, 15) for t in chart],
                         [None, None, None, 5, 5, 5, 5, 8, 8])
        self.assertEqual([source.security(t, 15, gaps="on") for t in chart],
                         [None, None, None, 5, None, None, None, 8, None])
        self.assertEqual(source.security(105, 15, offset=1), 5)

    def test_htf_lookahead_on_offset_preserves_closed_prefix(self):
        source = feed(60, [(0, "a"), (60, "b"), (120, "c")])
        self.assertEqual(source.security(60, 15, lookahead="on", offset=1), "a")
        self.assertEqual(source.security(120, 15, lookahead="on", offset=2), "a")
        self.assertEqual(source.security(60, 15, gaps="on", lookahead="on", offset=1), "a")
        self.assertIsNone(source.security(75, 15, gaps="on", lookahead="on", offset=1))
        for start in range(0, 180, 15):
            prefix = feed(60, [(v.open_ms, v.value) for v in source.samples
                               if v.open_ms + 60 <= start + 15])
            for kwargs in ({}, {"gaps": "on"}, {"offset": 1, "lookahead": "on"},
                           {"offset": 1, "lookahead": "on", "gaps": "on"}):
                self.assertEqual(source.security(start, 15, **kwargs), prefix.security(start, 15, **kwargs))

    def test_unsafe_historical_lookahead_requires_explicit_opt_in(self):
        source = feed(60, [(0, 5)])
        with self.assertRaisesRegex(ValueError, "future"):
            source.security(0, 15, lookahead="on")
        self.assertEqual(source.security(0, 15, lookahead="on", allow_future=True), 5)
        self.assertIsNone(source.security(0, 15))

    def test_lower_tf_ordering_no_fake_intrabar_and_carry_selected_first(self):
        source = feed(5, [(0, "a"), (10, None), (15, "b"), (40, "c"), (60, "d")])
        self.assertEqual(source.lower_tf(0, 20), ("a", None, "b"))
        self.assertEqual(source.lower_tf(20, 20), ())
        self.assertEqual(source.lower_tf(40, 20), ("c",))
        self.assertEqual(source.security(0, 20), "b")
        self.assertIsNone(source.security(20, 20, gaps="on"))
        self.assertEqual(source.security(20, 20), "b")
        self.assertEqual(source.security(20, 20, lookahead="on"), "a")
        self.assertIsNone(source.security(0, 20, offset=1))
        self.assertEqual(source.security(40, 20, offset=1), "b")

    def test_equal_timeframe_and_sparse_htf_gap_policy(self):
        source = feed(60, [(0, 5), (120, None)])
        self.assertEqual(source.security(60, 60), 5)
        self.assertIsNone(source.security(60, 60, gaps="on"))
        self.assertIsNone(source.security(120, 60))
        self.assertEqual(source.security(120, 60, offset=1), 5)
        self.assertEqual(source.security(105, 15), 5)
        self.assertIsNone(source.security(105, 15, gaps="on"))
        self.assertEqual(source.security(120, 15, lookahead="on", offset=1), 5)
        self.assertIsNone(source.security(120, 15, lookahead="on", offset=1, gaps="on"))

    def test_lower_expression_fields_match_closed_prefix(self):
        data = [(0, 10), (5, 20), (10, 30), (30, 40), (55, 999)]
        source = feed(5, [(t, SimpleNamespace(close=v)) for t, v in data])
        self.assertEqual(source.security(0, 20, field="close"), 30)
        self.assertEqual(source.security(20, 20, lookahead="on", offset=1,
                                         field="close"), 30)
        self.assertEqual(source.security(40, 20, lookahead="on",
                                         field="bar_index"), 4)
        for start in (0, 20, 40):
            prefix = feed(5, [(v.open_ms, v.value) for v in source.samples
                              if v.open_ms + 5 <= start + 20])
            for field in ("close", "bar_index"):
                for lookahead in ("on", "off"):
                    self.assertEqual(source.security(start, 20, field=field,
                                                     lookahead=lookahead),
                                     prefix.security(start, 20, field=field,
                                                     lookahead=lookahead))

    def test_lower_intrabar_offsets_reject_future_or_invalid_types(self):
        source = feed(5, [(0, 10), (5, 20), (20, 999)])
        self.assertEqual(source.lower_tf(0, 20, offset=1), (None, 10))
        for offset in (-1, True, 0.5):
            with self.assertRaisesRegex(ValueError, "invalid lower_tf offset"):
                source.lower_tf(0, 20, offset=offset)

    def test_validation(self):
        for values in ([(0, 1), (0, 2)], [(60, 1), (0, 2)], [(61, 1)], [(False, 1)]):
            with self.assertRaises(ValueError):
                feed(60, values)
        source = feed(60, [(0, 5)])
        for args in [(1, 15), (0, 40), (0, 0)]:
            with self.assertRaises(ValueError):
                source.security(*args)
        with self.assertRaises(ValueError):
            source.lower_tf(0, 15)
        with self.assertRaises(ValueError):
            source.security(0, 15, offset=True)


if __name__ == "__main__":
    unittest.main()

