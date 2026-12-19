from decimal import Decimal as D
from tempfile import TemporaryDirectory
import unittest

from pine_replay_session import ReplayScript
from pine_replay_checkpoint_store import ReplayCheckpointStore
from pine_runtime import PineError, PineRuntime, Bar
from pine_strategy import PineBroker, PineBrokerError, StrategyConfig
from test_pine_replay_session import MIN, create


def settled(broker, i, o=100, h=102, l=97, c=100):
    result = broker.on_bar_open(i, o, high=h, low=l, close=c)
    broker.on_bar_close(i, c)
    return result


def submit(broker, order_id, direction, qty, mode="cancel", group="x", **prices):
    return broker.order(order_id, direction, qty, oca_name=group,
                        oca_type=f"strategy.oca.{mode}", **prices)


SCRIPT = """//@version=6
strategy("Independent OCA fixture", pyramiding=1, process_orders_on_close=true)
if bar_index == 0
    strategy.entry("L", strategy.long, qty=4)
if bar_index == 1
    strategy.order("stop", strategy.short, 4, stop=95, oca_name="bracket", oca_type=strategy.oca.reduce)
    strategy.order("first", strategy.short, 1.25, limit=102, oca_name="bracket", oca_type=strategy.oca.reduce)
    strategy.order("zeroed", strategy.short, 1.25, limit=104, oca_name="bracket", oca_type=strategy.oca.reduce)
plot(strategy.position_size)
"""
PRICES = [(100,102,97,100), (100,101,99,100), (101,103,99,102), (94,98,91,95)]


class OcaBrokerTests(unittest.TestCase):
    def test_stop_cancel_opposite_when_both_cross_same_bar_sequentially(self):
        b = PineBroker(StrategyConfig(slippage_ticks=2, commission_percent=".1"))
        b.on_bar_open(0, 100)
        submit(b,"upper","long",D("1.5"),stop=102)
        submit(b,"lower","short",D("2.5"),stop=98)
        b.on_bar_close(0,100)
        settled(b,1,100,103,96,101)
        self.assertEqual([(f.order_id,f.price,f.quantity,f.fee,f.phase) for f in b.fills],
                         [("upper",D("102.02"),D("1.5"),D(".153030"),"intrabar")])
        self.assertFalse(b.pending_orders)
        self.assertEqual(b.position_size, D("1.5"))

    def test_short_stop_gap_and_separate_groups_same_name_different_type(self):
        b = PineBroker(StrategyConfig(slippage_ticks=2))
        b.on_bar_open(0,100)
        submit(b,"upper","long",2,stop=107)
        submit(b,"lower","short",2,stop=98)
        submit(b,"target","long",2,mode="reduce",limit=87)
        b.on_bar_close(0,100)
        settled(b,1,95,101,91,100)
        self.assertEqual(b.position_size,-2)
        self.assertEqual((b.fills[0].price,b.fills[0].phase),(D("94.98"),"open"))
        self.assertEqual([p.order.id for p in b.pending_orders],["target"])
        settled(b,2,90,95,85,90)
        self.assertEqual(b.position_size,0)
        self.assertEqual([(t.entry_id,t.exit_id,t.quantity) for t in b.closed_trades],
                         [("lower","target",D(2))])

    def test_fractional_reduce_zero_and_stop_gap_in_pine(self):
        r = PineRuntime(SCRIPT, audit_strategy=True, chart_symbol="X:A", chart_timeframe="1")
        for i, prices in enumerate(PRICES):
            r.step(Bar(i*MIN,(i+1)*MIN,*prices,1))
        self.assertEqual([(f.order_id,f.quantity,f.price,f.phase) for f in r.broker.fills],
                         [("L",D(4),D(100),"close"),("first",D("1.25"),D(102),"intrabar"),
                          ("stop",D("2.75"),D(94),"open")])
        self.assertEqual(r.broker.position_size, 0)
        self.assertFalse(r.broker.pending_orders)

    def test_nearest_barrier_first_and_reduction_continues_on_same_leg(self):
        b = PineBroker(StrategyConfig(process_orders_on_close=True))
        b.on_bar_open(0,100)
        b.entry("L","long",4)
        b.on_bar_close(0,100)
        b.on_bar_open(1,100)
        submit(b,"far","short",4,mode="reduce",limit=104)
        submit(b,"near","short",1.25,mode="reduce",limit=102)
        b.on_bar_close(1,100)
        settled(b,2,101,105,95,100)
        self.assertEqual([(f.order_id,f.quantity,f.price) for f in b.fills[1:]],
                         [("near",D("1.25"),D(102)),("far",D("2.75"),D(104))])
        self.assertEqual(b.position_size, 0)

    def test_same_tick_and_equidistant_priority_rollback_then_retry(self):
        b = PineBroker()
        b.on_bar_open(0,100)
        submit(b,"older","long",1,stop=103)
        submit(b,"other","long",1,stop=104)
        b.on_bar_close(0,100)
        pending = b.pending_orders
        with self.assertRaisesRegex(PineBrokerError,"same-tick or opening-gap"):
            settled(b,1,105,106,104,105)
        self.assertEqual(b.pending_orders,pending)
        self.assertFalse(b.fills)
        settled(b,1,100,104,95,101)
        self.assertEqual([f.order_id for f in b.fills],["older"])
        c = PineBroker()
        c.on_bar_open(0,100)
        submit(c,"older","long",1,stop=102)
        submit(c,"other","short",1,stop=98)
        c.on_bar_close(0,100)
        with self.assertRaisesRegex(PineBrokerError,"equidistant"):
            settled(c,1,100,103,97,100)
        self.assertEqual(len(c.pending_orders), 2)
        self.assertFalse(c.fills)

    def test_unsupported_order_paths_and_no_partial_publish(self):
        b = PineBroker()
        b.on_bar_open(0,100)
        submit(b,"entry","long",1,stop=102)
        with self.assertRaisesRegex(PineBrokerError,"isolated fixed|other order profiles"):
            b.entry("legacy","long")
        with self.assertRaisesRegex(PineBrokerError,"amendment"):
            submit(b,"entry","long",2,stop=104,group="different")
        with self.assertRaisesRegex(PineBrokerError,"marketable"):
            submit(b,"gap","long",2,limit=102)
        with self.assertRaisesRegex(PineBrokerError,"one resting"):
            submit(b,"complex","long",2,limit=99,stop=102)
        submit(b,"oversell","short",2,"none",stop=98)
        b.on_bar_close(0,100)
        with self.assertRaisesRegex(PineBrokerError,"position reversal"):
            settled(b,1,100,103,96,100)
        self.assertEqual(b.position_size,0)
        self.assertFalse(b.fills)
        self.assertFalse(b.closed_trades)
        self.assertEqual(len(b.pending_orders),2)
        b.on_bar_open(1,100,high=101,low=99,close=100)
        self.assertTrue(b.cancel("entry"))
        self.assertFalse(b.cancel("entry"))
        self.assertTrue(b.cancel_all())
        self.assertFalse(b.cancel_all())
        self.assertIsNone(b.on_bar_close(1,100))

    def test_realtime_rejected_and_disk_checkpoint_preserves_pending_group(self):
        bars = tuple(Bar(i*MIN,(i+1)*MIN,*prices,1) for i, prices in enumerate(PRICES))
        with self.assertRaisesRegex(PineError,"realtime"):
            PineRuntime(SCRIPT).step(bars[0],mode="realtime")
        script = ReplayScript("s",SCRIPT)
        with TemporaryDirectory() as tmp:
            with ReplayCheckpointStore(tmp) as store:
                a = create(bars,(script,),checkpoint_store=store,stride=8,max_checkpoints=0)
                a.seek(2)
                a.persist_checkpoint()
                expected = a.seek(4).scripts
            with ReplayCheckpointStore(tmp) as store:
                a = create(bars,(script,),checkpoint_store=store,stride=8,max_checkpoints=0)
                self.assertEqual(a.seek(2).checkpoint_cursor,2)
                self.assertEqual(a.checkpoint_restore_status,("disk",0))
                self.assertEqual(a.seek(4).scripts,expected)
