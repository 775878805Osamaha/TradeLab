"""Stage 23 offline checks for documented Pine v5/v6 indexed trade observations."""
from tempfile import TemporaryDirectory
import unittest

from pine_frontend import compile_pine
from pine_replay_checkpoint_store import ReplayCheckpointStore
from pine_replay_session import ReplayScript
from pine_runtime import PineError, PineRuntime
from pine_trade_ledger_stage23_probe import source as native_probe
from test_pine_pyramiding_stage21 import SOURCE, bars
from test_pine_replay_session import create


WITNESS = """
plot(strategy.opentrades.size(0), "q0")
plot(strategy.opentrades.size(trade_num=1), "q1")
plot(strategy.opentrades.entry_price(0), "p0")
plot(strategy.opentrades.entry_price(1), "p1")
plot(strategy.opentrades.entry_bar_index(0), "bar0")
plot(strategy.opentrades.entry_bar_index(1), "bar1")
plot(strategy.opentrades.commission(0), "fee0")
plot(strategy.opentrades.commission(1), "fee1")
plot(strategy.opentrades.size(-1), "negative")
plot(strategy.opentrades.size(strategy.opentrades), "outside")
plot(strategy.closedtrades.size(0), "cq0")
plot(strategy.closedtrades.size(1), "cq1")
plot(strategy.closedtrades.commission(0), "cf0")
plot(strategy.closedtrades.commission(1), "cf1")
if strategy.opentrades > 0
    log.info(strategy.opentrades.entry_id(0))
if strategy.closedtrades > 0
    log.info(strategy.closedtrades.exit_id(0))
"""


PROFIT_WITNESS = """
plot(strategy.opentrades.profit(0), "open0")
plot(strategy.opentrades.profit_percent(trade_num=0), "openPct0")
plot(strategy.opentrades.profit(1), "open1")
plot(strategy.closedtrades.profit(0), "closed0")
plot(strategy.closedtrades.profit_percent(0), "closedPct0")
plot(strategy.closedtrades.profit(1), "closed1")
plot(strategy.closedtrades.profit_percent(1), "closedPct1")
plot(strategy.netprofit_percent, "netPct")
plot(strategy.openprofit_percent, "openPct")
"""

def source(version=6, rule="FIFO", side="long"):
    return (SOURCE.replace("version=6", f"version={version}")
            .replace("strategy.long", f"strategy.{side}")
            .replace("pyramiding=2,", f'pyramiding=2, close_entries_rule="{rule}",')
            .replace('strategy.close("linked")', 'strategy.close("linked", qty=1.5)')
            + WITNESS)


class TradeLedgerTests(unittest.TestCase):
    def test_both_versions_both_sides_and_close_rules(self):
        for version in 5, 6:
            for side, sign in (("long", 1), ("short", -1)):
                for rule in ("FIFO", "ANY"):
                    with self.subTest(version=version, side=side, rule=rule):
                        r = PineRuntime(source(version, rule, side))
                        events = [r.step(b) for b in bars()]
                        result = [dict(e.plots) for e in events]
                        self.assertIsNone(result[0]["q0"])  # same-close fill occurs after calculation
                        for field, expected in {
                            "q0": 1.25*sign, "q1": 2.5*sign, "p0": 100, "p1": 106,
                            "bar0": 0, "bar1": 1, "fee0": .125, "fee1": .265,
                            "negative": None, "outside": None, "cq0": None, "cf0": None,
                        }.items():
                            self.assertEqual(result[2][field], expected, field)
                        # The open index shifts only when a lot has been fully closed.
                        vals = result[4]
                        if rule == "FIFO":
                            self.assertEqual((vals["q0"], vals["q1"], vals["p0"], vals["bar0"]),
                                             (2.25*sign, None, 106, 1))
                            self.assertEqual((vals["cq0"], vals["cf0"], vals["cq1"], vals["cf1"]),
                                             (1.25*sign, .265, .25*sign, .0545))
                            self.assertEqual(r.broker.closed_trade_at(0).entry_id, "older")
                        else:
                            self.assertEqual((vals["q0"], vals["q1"], vals["p0"], vals["bar0"]),
                                             (1.25*sign, sign, 100, 0))
                            self.assertEqual((vals["cq0"], vals["cf0"], vals["cq1"]),
                                             (1.5*sign, .327, None))
                            self.assertEqual(r.broker.closed_trade_at(0).entry_id, "linked")
                        self.assertIsNone(r.broker.open_trade_at(0))
                        self.assertIsNone(r.broker.closed_trade_at(-1))
                        self.assertEqual(r.broker.closed_trade_at(0).exit_id, "linked")

    def test_profit_outputs_use_ledger_notional_and_realized_equity(self):
        for version in 5, 6:
            for side, sign in (("long", 1), ("short", -1)):
                with self.subTest(version=version, side=side):
                    runtime = PineRuntime(source(version, side=side) + PROFIT_WITNESS)
                    results = [dict(runtime.step(bar).plots) for bar in bars()]
                    self.assertIsNone(results[0]["open0"])
                    self.assertIsNone(results[0]["openPct0"])
                    self.assertIsNone(results[0]["closedPct0"])
                    self.assertEqual(results[0]["netPct"], 0)
                    self.assertEqual(results[0]["openPct"], 0)
                    before = results[2]
                    pnl0 = 12.5*sign - .125
                    pnl1 = 10*sign - .265
                    self.assertAlmostEqual(before["open0"], pnl0)
                    self.assertAlmostEqual(before["openPct0"], pnl0/125*100)
                    self.assertAlmostEqual(before["open1"], pnl1)
                    self.assertAlmostEqual(before["openPct"], (pnl0+pnl1)/1000)
                    self.assertIsNone(before["closed0"])
                    self.assertIsNone(before["closedPct0"])
                    after = results[4]
                    closed0 = 15*sign - .265
                    closed1 = 1.5*sign - .0545
                    remaining = 6.75*sign - .2385
                    self.assertAlmostEqual(after["closed0"], closed0)
                    self.assertAlmostEqual(after["closed1"], closed1)
                    self.assertAlmostEqual(after["closedPct0"], closed0/125*100)
                    self.assertAlmostEqual(after["closedPct1"], closed1/26.5*100)
                    self.assertAlmostEqual(after["open0"], remaining)
                    self.assertAlmostEqual(after["openPct0"], remaining/(106*2.25)*100)
                    self.assertAlmostEqual(after["netPct"], (closed0+closed1)/1000)
                    self.assertAlmostEqual(after["openPct"], remaining/(100000+closed0+closed1)*100)

    def test_profit_percentage_uses_contract_multiplier_and_guards_zero_equity(self):
        from decimal import Decimal
        from pine_strategy import PineBroker, StrategyConfig

        b = PineBroker(StrategyConfig(initial_capital=200, point_value=2,
                                      process_orders_on_close=True))
        b.on_bar_open(0, 100)
        b.mark_close(0, 100)
        b.entry("short", "short", qty=1)
        b.on_bar_close(0, 100)
        b.on_bar_open(1, 200)
        b.mark_close(1, 200)
        self.assertEqual(b.trade_profit_percent(b.open_trade_at(0)), Decimal("-100"))
        b.close("short")
        b.on_bar_close(1, 200)
        self.assertEqual(b.trade_profit_percent(b.closed_trade_at(0)), Decimal("-100"))
        self.assertEqual(b.netprofit_percent, Decimal("-100"))
        self.assertIsNone(b.openprofit_percent)

    def test_na_series_index_and_bad_argument_rejection(self):
        safe = SOURCE + 'int index = na\nplot(strategy.opentrades.size(index))\n'
        self.assertIsNone(PineRuntime(safe).step(bars()[0]).plots[-1][1])
        for expr in ("1.0", "true", '"0"'):
            with self.subTest(expr=expr), self.assertRaisesRegex(PineError, "must be an integer"):
                PineRuntime(SOURCE + f'plot(strategy.opentrades.size({expr}))\n').step(bars()[0])
        self.assertRaises(PineError, lambda: PineRuntime(SOURCE + 'plot(strategy.opentrades.size())\n').step(bars()[0]))
        with self.assertRaisesRegex(PineError, "strategy"):
            compile_pine('//@version=6\nindicator("No broker")\nplot(strategy.opentrades.size(0))')
        with self.assertRaisesRegex(PineError, "unsupported"):
            compile_pine(SOURCE + 'plot(strategy.opentrades.exit_price(0))\n')

    def test_signed_single_position_view_is_read_only(self):
        r = PineRuntime(source(side="short").replace('pyramiding=2', 'pyramiding=1'))
        r.step(bars()[0])
        trade = r.broker.open_trade_at(0)
        self.assertEqual((trade.entry_id, trade.quantity_signed), ("older", -1.25))
        with self.assertRaises(AttributeError):
            trade.entry_id = "corrupted"
        self.assertEqual(r.broker.position_entry_id, "older")

    def test_native_observation_probe_compiles_in_both_dialects(self):
        for version in (5,6):
            for cap in range(2,9):
                for rule in ("FIFO","ANY"):
                    with self.subTest(version=version,cap=cap,rule=rule):
                        compile_pine(native_probe(version,cap,rule))

    def test_binary_checkpoint_preserves_rows_and_ids_after_resume(self):
        script = ReplayScript("ledger", source(rule="ANY") + PROFIT_WITNESS)
        with TemporaryDirectory() as tmp:
            with ReplayCheckpointStore(tmp) as store:
                r = create(bars(), (script,), checkpoint_store=store, stride=8, max_checkpoints=0)
                first = r.seek(3).scripts
                r.persist_checkpoint()
                last = r.seek(5).scripts
            with ReplayCheckpointStore(tmp) as store:
                r = create(bars(), (script,), checkpoint_store=store, stride=8, max_checkpoints=0)
                self.assertEqual(r.seek(3).scripts, first)
                self.assertEqual(r.checkpoint_restore_status, ("disk", 0))
                self.assertEqual(r.seek(5).scripts, last)
