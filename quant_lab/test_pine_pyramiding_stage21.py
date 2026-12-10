from decimal import Decimal as D
import json
import subprocess
import sys
from tempfile import TemporaryDirectory
import unittest

from pine_replay_session import ReplayScript
from pine_replay_checkpoint_store import ReplayCheckpointStore
from pine_runtime import Bar, PineError, PineRuntime
from pine_strategy import PineBroker, PineBrokerError, StrategyConfig
from runtime_probe.benchmark import environment, example
from runtime_probe.contract import encode, execute
from test_pine_replay_session import MIN, create


SOURCE = """//@version=6
strategy("Market FIFO", pyramiding=2, process_orders_on_close=true, commission_value=0.1)
if bar_index == 0
    strategy.entry("older", strategy.long, qty=1.25)
if bar_index == 1
    strategy.entry("linked", strategy.long, qty=2.5)
if bar_index == 2
    strategy.entry("at-cap", strategy.long, qty=1)
if bar_index == 3
    strategy.close("linked")
if bar_index == 4
    strategy.close_all()
plot(strategy.position_size)
plot(strategy.opentrades)
plot(strategy.position_avg_price)
"""
PRICES = [100,106,110,112,109,108]

def bars():
    return tuple(Bar(i*MIN,(i+1)*MIN,x,x+1,x-1,x,1) for i,x in enumerate(PRICES))

def simple_tick(b,i,price):
    b.on_bar_open(i,price)
    b.mark_close(i,price)


class MarketPyramidingTests(unittest.TestCase):
    def test_fifo_later_id_sizes_one_close_not_two_transactions(self):
        r = PineRuntime(SOURCE, audit_strategy=True)
        for item in bars():
            r.step(item)
        b = r.broker
        self.assertEqual([(x.order_id,x.quantity,x.price) for x in b.fills],
                         [("older",D("1.25"),D(100)),("linked",D("2.5"),D(106)),
                          ("linked",D("2.5"),D(112)),("linked",D("1.25"),D(109))])
        self.assertEqual([(x.entry_id,x.exit_id,x.quantity,x.entry_bar,x.exit_bar,x.net_profit) for x in b.closed_trades],
                         [("older","linked",D("1.25"),0,3,D("14.735")),
                          ("linked","linked",D("1.25"),1,3,D("7.2275")),
                          ("linked","linked",D("1.25"),1,4,D("3.48125"))])
        self.assertEqual(b.paid_fees,D(".80625"))
        self.assertEqual(b.open_trade_count,0)

    def test_next_open_shorts_same_id_close_and_marks(self):
        b = PineBroker(StrategyConfig(pyramiding=3))
        simple_tick(b,0,100)
        b.entry("same","short",2)
        b.on_bar_close(0,100)
        simple_tick(b,1,102)
        b.entry("other","short",1)
        b.on_bar_close(1,102)
        simple_tick(b,2,96)
        b.entry("same","short",1)
        b.on_bar_close(2,96)
        simple_tick(b,3,98)
        self.assertEqual((b.position_size,b.position_avg_price,b.open_trade_count,b.openprofit),
                         (D(-4),D("99.5"),3,D(6)))
        self.assertTrue(b.close("same"))
        self.assertEqual(b.pending_orders[0].quantity,D(3))
        b.on_bar_close(3,98)
        simple_tick(b,4,100)
        self.assertEqual([(x.entry_id,x.exit_bar,x.quantity) for x in b.closed_trades],
                         [("same",4,D(2)),("other",4,D(1))])
        self.assertEqual((b.position_size,b.position_entry_id,b.position_avg_price),(D(-1),"same",D(98)))

    def test_close_all_single_filled_order_and_separate_trade_rows(self):
        b=PineBroker(StrategyConfig(pyramiding=3,process_orders_on_close=True))
        for i,qty in enumerate((1,2,3)):
            simple_tick(b,i,100+i)
            b.entry(f"E{i}","long",qty)
            b.on_bar_close(i,100+i)
        simple_tick(b,3,105)
        self.assertTrue(b.close_all())
        fill=b.on_bar_close(3,105)
        self.assertEqual((fill.quantity,fill.action),(D(6),"close_all"))
        self.assertEqual(len(b.fills),4)
        self.assertEqual([x.entry_id for x in b.closed_trades],["E0","E1","E2"])
        self.assertEqual(b.netprofit,D(22))

    def test_market_only_guards_and_cancel_same_eval(self):
        b=PineBroker(StrategyConfig(pyramiding=2,process_orders_on_close=True))
        simple_tick(b,0,100)
        self.assertTrue(b.entry("first","long"))
        with self.assertRaisesRegex(PineBrokerError,"one uncancelled"):
            b.entry("not queued","long")
        self.assertTrue(b.cancel("first"))
        self.assertTrue(b.entry("actually","long"))
        b.on_bar_close(0,100)
        simple_tick(b,1,101)
        for f,msg in [(lambda:b.entry("S","short"),"reversal"),
                      (lambda:b.entry("L","long",limit=90),"market entries"),
                      (lambda:b.exit("TX","actually",limit=110),"linked price exits"),
                      (lambda:b.order("X","short",limit=115),"isolated")]:
            with self.subTest(msg=msg),self.assertRaisesRegex(PineBrokerError,msg):
                f()
        self.assertEqual(b.position_entry_id,"actually")
        self.assertFalse(b.pending_orders)
        simple=SOURCE.replace("pyramiding=2","pyramiding=9")
        with self.assertRaisesRegex(PineError,"integer in 0..8"):
            PineRuntime(simple)

    def test_real_stdio_wire_and_negative_transaction(self):
        req=example(len(PRICES),"historical","events")
        req["script"],req["inputs"]=SOURCE,{}
        req["updates"]=[[i*MIN,(i+1)*MIN,p,p+1,p-1,p,1,True] for i,p in enumerate(PRICES)]
        invalid=dict(req,script=SOURCE.replace('strategy.close("linked")',
                       'strategy.exit("tail","linked",trail_price=125,trail_offset=800)'))
        process=subprocess.run([sys.executable,"-m","runtime_probe.worker"],env=environment(),
                               input=encode(invalid)+b"\n"+encode(req)+b"\n",
                               capture_output=True,check=True,timeout=10)
        denied,result=map(json.loads,process.stdout.splitlines())
        self.assertFalse(denied["ok"])
        self.assertNotIn("events",denied)
        self.assertEqual((denied["error"]["phase"],denied["error"]["update_index"]),("execution",3))
        self.assertTrue(result["ok"],result)
        self.assertEqual(result["output_sha256"],execute(req)["output_sha256"])
        event=result["events"][3]["strategy"]["post_fill"]
        self.assertEqual([x["entry_id"] for x in event["new_closed"]],["older","linked"])
        self.assertEqual(len(event["fills"]),1)

    def test_disk_checkpoint_preserves_two_lots_and_fifo_receipts(self):
        scripts=(ReplayScript("fifo",SOURCE),)
        with TemporaryDirectory() as tmp:
            with ReplayCheckpointStore(tmp) as store:
                s=create(bars(),scripts,checkpoint_store=store,stride=8,max_checkpoints=0)
                before=s.seek(3).scripts
                s.persist_checkpoint()
                after=s.seek(5).scripts
            with ReplayCheckpointStore(tmp) as store:
                s=create(bars(),scripts,checkpoint_store=store,stride=8,max_checkpoints=0)
                self.assertEqual(s.seek(3).scripts,before)
                self.assertEqual(s.checkpoint_restore_status,("disk",0))
                self.assertEqual(s.seek(5).scripts,after)
