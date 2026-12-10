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
        script = ReplayScript("ledger", source(rule="ANY"))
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
