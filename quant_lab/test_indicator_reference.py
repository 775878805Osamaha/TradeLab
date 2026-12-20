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


class CatalogRoutingTests(unittest.TestCase):
    def test_all_managed_price_sources_match_reprojected_close_and_prefix(self):
        from math import sin, isfinite
        from dataclasses import replace
        from pathlib import Path
        import re
        from qualify_chart_studies import catalog_engine
        from pine_runtime import Bar

        # Expanding ranges contain the previous close for all six projections.
        # This keeps Keltner true range unchanged in the paired run.
        expanding = [Bar(i*60000, (i+1)*60000, 100+sin(i/2), 112+i*.12,
                    90-i*.08, 99+sin(i/4)*3, 20+i) for i in range(96)]
        varying = [replace(b, high=b.high+2*sin(i/3), low=b.low+sin(i/5))
                   for i, b in enumerate(expanding)]
        prices = dict(close=lambda b: b.close, open=lambda b: b.open,
                      high=lambda b: b.high, low=lambda b: b.low,
                      hl2=lambda b: (b.high+b.low)/2,
                      hlc3=lambda b: (b.high+b.low+b.close)/3)
        catalog = Path(__file__).resolve().parents[1] / (
            'flutter_app/lib/engineering_preview/preview34_indicator_library.dart')
        section = catalog.read_text().split('const _pricedStudies = {')[1].split('};')[0]
        studies = re.findall(r"'([a-z0-9-]+)'", section)
        self.assertEqual(len(set(studies)), 14)

        def render(key, source, rows):
            engine = catalog_engine(key, source=source)
            return [tuple(v for _, v in engine.step(bar).plots) for bar in rows]

        # A monotonic input has no stochastic RSI range. Confirm undefined
        # output separately, then exercise a changing range for every source.
        for source in ('high', 'low', 'hl2'):
            self.assertEqual(render('stoch-rsi', source, expanding), [(None,)] * 96)
        for key in studies:
            bars = expanding if key in ('kc', 'kcw') else varying
            for source, price in prices.items():
                with self.subTest(key=key, source=source):
                    result = render(key, source, bars)
                    self.assertTrue(any(v is not None and isfinite(v)
                                        for row in result for v in row))
                    expected = render(key, 'close', [replace(b, close=price(b)) for b in bars])
                    self.assertEqual(result, expected)
                    self.assertEqual(result[:53], render(key, source, bars[:53]))
        for bad in ('volume', 'ohlc4', 'close[1]'):
            with self.assertRaises(ValueError):
                catalog_engine('ema', source=bad)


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


@unittest.skipUnless(find_spec('talib') and find_spec('numpy'), 'indicator reference profile required')
class ChartPriceStudies(unittest.TestCase):
    def test_ohlc_period_prefix_and_warmup(self):
        from dataclasses import replace
        from math import sin
        from time import perf_counter
        import talib
        import numpy as np
        from qualify_chart_studies import run
        bars = candles([100 + sin(i/7)*8 + (i%3)*.3 for i in range(800)])
        bars = tuple(replace(b, open=b.close+.25, high=b.close+2) for b in bars)
        for key in ('dema','tema','roc','kama'):
            start = perf_counter()
            for price, shift, period in [('close',0,14),('open',.25,2),('low',-1,20),
                                         ('high',2,250),('hl2',.5,7),('hlc3',1/3,14)]:
                raw = np.array([b.close+shift for b in bars])
                expected = getattr(talib,key.upper())(raw, period)
                opts = dict(inputs={'Length':period},source=price)
                values = run(key,bars,**opts)[:,0]
                np.testing.assert_allclose(values,expected,equal_nan=True,rtol=1e-12,atol=1e-9)
                for n in [period-1,period+1,99]:
                    np.testing.assert_equal(values[:n],run(key,bars[:n],**opts)[:,0])
            print(key,'synthetic 6 x 800 bars plus 18 prefixes seconds',perf_counter()-start)

    def test_flat_series_gap_and_missing_volume(self):
        from dataclasses import replace
        import talib
        import numpy as np
        from qualify_chart_studies import run
        bars = candles([100.0]*80)
        for key in ('dema','tema','roc','kama'):
            values = run(key,bars)[:,0]
            np.testing.assert_allclose(values,getattr(talib,key.upper())(np.full(80,100.),14),
                                       equal_nan=True,rtol=1e-12,atol=1e-9)
            for invalid in (bars[:2]+bars[3:6],[replace(bars[0],volume=None)]):
                with self.assertRaises(ValueError):
                    run(key,invalid)


if __name__ == "__main__":
    unittest.main()
