"""Global direction policy, tested through the offline Pine emulator."""
import unittest

from pine_frontend import PineError
from pine_runtime import Bar, PineRuntime


def run(version, body, options="", mode="historical", count=6):
    header = f'//@version={version}\nstrategy("Risk witness"{options})\n'
    runtime = PineRuntime(header + body)
    outs = []
    for i in range(count):
        price = 100 + i
        row = runtime.step(Bar(i * 60_000, (i + 1) * 60_000, price, price, price, price, 1),
                           mode=mode)
        outs.append(float(row.plots[0][1]))
    return outs, runtime.broker.closed_trades


class EntryDirectionTests(unittest.TestCase):
    def test_global_long_policy_ignores_initial_short_and_closes_without_reversal(self):
        script = """
if bar_index == 0 or bar_index == 3
    strategy.entry("S", strategy.short, qty=1)
if bar_index == 1
    strategy.entry("L", strategy.long, qty=2)
strategy.risk.allow_entry_in(value=strategy.direction.long)
plot(strategy.position_size)
"""
        for version in (5, 6):
            for mode in ("historical", "replay"):
                with self.subTest(version=version, mode=mode):
                    series, trades = run(version, script, mode=mode)
                    self.assertEqual(series, [0, 0, 2, 2, 0, 0])
                    self.assertEqual(len(trades), 1)
                    trade = trades[0]
                    self.assertEqual((trade.entry_id, trade.exit_id, trade.entry_bar, trade.exit_bar),
                                     ("L", "S", 2, 4))
                    self.assertEqual((float(trade.quantity), float(trade.net_profit)), (2, 4))

    def test_short_direction_closes_all_pyramid_lots_at_next_open(self):
        script = """
strategy.risk.allow_entry_in(strategy.direction.short)
if bar_index == 0
    strategy.entry("S1", strategy.short, qty=2)
if bar_index == 1
    strategy.entry("S2", strategy.short, qty=3)
if bar_index == 2
    strategy.entry("L", strategy.long, qty=1)
plot(strategy.position_size)
"""
        series, trades = run(6, script, options=", pyramiding=2")
        self.assertEqual(series, [0, -2, -5, 0, 0, 0])
        self.assertEqual([(t.entry_id, t.exit_id, int(t.quantity)) for t in trades],
                         [("S1", "L", 2), ("S2", "L", 3)])

    def test_generic_order_is_not_blocked_by_entry_only_policy(self):
        script = """
strategy.risk.allow_entry_in(strategy.direction.long)
if bar_index == 0
    strategy.order("S", strategy.short, qty=1, limit=101)
plot(strategy.position_size)
"""
        series, _ = run(6, script)
        self.assertEqual(series, [0, -1, -1, -1, -1, -1])

    def test_explicit_all_keeps_standard_reversal(self):
        script = """
if bar_index == 0
    strategy.entry("L", strategy.long, qty=2)
if bar_index == 2
    strategy.entry("S", strategy.short, qty=1)
plot(strategy.position_size)
"""
        self.assertEqual(run(6, script), run(6, "strategy.risk.allow_entry_in(strategy.direction.all)\n" + script))
        self.assertEqual(run(6, script)[0], [0, 2, 2, -1, -1, -1])

    def test_rejects_conditional_duplicate_or_unqualified_price_configuration(self):
        for config, problem in (
            ("if barstate.isfirst\n    strategy.risk.allow_entry_in(strategy.direction.long)", "standalone global"),
            ("strategy.risk.allow_entry_in(strategy.direction.long)\nstrategy.risk.allow_entry_in(strategy.direction.short)",
             "at most one global"),
            ('strategy.risk.allow_entry_in("long")', "requires strategy.direction.all"),
            ('strategy.risk.allow_entry_in(strategy.direction.long)\nstrategy.entry("S", strategy.short, limit=90)',
             "opposite-direction price entries"),
        ):
            with self.subTest(config=config), self.assertRaisesRegex(PineError, problem):
                run(6, config + "\nplot(strategy.position_size)")


if __name__ == "__main__":
    unittest.main()
