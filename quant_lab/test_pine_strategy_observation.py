import unittest

from pine_runtime import Bar, PineRuntime, PineError
from pine_strategy_evidence import local_observations


SOURCE = """//@version=6
strategy("evidence test", process_orders_on_close=true)
if bar_index == 0
    strategy.entry("L", strategy.long)
if bar_index == 1
    strategy.close("L")
"""


class PineStrategyObservationTest(unittest.TestCase):
    def test_on_close_not_observable_until_next_evaluation(self):
        run = PineRuntime(SOURCE, audit_strategy=True)
        for i, price in enumerate((11, 12, 13)):
            run.step(Bar(i*60000, (i+1)*60000, price, price, price, price, 1))
            r = run.last_strategy_receipt
            obs = local_observations(r, {0:0, 1:60000, 2:120000})
            self.assertEqual((0,0,1)[i], r.evaluation.closed_count)
            self.assertEqual((0,1,1)[i], r.post_fill.closed_count)
            self.assertEqual((("bar",), ("bar","open"), ("bar","closed"))[i], tuple(x.kind for x in obs))
            if i == 2:
                row = obs[-1]
                self.assertEqual(60000, row.fields["exit_time"])
                self.assertEqual(120000, row.timestamp_ms)
                self.assertEqual(1, row.fields["profit"])
                self.assertEqual("L", row.fields["exit_id"])

    def test_disabled_has_no_receipt_and_failure_does_not_advance(self):
        bar = Bar(0,60000,21,21,21,21,1)
        default = PineRuntime(SOURCE)
        default.step(bar)
        self.assertIsNone(default.last_strategy_receipt)
        run = PineRuntime(SOURCE, audit_strategy=True)
        run.step(bar)
        prev = run.last_strategy_receipt
        with self.assertRaises(PineError):
            run.step(Bar(60000,120000,1.003,1.003,1.003,1.003,1))
        self.assertIs(prev,run.last_strategy_receipt)
        run.step(Bar(60000,120000,23,23,23,23,1))
        self.assertEqual(1,len(run.last_strategy_receipt.evaluation.fills))
        self.assertEqual(1,len(run.last_strategy_receipt.post_fill.fills))


    def test_even_trades_uses_realized_net_profit_at_evaluation_time(self):
        script = """strategy("realized counts", process_orders_on_close=true,
    commission_type=strategy.commission.percent, commission_value=0)
if bar_index % 2 == 0
    strategy.entry("L", strategy.long)
else
    strategy.close("L")
plot(strategy.eventrades)
plot(strategy.wintrades)
plot(strategy.losstrades)
plot(strategy.closedtrades)
"""
        for version in (5, 6):
            with self.subTest(version=version):
                run = PineRuntime(f"//@version={version}\n" + script)
                rows = []
                for i, p in enumerate((10, 10, 10, 11, 10, 9, 10)):
                    rows.append(tuple(v for _, v in run.step(
                        Bar(i*60000, (i+1)*60000, p, p, p, p, 1)).plots))
                self.assertEqual(rows, [(0,0,0,0), (0,0,0,0),
                    (1,0,0,1), (1,0,0,1), (1,1,0,2), (1,1,0,2), (1,1,1,3)])
