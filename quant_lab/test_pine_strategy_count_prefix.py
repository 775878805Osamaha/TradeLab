# Exact signed counts must track the private ledger, not speculate on fills.
import unittest
from unittest.mock import patch

from history_engine.backtest import _HistoricalLedger
from pine_frontend import PineError
from pine_replay_checkpoint import capture, restore
from pine_runtime import Bar, PineRuntime
from pine_strategy import ClosedTrade, Fill, PineBroker


PROBE = '''//@version=6
strategy("Classified closes", process_orders_on_close=true)
if bar_index % 2 == 0
    strategy.entry("E", strategy.long, qty=1)
else
    strategy.close("E")
plot(strategy.wintrades)
plot(strategy.losstrades)
plot(strategy.eventrades)
plot(strategy.wintrades[1])
plot(strategy.losstrades[1])
plot(strategy.eventrades[1])
'''


def candle(i, price=None):
    if price is None:
        price = 10 if not (i % 2) else 10 + (1, -1, 0)[(i // 2) % 3]
    time = i * 60_000
    return Bar(time, time + 60_000, price, price, price, price, 1)


def values(out):
    return tuple(value for _, value in out.plots)


def oracle(runtime):
    ledger = runtime.broker.closed_trades
    return tuple(sum(check(row.net_profit) for row in ledger)
                 for check in (lambda p: p > 0, lambda p: p < 0, lambda p: p == 0))


class StrategyCountPrefix(unittest.TestCase):
    def test_classifies_each_close_once_with_normal_and_compact_ledgers(self):
        original = PineBroker.closed_trade_at
        classifications = []
        def observe(owner, index):
            classifications.append(index)
            return original(owner, index)

        for compact, bars in ((False, 80), (True, 400), (True, 800)):
            with self.subTest(compact=compact, bars=bars):
                vm = PineRuntime(PROBE)
                if compact:
                    vm.broker._fills = _HistoricalLedger(Fill)
                    vm.broker._closed = _HistoricalLedger(ClosedTrade)
                classifications.clear()
                prev = (None,) * 3
                with patch.object(PineBroker, "closed_trade_at", observe):
                    for i in range(bars):
                        curr = oracle(vm)
                        self.assertEqual(values(vm.step(candle(i))), curr + prev)
                        prev = curr
                self.assertEqual(classifications, list(range((bars - 1) // 2)))

    def test_failed_step_after_count_read_does_not_publish_prefix_or_trades(self):
        source = PROBE + 'if bar_index == 3 and close < 9\n    runtime.error("reject")\n'
        vm = PineRuntime(source)
        for i in range(3):
            vm.step(candle(i))
        self.assertEqual(oracle(vm), (1, 0, 0))
        prefix, broker = vm._strategy_count_prefix, vm.broker
        with self.assertRaisesRegex(PineError, "reject"):
            vm.step(candle(3, 8))
        self.assertIs(vm._strategy_count_prefix, prefix)
        self.assertIs(vm.broker, broker)
        self.assertEqual(vm.count, 3)
        self.assertEqual(values(vm.step(candle(3))), (1, 0, 0, 1, 0, 0))
        self.assertEqual(oracle(vm), (1, 1, 0))

    def test_durable_restore_cold_rebuild_once_with_unchanged_broker_protocol(self):
        vm = PineRuntime(PROBE, audit_strategy=True)
        for i in range(8):
            vm.chart_meta["chart.right_visible_bar_time"] = candle(i).time
            row = vm.step(candle(i), mode="replay")
        data = capture(8, (("count", vm),), (("count", row, vm.last_strategy_receipt),))
        resumed = PineRuntime(PROBE, audit_strategy=True)
        restore(data, 8, (("count", resumed),), candle(7))
        self.assertIsNone(resumed._strategy_count_prefix)
        points = []
        direct = PineBroker.closed_trade_at
        def observe(owner, index):
            points.append(index)
            return direct(owner, index)
        for i in range(8, 12):
            expected = vm.step(candle(i), mode="replay")
            with patch.object(PineBroker, "closed_trade_at", observe):
                self.assertEqual(resumed.step(candle(i), mode="replay"), expected)
            self.assertEqual(resumed.last_strategy_receipt, vm.last_strategy_receipt)
        self.assertEqual(points, list(range(5)))

    def test_custom_broker_still_uses_its_public_ledger_not_the_private_cache(self):
        class CustomBroker(PineBroker):
            @property
            def closed_trades(self):
                return ()
        vm = PineRuntime(PROBE)
        vm.broker = CustomBroker(vm.broker.config)
        for i in range(6):
            prev = (0, 0, 0) if i else (None, None, None)
            self.assertEqual(values(vm.step(candle(i))), (0, 0, 0) + prev)
        self.assertGreater(vm.broker.closed_trade_count, 0)
        self.assertIsNone(vm._strategy_count_prefix)
