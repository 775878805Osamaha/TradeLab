"""Document-scoped, offline bracket verification; no native receipts."""
from decimal import Decimal as D
from tempfile import TemporaryDirectory
import unittest

from pine_replay_checkpoint_store import ReplayCheckpointStore
from pine_replay_session import ReplayScript
from pine_runtime import Bar, PineRuntime
from pine_strategy import PineBroker, PineBrokerError, StrategyConfig
from test_pine_replay_session import create


def source(side, *, version=6, verify=2):
    target, stop = (102, 98) if side == "long" else (98,102)
    return f"""//@version={version}
strategy("Verified exit", backtest_fill_limits_assumption={verify})
if bar_index == 0
    strategy.entry("E", strategy.{side}, qty=4)
if bar_index == 1
    strategy.exit("B", "E", qty=1.5, stop={stop}, limit={target})
plot(strategy.position_size)
"""


def feed(*path):
    return tuple(Bar(i*60_000, (i+1)*60_000, *ohlc, 10) for i, ohlc in enumerate(path))


class VerifiedBracketTests(unittest.TestCase):
    def test_touch_and_one_favorable_tick_do_not_fill_v5_v6_long_short(self):
        for version in (5,6):
            for side in ("long","short"):
                with self.subTest(version=version, side=side):
                    start = [(100,101,99,100)]*2
                    steps = [(101,102,100,101),(101,102.25,100,101),(101,102.5,100,101)] if side=="long" else [
                        (99,100,98,99),(99,100,97.75,99),(99,100,97.5,99)]
                    for verify, expected in ((2,4),(0,2)):
                        r=PineRuntime(source(side,version=version,verify=verify),symbol_mintick=.25)
                        for i,b in enumerate(feed(*(start+steps))):
                            r.step(b)
                            self.assertEqual(len(r.broker.closed_trades), int(i>=expected))
                        trade,=r.broker.closed_trades
                        self.assertEqual((trade.exit_bar, trade.exit_reason,trade.exit_price,trade.quantity),
                                         (expected,"exit_limit",D(102 if side=="long" else 98),D("1.5")))
                        self.assertEqual(abs(r.broker.position_size),D("2.5"))

    def test_stop_can_win_when_limit_price_touched_first_but_not_verified(self):
        bars=feed((100,101,99,100),(100,101,99,100),(100,102.25,96,99))
        for verify, reason in ((0,"exit_limit"),(2,"exit_stop")):
            r=PineRuntime(source("long",verify=verify),symbol_mintick=.25)
            for bar in bars:
                r.step(bar)
            row,=r.broker.closed_trades
            self.assertEqual((row.exit_reason, row.exit_price),(reason,D(102 if verify==0 else 98)))

    def test_verified_limit_not_eligible_at_open_until_penetration(self):
        r=PineRuntime(source("long"),symbol_mintick=.25)
        for b in feed((100,101,99,100),(100,101,99,100),(102.25,102.5,100,101)):
            r.step(b)
        fill=r.broker.fills[-1]
        self.assertEqual((fill.filled_bar, fill.price, fill.phase),(2,D(102),"intrabar"))

    def test_verified_open_gap_and_equidistant_opposed_legs_fail_without_mutation(self):
        b=PineBroker(StrategyConfig(tick_size=".25",limit_verification_ticks=2))
        b.on_bar_open(0,100)
        b.entry("E","long",4)
        b.on_bar_close(0,100)
        b.on_bar_open(1,100)
        b.mark_close(1,100)
        self.assertTrue(b.exit("B","E",stop=98,limit=102,qty=1.5))
        b.on_bar_close(1,100)
        before=b.snapshot(0,0)
        with self.assertRaisesRegex(PineBrokerError,"opening print"):
            b.on_bar_open(2,103,high=104,low=100,close=102)
        self.assertEqual(b.snapshot(0,0),before)
        with self.assertRaisesRegex(PineBrokerError,"equidistant"):
            b.on_bar_open(2,100,high=103,low=97,close=101)
        self.assertEqual(b.snapshot(0,0),before)
        b.on_bar_open(2,100,high=102.5,low=96,close=101)
        self.assertEqual(b.closed_trades[0].exit_price,D(102))

    def test_invalid_placement_preserves_existing_verified_bracket(self):
        b=PineBroker(StrategyConfig(tick_size=".25",limit_verification_ticks=2))
        b.on_bar_open(0,100)
        b.entry("E","long")
        with self.assertRaisesRegex(PineBrokerError,"filled entry"):
            b.exit("B","E",limit=102)
        b.on_bar_close(0,100)
        b.on_bar_open(1,100)
        self.assertTrue(b.exit("B","E",limit=102))
        for args in (dict(limit=99),dict(limit=103,stop=101)):
            before=b.pending_orders
            with self.assertRaisesRegex(PineBrokerError,"resting"):
                b.exit("B","E",**args)
            self.assertEqual(b.pending_orders,before)

    def test_authenticated_restart_persists_pending_levels_and_verification(self):
        bars=feed((100,101,99,100),(100,101,99,100),(101,102,100,101),(101,102.5,100,101))
        # Declare the actual symbol tick explicitly; 50 ticks = 0.5.
        scripts=(ReplayScript("S",source("long",verify=50),{"symbol_mintick":.01}),)
        with TemporaryDirectory() as directory:
            with ReplayCheckpointStore(directory) as store:
                r=create(bars,scripts,checkpoint_store=store,stride=8,max_checkpoints=0)
                r.seek(2)
                r.persist_checkpoint()
                ordinary=r.seek(4).scripts
            with ReplayCheckpointStore(directory) as store:
                r=create(bars,scripts,checkpoint_store=store,stride=8,max_checkpoints=0)
                r.seek(2)
                self.assertEqual(r.checkpoint_restore_status,("disk",0))
                self.assertEqual(r.seek(4).scripts,ordinary)
                row,=r._engine[0][1].broker.closed_trades
                self.assertEqual((row.exit_bar,row.exit_price,row.quantity),(3,D(102),D("1.5")))


if __name__ == "__main__":
    unittest.main()
