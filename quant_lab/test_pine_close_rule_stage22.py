"""Stage 22 offline broker discrimination and trust-boundary checks."""
from dataclasses import replace
from decimal import Decimal as D
import json
import subprocess
import sys
from tempfile import TemporaryDirectory
import unittest

from pine_frontend import compile_pine
from pine_replay_checkpoint_store import ReplayCheckpointStore
from pine_replay_session import ReplayScript
from pine_runtime import PineError, PineRuntime
from pine_strategy import PineBroker, PineBrokerError, StrategyConfig
from runtime_probe.benchmark import environment, example
from runtime_probe.contract import encode, execute
from test_pine_pyramiding_stage21 import SOURCE, PRICES, bars, simple_tick
from test_pine_replay_session import MIN, create


def source(rule="ANY", version=6):
    return (SOURCE.replace("version=6", f"version={version}")
            .replace('pyramiding=2,', f'pyramiding=2, close_entries_rule="{rule}",')
            .replace('strategy.close("linked")', 'strategy.close("linked", qty=1.5)')
            + 'if strategy.closedtrades > 0\n'
              '    log.info(strategy.closedtrades.entry_id(0))\n')


class CloseEntryRuleTests(unittest.TestCase):
    def test_v5_v6_any_attributes_partial_exit_to_named_lot_and_keeps_oldest(self):
        for dialect in (5, 6):
            with self.subTest(dialect=dialect):
                r = PineRuntime(source(version=dialect), audit_strategy=True)
                for i, bar in enumerate(bars()):
                    r.step(bar)
                    if i == 3:
                        self.assertEqual(r.broker.position_entry_id, "older")
                        self.assertEqual(r.broker.position_size, D("2.25"))
                        self.assertEqual(r.broker.position_avg_price, D(231)/D("2.25"))
                b=r.broker
                self.assertEqual([(t.entry_id,t.exit_reason,t.quantity,t.entry_fee,t.exit_fee,t.net_profit)
                                  for t in b.closed_trades], [
                    ("linked", "close", D("1.5"), D(".159"), D(".168"), D("8.673")),
                    ("older", "close_all", D("1.25"), D(".125"), D(".13625"), D("10.98875")),
                    ("linked", "close_all", D("1"), D(".106"), D(".109"), D("2.785")),
                ])
                self.assertEqual(b.position_size, D(0))
                self.assertEqual(b.paid_fees, D(".80325"))
                self.assertEqual(len(b.fills), 4)

    def test_fifo_default_explicit_fifo_and_any_are_distinct(self):
        profiles = [source("FIFO").replace(', close_entries_rule="FIFO"', ""), source("FIFO"), source()]
        ledgers = []
        for script in profiles:
            r = PineRuntime(script)
            for bar in bars():
                r.step(bar)
            ledgers.append(r.broker.closed_trades)
        self.assertEqual(ledgers[0], ledgers[1])
        self.assertEqual([t.entry_id for t in ledgers[0]], ["older", "linked", "linked"])
        self.assertEqual([t.entry_id for t in ledgers[2]], ["linked", "older", "linked"])

    def test_short_full_same_id_consumes_noncontiguous_lots_next_open(self):
        b=PineBroker(StrategyConfig(pyramiding=3,close_entries_rule="ANY"))
        for i,(tag,qty,p) in enumerate((("S",1,100),("hold",2,101),("S","1.5",102))):
            simple_tick(b,i,p)
            self.assertTrue(b.entry(tag,"short",qty))
            b.on_bar_close(i,p)
        simple_tick(b,3,103)
        with self.assertRaisesRegex(PineBrokerError,"partial ANY"):
            b.close("S",1)
        self.assertFalse(b.pending_orders)
        self.assertFalse(b.close("unknown"))
        self.assertTrue(b.close("S",3))
        self.assertEqual(b.pending_orders[0].quantity,D("2.5"))
        b.on_bar_close(3,103)
        self.assertEqual(b.on_bar_open(4,92).price,D(92))
        self.assertEqual([(t.entry_id,t.quantity,t.entry_bar,t.exit_bar) for t in b.closed_trades],
                         [("S",D(1),1,4),("S",D("1.5"),3,4)])
        self.assertEqual((b.position_entry_id,b.position_size,b.position_avg_price),
                         ("hold",D(-2),D(102)))

    def test_invalid_choice_and_unsupported_interactions_fail_closed(self):
        for option in ("true", "7", '"Fifo"', "na"):
            with self.subTest(option=option), self.assertRaisesRegex(PineError,"close_entries_rule"):
                compile_pine(source().replace('"ANY"',option))
        with self.assertRaisesRegex(PineError,"ANY requires"):
            PineRuntime(source().replace("pyramiding=2", "pyramiding=1"))
        r=PineRuntime(source().replace('strategy.close("linked", qty=1.5)',
                                       'strategy.exit("market-only", "linked", stop=98)'))
        for bar in bars()[:3]:
            r.step(bar)
        with self.assertRaisesRegex(PineError,"linked price exits"):
            r.step(bars()[3])
        self.assertFalse(r.broker.closed_trades)

    def test_native_style_id_observation_at_real_worker_entry_point(self):
        req=example(len(PRICES),"historical","events")
        req["script"],req["inputs"]=source(),{}
        req["updates"]=[[i*MIN,(i+1)*MIN,p,p+1,p-1,p,1,True] for i,p in enumerate(PRICES)]
        process=subprocess.run([sys.executable,"-m","runtime_probe.worker"],env=environment(),
                               input=encode(req)+b"\n",capture_output=True,check=True,timeout=15)
        actual=json.loads(process.stdout)
        self.assertTrue(actual["ok"],actual)
        self.assertEqual(actual["output_sha256"],execute(req)["output_sha256"])
        self.assertEqual(actual["events"][3]["strategy"]["post_fill"]["new_closed"][0]["entry_id"],"linked")
        self.assertEqual(actual["events"][4]["strategy"]["post_fill"]["new_closed"][0]["entry_id"],"older")

    def test_exact_any_checkpoint_and_fifo_context_rejection(self):
        script=ReplayScript("close",source())
        with TemporaryDirectory() as tmp:
            with ReplayCheckpointStore(tmp) as store:
                s=create(bars(),(script,),checkpoint_store=store,stride=8,max_checkpoints=0)
                before=s.seek(3).scripts
                s.persist_checkpoint()
                after=s.seek(5).scripts
            with ReplayCheckpointStore(tmp) as store:
                s=create(bars(),(script,),checkpoint_store=store,stride=8,max_checkpoints=0)
                self.assertEqual(s.seek(3).scripts,before)
                self.assertEqual(s.checkpoint_restore_status,("disk",0))
                self.assertEqual(s.seek(5).scripts,after)
                other=create(bars(),(replace(script,source=source("FIFO")),),checkpoint_store=store,
                             stride=8,max_checkpoints=0)
                self.assertNotEqual(other.seek(5).scripts,after)
                self.assertNotEqual(other.checkpoint_restore_status,("disk",0))
