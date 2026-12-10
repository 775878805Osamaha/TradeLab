"""Historical fixed-quantity paired exit reservations and fail-closed edges."""
from datetime import datetime,timezone
from decimal import Decimal as D
import unittest

from pine_broker_snapshot import snapshot_broker_for_bar
from pine_exit_reservations_stage18_receipt import PROBE, START, STEP, WINDOW, local_source, native_rows
from pine_strategy import PineBroker, PineBrokerError, StrategyConfig
from test_pine_broker_price_entry_stage12 import evaluate


class ReservationTests(unittest.TestCase):
    def ongoing(self, side="long", **kwargs):
        b = PineBroker(StrategyConfig(process_orders_on_close=True, **kwargs))
        evaluate(b,0,100,102,98)
        b.entry("E",side,2)
        b.on_bar_close(0,100)
        evaluate(b,1,100,101,99)
        return b

    def test_script_order_reserves_and_travel_price_orders_execution(self):
        for direction,prices,expected in (("long",(110,105),("near","far")),
                                          ("short",(90,95),("near","far"))):
            with self.subTest(direction=direction):
                b = self.ongoing(direction,commission_percent="0.1",slippage_ticks=3)
                b.exit("far","E",qty="1.75",limit=prices[0])
                self.assertTrue(b.exit("near","E",qty="1.75",limit=prices[1]))
                self.assertEqual([(o.id,o.quantity) for o in b.pending_orders],
                                 [("far",D("1.75")),("near",D(".25"))])
                self.assertIsNone(b.on_bar_close(1,100))
                evaluate(b,2,100,111,89,100)
                fills = b.fills[1:]
                self.assertEqual(tuple(f.order_id for f in fills),expected)
                self.assertEqual([f.quantity for f in fills],[D(".25"),D("1.75")])
                self.assertEqual([f.price for f in fills],[D(prices[1]),D(prices[0])])
                self.assertEqual([f.phase for f in fills],["intrabar","intrabar"])
                self.assertEqual(sum(t.entry_fee for t in b.closed_trades),b.fills[0].fee)
                self.assertEqual(b.position_size,0)
                self.assertFalse(b.pending_orders)

    def test_cancellation_releases_first_slot_and_resizes_surviving_request(self):
        b = self.ongoing()
        b.exit("A","E",qty="1.5",limit=105)
        b.exit("B","E",qty="1.5",limit=110)
        self.assertEqual(b.pending_orders[-1].quantity,D(".5"))
        c = snapshot_broker_for_bar(b)
        self.assertTrue(c.cancel("A"))
        self.assertEqual([(o.id,o.quantity) for o in c.pending_orders],[("B",D("1.5"))])
        self.assertEqual(b.pending_orders[-1].quantity,D(".5"))
        c.on_bar_close(1,100)
        self.assertIsNone(evaluate(c,2,100,108,99))
        c.on_bar_close(2,100)
        evaluate(c,3,100,111,99)
        self.assertEqual(c.position_size,D(".5"))
        self.assertEqual([(f.order_id,f.quantity) for f in c.fills[1:]],[("B",D("1.5"))])
        self.assertFalse(c.pending_orders)

    def test_single_cross_preserves_only_the_unexecuted_reservation(self):
        b = self.ongoing()
        b.exit("A","E",qty="1.5",limit=110)
        b.exit("B","E",qty="1.5",limit=105)
        b.on_bar_close(1,100)
        evaluate(b,2,100,107,98)
        self.assertEqual(b.position_size,D("1.5"))
        self.assertEqual([(o.id,o.quantity) for o in b.pending_orders],[("A",D("1.5"))])
        b.on_bar_close(2,100)
        evaluate(b,3,100,111,99)
        self.assertEqual(b.position_size,0)
        self.assertEqual([f.order_id for f in b.fills[1:]],["B","A"])

    def test_unsupported_conditions_do_not_mutate_reservations(self):
        b = self.ongoing()
        b.exit("A","E",qty="1.5",limit=105)
        saved = b.pending_orders
        for kwargs in ({"limit":105,"qty":1},{"limit":99,"qty":1},
                       {"limit":106},{"limit":106,"qty":1,"stop":102}):
            with self.subTest(kwargs=kwargs),self.assertRaises(PineBrokerError):
                b.exit("B","E",**kwargs)
            self.assertEqual(b.pending_orders,saved)
        b.exit("B","E",qty="1.5",limit=110)
        saved = b.pending_orders
        for id in ("A","B","C"):
            with self.assertRaisesRegex(PineBrokerError,"modifying or adding"):
                b.exit(id,"E",qty=1,limit=112)
            self.assertEqual(b.pending_orders,saved)
        with self.assertRaisesRegex(PineBrokerError,"cancel both"):
            b.close("E")
        b.on_bar_close(1,100)
        with self.assertRaisesRegex(PineBrokerError,"opening-price eligibility"):
            evaluate(b,2,109,111,93)
        self.assertEqual(b.position_size,2)
        self.assertEqual(b.pending_orders,saved)
        self.assertEqual(len(b.fills),1)
        self.assertFalse(b.closed_trades)
        self.assertIsNone(evaluate(b,2,100,101,99))
        with self.assertRaisesRegex(PineBrokerError,"later-bar cancellation"):
            b.cancel("B")
        self.assertEqual(b.pending_orders,saved)
        self.assertTrue(b.cancel_all())
        self.assertFalse(b.pending_orders)

    def test_no_second_order_is_placed_for_zero_unreserved_quantity(self):
        b = self.ongoing()
        b.exit("A","E",qty=2,limit=105)
        self.assertFalse(b.exit("B","E",qty=2,limit=110))
        self.assertEqual(len(b.pending_orders),1)


class NativeReservationReceiptTests(unittest.TestCase):
    def test_preserves_order_statements_and_normalizes_observer_only(self):
        native = PROBE.read_text()
        local = local_source(native)
        commands = lambda s:[x for x in s.splitlines() if any(
            f"strategy.{fn}(" in x for fn in ("entry","exit","close","cancel"))]
        self.assertEqual(commands(local),commands(native))
        self.assertNotIn("tradeRow",local)
        self.assertNotIn("margin_long",local)
        self.assertNotIn("log.info",local)

    def test_native_transcript_rejects_missing_rows_and_trade_presence_conflicts(self):
        lines=[]
        for i in range(WINDOW):
            ts=START+i*STEP
            date=datetime.fromtimestamp(ts/1000,timezone.utc).isoformat()
            lines.append(f"{date},OMXRES18|{i}|{ts}|123|0|0|none|none")
        encode=lambda items: ("Date,Message\n"+"\n".join(items)+"\n").encode()
        self.assertEqual(len(native_rows(encode(lines))),WINDOW)
        for bad in (lines[:-1], list(reversed(lines)), [lines[0]]+lines,
                    [lines[0].replace("|0|none|none","|1|none|none")]+lines[1:],
                    [lines[0].replace("|123|","|NaN|")]+lines[1:]):
            with self.assertRaises(ValueError):
                native_rows(encode(bad))
