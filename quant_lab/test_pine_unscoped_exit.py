"""Local differential tests for unscoped exits in the single-entry profile."""
from decimal import Decimal
import unittest

from pine_runtime import PineError, PineRuntime
from test_pine_relative_exits_stage24 import feed

BARS = feed([(100,101,99,100),(100,103,99,101),(101,106,100,105)])

def source(version, exit_at, from_entry="", pyramiding=1):
    return f"""//@version={version}
strategy("Bracket fixture", pyramiding={pyramiding})
if bar_index == 0
    strategy.entry("L",strategy.long,qty=2)
if bar_index == {exit_at}
    strategy.exit("B"{from_entry},limit=105,stop=95)
plot(strategy.position_size)
"""


class UnscopedExitTests(unittest.TestCase):
    def test_matches_explicit_entry_in_historical_and_replay(self):
        for version in (5,6):
            for exit_at in (0,1):
                for mode in ("historical","replay"):
                    with self.subTest(version=version,exit_at=exit_at,mode=mode):
                        engines=[PineRuntime(source(version,exit_at,arg)) for arg in (
                            ', from_entry="L"', '', ', from_entry=""')]
                        for bar in BARS:
                            charts=[engine.step(bar,mode=mode) for engine in engines]
                            self.assertEqual(charts,[charts[0]]*3)
                            states=[engine.last_strategy_receipt for engine in engines]
                            self.assertEqual(states,[states[0]]*3)
                        trade,=engines[-1].broker.closed_trades
                        self.assertEqual((trade.entry_id,trade.exit_id,trade.quantity,trade.exit_price),
                                         ("L","B",Decimal(2),Decimal(105)))

    def test_flat_exit_remains_unarmed_and_multi_entry_rejects(self):
        for version in (5,6):
            empty=PineRuntime(f'//@version={version}\nstrategy("flat")\nstrategy.exit("unused",limit=105)\n')
            empty.step(BARS[0])
            self.assertEqual(empty.broker.pending_orders,())
            with self.assertRaisesRegex(PineError,"single-entry profile"):
                PineRuntime(source(version,0,pyramiding=2)).step(BARS[0])

    def test_resting_price_entry_keeps_existing_unsupported_bracket_diagnostic(self):
        for version in (5,6):
            for bound_entry in ('', ', from_entry="L"'):
                code=source(version,0,bound_entry).replace('qty=2)', 'qty=2,limit=97)')
                with self.assertRaisesRegex(PineError,"linked to an unfilled price entry"):
                    PineRuntime(code).step(BARS[0])

    def test_pending_reversal_fails_closed_instead_of_assigning_wrong_entry(self):
        code=source(6,9).replace("if bar_index == 9",
            'if bar_index == 1\n    strategy.entry("S",strategy.short,qty=2)')
        runtime=PineRuntime(code)
        runtime.step(BARS[0])
        with self.assertRaisesRegex(PineError,"pending entry transition"):
            runtime.step(BARS[1])
