"""Local named profit/loss offline parity contract; native traces pending."""
from decimal import Decimal as D
from tempfile import TemporaryDirectory
import unittest

from pine_replay_checkpoint_store import ReplayCheckpointStore
from pine_replay_session import ReplayScript
from pine_runtime import Bar, PineError, PineRuntime
from pine_strategy import PineBroker, PineBrokerError, StrategyConfig
from test_pine_replay_session import create

MIN = 60_000


def script(version, direction, exit_args, *, pending=False):
    return f"""//@version={version}
strategy("Relative exits", initial_capital=100000, process_orders_on_close=true)
if bar_index == 0
    strategy.entry("E", strategy.{direction}, qty=4)
if bar_index == {0 if pending else 1}
    strategy.exit("T", "E", qty=2, {exit_args})
plot(strategy.position_size)
"""


def feed(path):
    return tuple(Bar(i*MIN, (i+1)*MIN, *ohlc, 10) for i, ohlc in enumerate(path))


class RelativeExitTests(unittest.TestCase):
    def test_relative_only_uses_filled_entry_and_symbol_tick(self):
        engine = PineRuntime(script(6, "long", "profit=12, loss=8"), symbol_mintick=.25)
        bars = feed([(100,101,99,100),(101,102,100,101),(101,104,100.75,102)])
        for bar in bars[:2]:
            engine.step(bar)
        bracket, = engine.broker.pending_orders
        self.assertEqual((bracket.limit, bracket.stop), (D(103), D(98)))
        engine.step(bars[2])
        trade, = engine.broker.closed_trades
        self.assertEqual((trade.exit_id,trade.exit_price,trade.net_profit,engine.broker.position_size),
                         ("T",D(103),D(6),D(2)))

    def test_versioned_target_pair_and_short_direction(self):
        cases = (
            ("long", "profit=300,limit=106", [(100,104,99,102),(102,108,101,107)], D(103), D(106)),
            ("short","profit=300,limit=94", [(100,101,96,98),(98,99,92,93)], D(97), D(94)),
            ("long","profit=600,limit=103", [(100,104,99,102),(102,108,101,107)], D(103), D(103)),
            ("short","profit=600,limit=97", [(100,101,96,98),(98,99,92,93)], D(97), D(97)),
        )
        for direction, exits, future, v6price, v5price in cases:
            for version, expected in ((5,v5price),(6,v6price)):
                with self.subTest(direction=direction, version=version, exits=exits):
                    runtime = PineRuntime(script(version,direction,exits))
                    for bar in feed([(100,101,99,100)]*2 + future):
                        runtime.step(bar)
                    trade, = runtime.broker.closed_trades
                    self.assertEqual(trade.exit_price, expected)
                    self.assertEqual(trade.exit_reason,"exit_limit")
                    self.assertEqual(trade.quantity,D(2))

    def test_versioned_stop_pair_and_short_direction(self):
        cases = (
            ("long", "loss=300,stop=94", [(100,101,96,98),(98,99,92,93)], D(97), D(94)),
            ("short","loss=300,stop=106", [(100,104,99,102),(102,108,101,107)], D(103), D(106)),
        )
        for direction, exits, future, v6price, v5price in cases:
            for version, expected in ((5,v5price),(6,v6price)):
                runtime = PineRuntime(script(version,direction,exits))
                for bar in feed([(100,101,99,100)]*2 + future):
                    runtime.step(bar)
                trade, = runtime.broker.closed_trades
                self.assertEqual((trade.exit_price,trade.exit_reason),(expected,"exit_stop"))

    def test_pending_and_marketable_and_invalid_relative_do_not_create_orders(self):
        engine = PineRuntime(script(6,"long","profit=300",pending=True))
        with self.assertRaisesRegex(PineError,"filled single entry"):
            engine.step(feed([(100,101,99,100)])[0])
        self.assertEqual(len(engine.broker.fills),0)
        self.assertFalse(engine.broker.pending_orders)
        b = PineBroker(StrategyConfig(process_orders_on_close=True))
        b.on_bar_open(0,100)
        b.entry("E","long")
        b.on_bar_close(0,100)
        b.on_bar_open(1,104)
        b.mark_close(1,104)
        for args,msg in (({"profit":300},"rest"),({"loss":1.5},"whole ticks"),
                         ({"profit":600,"limit":103},"must both rest"),
                         ({"loss":0},"outside")):
            with self.assertRaisesRegex(PineBrokerError,msg):
                b.exit("T","E",**args)
            self.assertFalse(b.pending_orders)

    def test_v5_ignored_pairs_preserve_existing_unfilled_market_bracket(self):
        bars = feed([(100,101,99,100), (100,104,99,102)])
        old = PineRuntime(script(5,"long","limit=103,stop=98",pending=True))
        both = PineRuntime(script(5,"long","limit=103,stop=98,profit=300,loss=200",pending=True))
        for bar in bars:
            old.step(bar)
            both.step(bar)
        self.assertEqual(old.broker.closed_trades,both.broker.closed_trades)
        self.assertEqual(old.broker.fills,both.broker.fills)
        self.assertEqual(len(both.broker.closed_trades),1)

    def test_authenticated_restart_preserves_resolved_bracket_and_gap(self):
        source = script(6,"short","loss=300,stop=108,profit=400")
        bars = feed([(100,101,99,100),(100,101,99,100),(107,108,104,104)])
        scripts = (ReplayScript("S",source),)
        with TemporaryDirectory() as t:
            with ReplayCheckpointStore(t) as store:
                replay=create(bars,scripts,checkpoint_store=store,stride=8,max_checkpoints=0)
                replay.seek(2)
                replay.persist_checkpoint()
                expected=replay.seek(3).scripts
            with ReplayCheckpointStore(t) as store:
                replay=create(bars,scripts,checkpoint_store=store,stride=8,max_checkpoints=0)
                replay.seek(2)
                self.assertEqual(replay.checkpoint_restore_status,("disk",0))
                self.assertEqual(replay.seek(3).scripts,expected)
                trade,=replay._engine[0][1].broker.closed_trades
                self.assertEqual((trade.exit_price,trade.exit_reason),(D(107),"exit_stop"))


if __name__ == "__main__":
    unittest.main()
