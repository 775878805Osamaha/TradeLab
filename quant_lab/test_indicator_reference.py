from datetime import datetime, timedelta, timezone
from importlib.util import find_spec
import unittest

from indicator_reference import (
    INDICATORS,
    IndicatorPoint,
    first_difference,
    native_indicator,
    run_reference,
    talib_indicator,
)
from market_data import Dataset, MarketBar


def candles(prices):
    begin = datetime(2025, 1, 1, tzinfo=timezone.utc)
    return tuple(MarketBar(
        t := begin + timedelta(hours=i), v, v + 1, v - 1, v, 1,
        t + timedelta(hours=1),
    ) for i, v in enumerate(prices))


class IndependentIndicatorTests(unittest.TestCase):
    def test_confirmed_prefix_gap_and_flat_range(self):
        from dataclasses import replace
        bars = candles([25, 25, 25, 40, 41, 39, 39, 21, 42, 25, 27])
        for name in INDICATORS:
            all_points = native_indicator(bars, name, 3)
            for end in range(1, len(bars)):
                self.assertEqual(all_points[:end], native_indicator(bars[:end], name, 3))
            with self.assertRaises(ValueError):
                native_indicator([replace(bars[0], close=float("nan"))], name, 3)
        flat = [replace(bar, high=25, low=25) for bar in bars[:3]]
        self.assertEqual(native_indicator(flat, "WILLR", 3)[-1].value, 0.)

    def test_hand_verified_seed_and_first_update(self):
        bars = candles([10, 12, 11, 14, 13])
        sma = native_indicator(bars, "SMA", 3)
        ema = native_indicator(bars, "EMA", 3)
        rsi = native_indicator(bars, "RSI", 3)
        atr = native_indicator(bars, "ATR", 3)
        self.assertEqual([p.value for p in sma], [None, None, 11.0, 37/3, 38/3])
        self.assertEqual([p.value for p in ema], [None, None, 11.0, 12.5, 12.75])
        self.assertEqual([p.value for p in rsi[:3]], [None, None, None])
        self.assertAlmostEqual(rsi[3].value, 100*5/6)
        self.assertAlmostEqual(rsi[4].value, 100*10/15)
        self.assertEqual([p.value for p in atr], [None, None, None, 3, 8/3])

    def test_flat_rsi_and_short_sample(self):
        self.assertEqual(
            [p.value for p in native_indicator(candles([10]*5), "RSI", 3)],
            [None, None, None, 0.0, 0.0],
        )
        self.assertEqual(
            [p.value for p in native_indicator(candles([10, 11]), "EMA", 3)],
            [None, None],
        )

    def test_first_difference_is_at_exact_candle(self):
        bars = candles([10, 11, 12, 14])
        base = native_indicator(bars, "SMA", 2)
        bad = list(base)
        bad[1] = IndicatorPoint(bars[1].time, 11.0)
        bad[3] = IndicatorPoint(bars[3].time, 999.0)
        first = first_difference(base, bad)
        self.assertEqual((first.index, first.timestamp, first.field),
                         (1, bars[1].time.isoformat(), "value"))
        self.assertEqual(first.expected, 10.5)
        self.assertEqual(first.observed, 11.0)
        self.assertEqual(first_difference(base, base[:-1]).field, "length")
        self.assertEqual(first_difference(base, base[1:]).field, "open_time")

    def test_warmup_and_bad_input_are_not_hidden(self):
        bars = candles([10, 11, 12])
        pts = native_indicator(bars, "SMA", 2)
        self.assertEqual(first_difference(pts, (IndicatorPoint(bars[0].time, 10.0),
                                               *pts[1:])).field, "warmup")
        with self.assertRaisesRegex(ValueError, "outside warm-up"):
            first_difference(pts, (*pts[:2], IndicatorPoint(bars[2].time, None)))
        with self.assertRaises(ValueError):
            first_difference(pts, (IndicatorPoint(bars[0].time, float("nan")),))
        for malformed in ((bars[0], *bars), bars[::-1]):
            with self.assertRaisesRegex(ValueError, "increase strictly"):
                native_indicator(malformed, "ATR", 2)
        with self.assertRaisesRegex(ValueError, "unsupported"):
            native_indicator(bars, "UNKNOWN", 2)
        with self.assertRaisesRegex(ValueError, "period"):
            native_indicator(bars, "EMA", True)

    def test_timezone_normalizes_offsets_without_merging_different_instants(self):
        bars = candles([10, 11, 12])
        pts = native_indicator(bars, "SMA", 2)
        offset = timezone(timedelta(hours=3))
        self.assertIsNone(first_difference(
            pts, tuple(IndicatorPoint(p.open_time.astimezone(offset), p.value) for p in pts)
        ))


@unittest.skipUnless(find_spec("talib") and find_spec("numpy"), "requires pinned TA-Lib + NumPy")
class TALibIntegrationTests(unittest.TestCase):
    def test_compare_all_methods_with_talib_on_distinct_seeds(self):
        for prices in ([10] * 30, tuple(10 + i for i in range(30)),
                       [10, 11, 14, 12, 11, 15, 13] * 5):
            bars = candles(prices)
            for period in (2, 5, 14):
                for name in INDICATORS:
                    with self.subTest(name=name, period=period, prices=prices[:5]):
                        self.assertIsNone(first_difference(
                            talib_indicator(bars, name, period),
                            native_indicator(bars, name, period),
                        ))

    def test_provenance_and_no_false_pass_on_all_warmup(self):
        data = Dataset(candles([10, 11]), {"sha256": "a" * 64})
        run = run_reference(data, period=3)
        self.assertEqual(run["inputs_sha256"], "a" * 64)
        self.assertEqual(run["bars"], 2)
        self.assertEqual({r["status"] for r in run["indicators"].values()}, {"insufficient_bars"})

    def test_reports_talib_settings_that_change_seed(self):
        import talib
        prev = talib.get_unstable_period("EMA")
        try:
            talib.set_unstable_period("EMA", 1)
            with self.assertRaisesRegex(RuntimeError, "unstable period"):
                talib_indicator(candles([10, 11, 15]), "EMA", 2)
        finally:
            talib.set_unstable_period("EMA", prev)


if __name__ == "__main__":
    unittest.main()
