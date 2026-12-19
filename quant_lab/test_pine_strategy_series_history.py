# Broker history retains the evaluated bar, never the later fill snapshot.
import unittest

from pine_frontend import PineError
from pine_replay_checkpoint import capture, restore
from pine_runtime import Bar, PineRuntime


def candle(i):
    price = 10 + i * 2
    return Bar(i * 60_000, (i + 1) * 60_000, price, price + 2, price - 1, price + 1, 1)


def values(out):
    return tuple(value for _, value in out.plots)


def program(version, on_close):
    return f'''//@version={version}
strategy("Broker histories", process_orders_on_close={str(on_close).lower()})
float pos = strategy.position_size
float avg = strategy.position_avg_price
int closed = strategy.closedtrades
int wins = strategy.wintrades
int offset = (bar_index % 2) + 1
getPrior() =>
    strategy.position_size[1]
if bar_index == 0
    strategy.entry("E", strategy.long, qty=2)
if bar_index == 1
    strategy.close("E")
plot(strategy.position_size[0])
plot(strategy.position_size[1])
plot(pos[1])
plot(bar_index > 0 ? strategy.position_size[offset] : na)
plot(bar_index > 0 ? pos[offset] : na)
plot(bar_index >= 2 ? getPrior() : na)
plot(strategy.closedtrades[1])
plot(closed[1])
plot(strategy.wintrades[1])
plot(wins[1])
plot(bar_index >= 2 ? strategy.position_avg_price[1] : na)
plot(bar_index >= 2 ? avg[1] : na)
'''


class PineStrategySeriesHistory(unittest.TestCase):
    def test_alias_dynamic_offset_late_function_and_close_order_boundary(self):
        expected_core = (
            (0, None, None, None, None, None, None, None, None, None),
            (2, 0, 0, None, None, None, 0, 0, 0, 0),
            (0, 2, 2, 2, 2, 2, 0, 0, 0, 0),
            (0, 0, 0, 2, 2, 0, 1, 1, 1, 1),
        )
        for version in (5, 6):
            for on_close in (False, True):
                with self.subTest(version=version, on_close=on_close):
                    code = program(version, on_close)
                    vm = PineRuntime(code, audit_strategy=True)
                    for i, expected_row in enumerate(expected_core):
                        previous_avg = (11 if on_close else 12) if i == 2 else None
                        self.assertEqual(values(vm.step(candle(i))), expected_row + (previous_avg,) * 2)
                        receipt = vm.last_strategy_receipt
                        if i == 0 and on_close:
                            self.assertIsNone(receipt.evaluation.position)
                            self.assertEqual(receipt.post_fill.position.quantity_signed, 2)
                    self.assertEqual(tuple(vm.history["strategy.position_size"]), (0, 2, 0, 0))
                    self.assertEqual(vm.history["strategy.position_size"].maxlen, 5000)
                    self.assertTrue(all(type(x) is int for x in vm.history["strategy.wintrades"]))

    def test_checkpoint_roundtrip_keeps_exact_replay_prefix(self):
        code = program(6, True)
        first = PineRuntime(code, audit_strategy=True)
        first.step(candle(0), mode="replay")
        first.chart_meta["chart.right_visible_bar_time"] = candle(1).time
        output = first.step(candle(1), mode="replay")
        checkpoint = capture(2, (("strategy", first),),
                             (("strategy", output, first.last_strategy_receipt),))
        resumed = PineRuntime(code, audit_strategy=True)
        restore(checkpoint, 2, (("strategy", resumed),), candle(1))
        for i in (2, 3):
            self.assertEqual(first.step(candle(i), mode="replay"), resumed.step(candle(i), mode="replay"))
            self.assertEqual(first.last_strategy_receipt, resumed.last_strategy_receipt)

    def test_no_effect_on_unavailable_margin_profile_or_on_indicator_broker_access(self):
        code = '''//@version=6
strategy("No qualified margin")
plot(bar_index == 0 ? 0.0 : strategy.margin_liquidation_price[1])
'''
        vm = PineRuntime(code)
        self.assertEqual(values(vm.step(candle(0))), (0.0,))
        with self.assertRaisesRegex(PineError, "explicit offline profile"):
            vm.step(candle(1))
        self.assertEqual(vm.count, 1)
        no_broker = PineRuntime('//@version=6\nindicator("No broker")\nplot(strategy.position_size[1])')
        with self.assertRaisesRegex(PineError, "strategy state unavailable"):
            no_broker.step(candle(0))
