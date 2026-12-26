"""Auth-scoped worker monthly risk, never from approximate curve samples."""
from contextlib import contextmanager
from datetime import datetime, timezone
from decimal import Decimal
from hashlib import sha256
from tempfile import TemporaryDirectory
from types import SimpleNamespace
import unittest

from .backtest import BacktestCancelled, BacktestScope, run_backtest
from .monthly_risk import DAY_MS, MonthlyRisk
from .preview import PreviewHistory
from runtime_probe.android_preview_replay import PreviewReplayProtocol

SOURCE = """//@version=6
strategy("risk worker", initial_capital=1000, process_orders_on_close=true)
if bar_index == 0
    strategy.entry("test", strategy.long, qty=1)
"""
PIN = sha256(b"sealed monthly fixture, not market data").hexdigest()


def utc(year, month, day=1):
    return int(datetime(year, month, day, tzinfo=timezone.utc).timestamp()) * 1000


OPEN = utc(2025, 12, 31)
FEB = utc(2026, 2)
MAR = utc(2026, 3)


def candles(end):
    for opened in range(OPEN, end, DAY_MS):
        closed = opened + DAY_MS
        price = "200" if closed == FEB else "90" if closed == MAR else "100"
        yield (opened, closed, "100", "210", "89", price, "1")


class DeepRiskTests(unittest.TestCase):
    def witness(self, end, *, pin=True, metadata=False):
        @contextmanager
        def lease(check):
            check()
            yield SimpleNamespace(first_open_ms=OPEN, end_ms=end,
                                  iter_rows=lambda start, stop: iter(candles(stop)))
            check()
            if not pin:
                raise ValueError("fixture archive pin rejected")

        with TemporaryDirectory() as directory:
            p = PreviewReplayProtocol(directory, history_provider=PreviewHistory(
                "BTCUSDT", DAY_MS, end, PIN, lease, "0.01"))
            scope = dict(provider="binance", venue="spot", symbol="BTCUSDT", timeframe_ms=DAY_MS)
            if metadata:
                return p.handle(dict(version=1, generation=0, command="deep_backtest_coverage", scope=scope))
            return p.handle(dict(version=1, generation=0, command="deep_backtest_run",
                                 scope=scope | dict(start_ms=OPEN, end_ms=end), source=SOURCE, inputs={}))

    def test_verified_worker_months_and_same_digest_as_no_monthly_collection(self):
        end = MAR + DAY_MS
        result = self.witness(end)
        self.assertTrue(result["ok"], result)
        signed = result["receipt"]
        risk = signed["monthly_risk"]
        self.assertEqual((risk["months"], risk["start_ms"], risk["end_ms"]),
                         (2, utc(2026, 1), MAR))
        self.assertAlmostEqual(float(risk["sharpe"]), -.016666666666666667)
        self.assertAlmostEqual(float(risk["sortino"]), -.02318382889136221)
        simple = run_backtest(SOURCE,
                              BacktestScope("binance","BTCUSDT",DAY_MS,OPEN,end,end,100000,"0.01"),
                              (candles(end),), inputs={})
        self.assertEqual(signed["sha256"], simple.strategy_sha256)
        self.assertEqual(signed["market_sha256"], simple.market_sha256)

    def test_partial_cancel_bad_pin_and_no_carry_across_gaps(self):
        result = self.witness(MAR - DAY_MS)
        self.assertTrue(result["ok"], result)
        self.assertNotIn("monthly_risk", result["receipt"])
        self.assertNotIn("receipt", self.witness(MAR, pin=False))
        out = []
        with self.assertRaises(BacktestCancelled):
            run_backtest(SOURCE,
                         BacktestScope("binance","BTCUSDT",DAY_MS,OPEN,MAR,MAR,100000,"0.01"),
                         (candles(MAR),), cancelled=lambda: True, collect_monthly_risk=out)
        self.assertEqual(out, [])
        cancelled = False

        def late():
            nonlocal cancelled
            yield from candles(MAR)
            cancelled = True

        with self.assertRaises(BacktestCancelled):
            run_backtest(SOURCE,
                         BacktestScope("binance","BTCUSDT",DAY_MS,OPEN,MAR,MAR,100000,"0.01"),
                         (late(),), cancelled=lambda: cancelled, collect_monthly_risk=out)
        self.assertEqual(out, [])
        accumulator = MonthlyRisk()
        for candle in candles(MAR + DAY_MS):
            opened, closed = candle[:2]
            if opened == OPEN + 15 * DAY_MS:
                continue
            accumulator.observe(opened, closed, Decimal(candle[5]))
        self.assertIsNone(accumulator.latest)
