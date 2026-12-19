"""Public synthetic continuous history only."""
from dataclasses import replace
from decimal import Decimal
from unittest import TestCase

from history_engine.backtest import (BacktestCancelled, BacktestError, BacktestScope,
                                     run_backtest)
from pine_frontend import PineError

SOURCE = """//@version=6
strategy("Deep history witness")
var int n = 0
n += 1
if n == 2
    strategy.entry("L", strategy.long, qty=2)
if n == 6
    strategy.close("L")
if barstate.islast and barstate.islastconfirmedhistory
    strategy.entry("Late", strategy.long)
plot(ta.sma(close, 3))
plot(n)
plot(barstate.islast ? 1 : 0)
plot(timeframe.isminutes ? 1 : 0)
"""
BARS = tuple((i * 60_000, (i + 1) * 60_000, *(str(10 + i),) * 4, "10")
             for i in range(9))
SCOPE = BacktestScope("synthetic", "TEST:PAIR", 60_000, 0, 540_000, 540_000, 9)


class DeepBacktestTest(TestCase):
    def test_partition_equivalence_with_broker_crossings_and_tail_flags(self):
        full = run_backtest(SOURCE, SCOPE, [BARS])
        for i in range(1, len(BARS)):
            for j in range(i, len(BARS)):
                pages = [BARS[:i]] + ([BARS[i:j]] if i != j else []) + [BARS[j:]]
                self.assertEqual(run_backtest(SOURCE, SCOPE, pages), full)
        self.assertEqual(run_backtest(SOURCE, SCOPE, ((bar,) for bar in BARS)), full)
        self.assertEqual((full.bars, full.fills, full.closed_trades), (9, 2, 1))
        self.assertEqual(full.final_net_profit, Decimal("8"))
        self.assertEqual(full.final_open_profit, 0)
        self.assertEqual(full.max_drawdown, 0)

    def test_no_pages_consumed_if_coverage_or_job_budget_invalid(self):
        def prohibited_pages():
            raise AssertionError("invalid ranges must fail before requesting a page")
            yield BARS
        for scope in (replace(SCOPE, closed_at_ms=539_999),
                      replace(SCOPE, max_bars=8), replace(SCOPE, start_ms=1)):
            with self.assertRaises(BacktestError):
                run_backtest(SOURCE, scope, prohibited_pages())

    def test_missing_extra_overlap_bad_values_and_empty_are_not_completed(self):
        extra = (540_000, 600_000, "20", "20", "20", "20", "10")
        bad = [BARS[:-1], BARS[:3] + BARS[4:], BARS + (extra,),
               BARS[:3] + BARS[2:], BARS[:1] + (BARS[1][:-1] + (None,),) + BARS[2:],
               BARS[:1] + (BARS[1][:2] + ("nan",) + BARS[1][3:],) + BARS[2:]]
        for rows in bad:
            with self.subTest(rows=rows):
                with self.assertRaises(BacktestError):
                    run_backtest(SOURCE, SCOPE, [rows])
        for page in (None, ()):
            with self.assertRaises(BacktestError):
                run_backtest(SOURCE, SCOPE, [BARS, page])

    def test_cancellation_before_first_request_and_mid_page(self):
        read = []
        def pages():
            read.append("page 1")
            def rows():
                for index, row in enumerate(BARS):
                    read.append(index)
                    yield row
            yield rows()
            self.fail("no later page may be pulled after cancellation")
        with self.assertRaises(BacktestCancelled):
            run_backtest(SOURCE, SCOPE, pages(), cancelled=lambda: True)
        self.assertEqual(read, [])
        with self.assertRaises(BacktestCancelled):
            run_backtest(SOURCE, SCOPE, pages(), cancelled=lambda: 3 in read)
        self.assertEqual(read, ["page 1", 0, 1, 2, 3])

    def test_resource_gate_preserves_original_failure(self):
        too_many = '//@version=6\nstrategy("Resource")\nvar a = array.new_int()\n'
        too_many += ''.join(f'var part{n} = array.new_int(10000, 0)\n' for n in range(10))
        too_many += 'if bar_index == 1\n    a.push(1)\nplot(a.size())\n'
        with self.assertRaisesRegex(PineError, "persistent object graph exceeds 100000 cells"):
            run_backtest(too_many, SCOPE, [BARS[:1], BARS[1:]])

    def test_deep_range_evaluates_past_preview_cap_without_changing_it(self):
        scope = replace(SCOPE, end_ms=4100 * 60_000, closed_at_ms=4100 * 60_000,
                        max_bars=4100)
        bars = tuple((i * 60_000, (i + 1) * 60_000, "10", "10", "10", "10", "10")
                     for i in range(4100))
        assert len(bars) > 4096
        source = """//@version=6
strategy("Late fill")
if bar_index == 4097
    strategy.entry("L", strategy.long)
"""
        first = run_backtest(source, scope, (bars[:4096], bars[4096:]))
        second = run_backtest(source, scope, (bars[:2048], bars[2048:4098], bars[4098:]))
        self.assertEqual(first, second)
        self.assertEqual((first.bars, first.fills, first.closed_trades), (4100, 1, 0))
        with self.assertRaisesRegex(BacktestError, "bounded adapter size"):
            run_backtest(source, scope, (bars,))

    def test_numeric_binding_and_series_identity_are_distinct(self):
        alpha = SOURCE.replace("n += 1", 'n += input.int(1, "Step")')
        candidate = run_backtest(alpha, SCOPE, [BARS])
        changed = run_backtest(alpha, SCOPE, [BARS], inputs={"Step": 2})
        self.assertNotEqual(candidate.input_sha256, changed.input_sha256)
        self.assertNotEqual(candidate.strategy_sha256, changed.strategy_sha256)
        symbol = run_backtest(alpha, replace(SCOPE, symbol="TEST:OTHER"), [BARS])
        self.assertNotEqual(candidate.market_sha256, symbol.market_sha256)

    def test_held_provider_iterators_close_before_cancelled_run_returns(self):
        seen = []
        def rows():
            try:
                for idx, bar in enumerate(BARS):
                    seen.append(idx)
                    yield bar
            finally:
                seen.append("rows closed")
        held_rows = rows()
        def pages():
            try:
                yield held_rows
            finally:
                seen.append("pages closed")
        held_pages = pages()
        samples = []
        with self.assertRaises(BacktestCancelled):
            run_backtest(SOURCE, SCOPE, held_pages,
                         cancelled=lambda: 2 in seen, collect_equity=samples)
        self.assertEqual(seen, [0, 1, 2, "rows closed", "pages closed"])
        self.assertEqual(samples, [])
