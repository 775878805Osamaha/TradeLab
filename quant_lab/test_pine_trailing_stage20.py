from decimal import Decimal as D
from tempfile import TemporaryDirectory
import unittest

from pine_replay_session import ReplayScript
from pine_replay_checkpoint_store import ReplayCheckpointStore
from pine_runtime import Bar, PineError, PineRuntime
from pine_strategy import PineBroker, PineBrokerError, StrategyConfig
from test_pine_replay_session import MIN, create


def bar(b, i, o=100, h=101, l=99, c=100):
    fill = b.on_bar_open(i, o, high=h, low=l, close=c)
    b.mark_close(i,c)
    return fill


def open_position(b, side="long"):
    bar(b,0)
    b.entry("E",side,qty=2)
    b.on_bar_close(0,100)
    bar(b,1)


SRC = """//@version=6
strategy("Trailing independent", pyramiding=1, process_orders_on_close=true)
if bar_index == 0
    strategy.entry("E",strategy.short,qty=2)
if bar_index == 1
    strategy.exit("T","E",qty=1.5,trail_points=400,trail_offset=800)
plot(strategy.position_size)
"""
BARS = [(100,101,99,100),(100,101,99,100),(100,102,95,96),
        (96,98,93,95),(95,103,93,102)]


class TrailingExitTests(unittest.TestCase):
    def test_long_activation_waits_and_partial_exit_ratchets_before_cross(self):
        b = PineBroker(StrategyConfig(process_orders_on_close=True, slippage_ticks=3,
                                      commission_percent=".1"))
        open_position(b)
        b.exit("T","E",qty=1.25,trail_price=103,trail_offset=500)
        b.on_bar_close(1,100)
        bar(b,2,100,102,96,100)
        self.assertIsNone(b.pending_orders[0].best)
        b.on_bar_close(2,100)
        bar(b,3,102,106,101,104)
        self.assertEqual(b.pending_orders[0].best,D(106))
        b.on_bar_close(3,104)
        got=bar(b,4,104,108,99,101)
        self.assertEqual((got.phase,got.price,got.quantity),( "intrabar",D("102.97"),D("1.25")))
        self.assertEqual(b.position_size,D(".75"))
        self.assertFalse(b.pending_orders)
        self.assertEqual(b.closed_trades[0].exit_reason,"exit_trailing")

    def test_short_points_multiple_bars_disk_roundtrip(self):
        bars=tuple(Bar(i*MIN,(i+1)*MIN,*v,1) for i,v in enumerate(BARS))
        r=PineRuntime(SRC)
        for item in bars:
            r.step(item)
        self.assertEqual([(f.action,f.price,f.quantity) for f in r.broker.fills],
                         [("entry",D(100),D(2)),("exit_trailing",D(101),D("1.5"))])
        self.assertEqual(r.broker.position_size,D("-.5"))
        scripts=(ReplayScript("short",SRC),)
        with TemporaryDirectory() as tmp:
            with ReplayCheckpointStore(tmp) as store:
                s=create(bars,scripts,checkpoint_store=store,stride=8,max_checkpoints=0)
                early=s.seek(4).scripts
                s.persist_checkpoint()
                late=s.seek(5).scripts
            with ReplayCheckpointStore(tmp) as store:
                s=create(bars,scripts,checkpoint_store=store,stride=8,max_checkpoints=0)
                self.assertEqual(s.seek(4).scripts,early)
                self.assertEqual(s.checkpoint_restore_status,("disk",0))
                self.assertEqual(s.seek(5).scripts,late)

    def test_short_gap_uses_open_not_stop_and_keeps_directional_slippage(self):
        b=PineBroker(StrategyConfig(process_orders_on_close=True,slippage_ticks=2))
        open_position(b,"short")
        b.exit("T","E",trail_points=400,trail_offset=800)
        b.on_bar_close(1,100)
        bar(b,2,100,102,94,95)
        self.assertEqual(b.pending_orders[0].best,D(94))
        b.on_bar_close(2,95)
        fill=bar(b,3,106,108,101,102)
        self.assertEqual((fill.price,fill.phase),(D("106.02"),"open"))

    def test_same_bar_activation_and_reversal_without_using_previous_leg(self):
        b=PineBroker(StrategyConfig(process_orders_on_close=True))
        open_position(b)
        b.exit("T","E",trail_price=104,trail_offset=400)
        b.on_bar_close(1,100)
        # Nearest path is low then high; its earlier low cannot trigger the
        # not-yet-armed trail. Close then traverses the computed threshold 103.
        got=bar(b,2,100,107,98,102)
        self.assertEqual((got.phase,got.price),( "intrabar",D(103)))

    def test_invalid_mix_and_ambiguous_equal_distance_transaction(self):
        b=PineBroker(StrategyConfig(process_orders_on_close=True))
        open_position(b)
        for kwargs,msg in [({"trail_offset":2},"activation argument"),
                           ({"trail_price":102,"trail_points":3,"trail_offset":2},"activation argument"),
                           ({"trail_price":102,"trail_offset":1.5},"whole ticks"),
                           ({"trail_price":99,"trail_offset":3},"marketable"),
                           ({"trail_price":102,"trail_offset":2,"stop":90},"mixing")]:
            with self.subTest(msg=msg),self.assertRaisesRegex(PineBrokerError,msg):
                b.exit("T","E",**kwargs)
        b.exit("T","E",trail_price=102,trail_offset=300)
        with self.assertRaisesRegex(PineBrokerError,"cancel the trailing"):
            b.close("E")
        b.on_bar_close(1,100)
        before=b.pending_orders
        # Hi first activates and spills before the close. Lo first never
        # reaches the stop after activation because the close is favorable.
        with self.assertRaisesRegex(PineBrokerError,"equidistant"):
            bar(b,2,100,104,96,103)
        self.assertEqual(b.pending_orders,before)
        self.assertEqual(len(b.fills),1)
        self.assertEqual(b.position_size,D(2))
        bar(b,2,100,101,98,100)
        self.assertTrue(b.cancel("T"))
        self.assertFalse(b.cancel_all())
        self.assertTrue(b.close("E"))
        fill=b.on_bar_close(2,100)
        self.assertEqual(fill.action,"close")

    def test_public_unsupported_positive_contracts_and_realtime(self):
        b=PineBroker(StrategyConfig(process_orders_on_close=True))
        bar(b,0)
        b.entry("E","long")
        with self.assertRaisesRegex(PineBrokerError,"isolated"):
            b.exit("T","E",trail_price=102,trail_offset=100)
        bad=SRC.replace("trail_points=400,","")
        r=PineRuntime(bad)
        r.step(Bar(0,MIN,*BARS[0],1))
        with self.assertRaisesRegex(PineError,"activation"):
            r.step(Bar(MIN,MIN*2,*BARS[1],1))
        with self.assertRaisesRegex(PineError,"realtime"):
            PineRuntime(SRC).step(Bar(0,MIN,*BARS[0],1),mode="realtime")
