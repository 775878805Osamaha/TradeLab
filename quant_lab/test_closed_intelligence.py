import unittest
from datetime import timedelta
from dataclasses import replace

from closed_intelligence import advance, confluence
from market_data import Dataset
from test_indicator_reference import candles


def data(bars, frame="1h"):
    return Dataset(tuple(bars), dict(provider="binance", symbol="BTCUSDT", timeframe=frame,
                   price_basis="last_trade", provenance="fixture"))


class ClosedEvidenceTests(unittest.TestCase):
    def test_fixed_noise_scalar_reference_and_restore(self):
        state = advance(None, 10., process=1.)
        state = advance(state, 13., process=1.)
        self.assertAlmostEqual(state.level, 12.)
        self.assertAlmostEqual(state.variance, 2/3)
        restored = type(state)(**vars(state))
        self.assertAlmostEqual(advance(restored, 16., process=1.).level, 14.5)
        self.assertEqual(advance(restored, 16., adapt=.05), advance(state, 16., adapt=.05))
        for v in (None, float("nan"), 0, False):
            with self.assertRaises(ValueError):
                advance(restored, v)

    def test_prefix_stale_and_gaps(self):
        bars = candles(range(10, 70))
        for n in range(1, len(bars)):
            at = bars[n-1].close_time
            self.assertEqual(confluence([data(bars)], as_of=at),
                             confluence([data(bars[:n])], as_of=at))
        self.assertEqual(confluence([data(bars[:-1])],
                         as_of=bars[-1].close_time)["frames"]["1h"]["status"], "stale")
        with self.assertRaisesRegex(ValueError, "gap"):
            confluence([data(bars[:10]+bars[11:])], as_of=bars[-1].close_time)

    def test_higher_timeframe_excludes_incomplete_candle(self):
        bars = candles(range(10, 90))
        slow = tuple(replace(b, time=b.time-timedelta(hours=1),
                     high=b.high, low=b.low-1, open=b.open-1) for b in bars[1::2])
        at = bars[-2].close_time
        report = confluence([data(bars), data(slow, "2h")], as_of=at)
        self.assertEqual(report["frames"]["2h"]["bars"], 39)
        self.assertTrue(report["aligned"])
        self.assertFalse(report["conflict"])
        self.assertEqual(report, confluence([data(bars[:-1]), data(slow[:-1], "2h")], as_of=at))
        reversed_bars = tuple(replace(b, close=100-b.close, open=100-b.open,
                              high=100-b.low, low=100-b.high) for b in slow)
        self.assertTrue(confluence([data(bars), data(reversed_bars, "2h")], as_of=at)["conflict"])
