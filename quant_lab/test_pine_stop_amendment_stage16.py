"""Historical stop amendment: away from the close, flat, one fixed-qty entry."""
from datetime import datetime, timezone
from decimal import Decimal as D
import unittest

from pine_stop_amendment_stage16_receipt import START, STEP, PROBE, WINDOW, local_source, rows
from pine_strategy import PineBroker, PineBrokerError, StrategyConfig
from test_pine_broker_price_entry_stage12 import evaluate


class StopAmendmentTests(unittest.TestCase):
    def test_both_sides_pending_on_close_amended_then_intrabar(self):
        for direction, initial, amended, expected in (
                ("long", 130, 105, "105.03"), ("short", 70, 95, "94.97")):
            with self.subTest(direction=direction):
                b = PineBroker(StrategyConfig(process_orders_on_close=True,
                                              slippage_ticks=3, commission_percent=".1"))
                evaluate(b, 0, 100, 115, 85)
                b.entry("stop", direction, 2, stop=initial)
                self.assertIsNone(b.on_bar_close(0, 100))
                # Lane 1 already visited the future amended stop, but must
                # not retroactively activate. Closing tick is also idle.
                self.assertIsNone(evaluate(b, 1, 100, 109, 91))
                self.assertTrue(b.entry("stop", direction, "1.25", stop=amended))
                self.assertIsNone(b.on_bar_close(1, 100))
                self.assertFalse(b.fills)
                f = evaluate(b, 2, 100, 111, 90)
                self.assertEqual((f.submitted_bar, f.filled_bar, f.phase, f.price, f.quantity),
                                 (0, 2, "intrabar", D(expected), D("1.25")))
                self.assertEqual(f.fee, D(expected)*D(".00125"))
                self.assertFalse(b.pending_orders)

    def test_on_close_gap_stop_uses_open_with_slippage_not_stop(self):
        for direction, stop, ohlc, expected in (
                ("long", 105, (109, 112, 108, 111), "109.02"),
                ("short", 95, (91, 94, 90, 91), "90.98")):
            with self.subTest(direction=direction):
                b = PineBroker(StrategyConfig(process_orders_on_close=True, slippage_ticks=2))
                evaluate(b, 0, 100, 115, 85)
                b.entry("stop", direction, stop=stop)
                self.assertIsNone(b.on_bar_close(0, 100))
                f = evaluate(b, 1, *ohlc)
                self.assertEqual((f.phase, f.price), ("open", D(expected)))

    def test_cancel_and_rejection_preserve_original_pending_until_amendment(self):
        b = PineBroker(StrategyConfig(process_orders_on_close=True))
        evaluate(b, 0, 100, 101, 99)
        b.entry("stop", "long", 2, stop=110)
        base = b.pending_orders
        for args, kwargs in (
                (("stop", "long"), {"stop": 100}), (("stop", "long"), {"stop": "101.001"}),
                (("stop", "short"), {"stop": 90}), (("stop", "long"), {"limit": 101}),
                (("stop", "long"), {"stop": 105, "limit": 103}), (("other", "long"), {"stop": 105})):
            with self.subTest(args=args, kwargs=kwargs):
                with self.assertRaises(PineBrokerError):
                    b.entry(*args, **kwargs)
                self.assertEqual(b.pending_orders, base)
        b.entry("stop", "long", "1.25", stop=105)
        self.assertTrue(b.cancel("stop"))
        self.assertIsNone(b.on_bar_close(0, 100))
        self.assertIsNone(evaluate(b, 1, 108, 112, 106))
        self.assertFalse(b.fills)

    def test_failed_direct_call_distinguishes_close_mark_and_preserves_order(self):
        b = PineBroker(StrategyConfig(process_orders_on_close=True))
        b.on_bar_open(0, 100, high=110, low=90, close=105)
        b.entry("stop", "long", stop=103)
        with self.assertRaisesRegex(PineBrokerError, "marketable stop on the close tick"):
            b.on_bar_close(0, 105)
        self.assertFalse(b.fills)
        self.assertEqual(b.pending_orders[0].stop, D(103))
        b.cancel("stop")
        self.assertIsNone(b.on_bar_close(0, 105))

    def test_unconfirmed_profiles_fail_closed(self):
        with self.assertRaisesRegex(PineBrokerError, "limit verification requires"):
            StrategyConfig(process_orders_on_close=True, limit_verification_ticks=1)
        b = PineBroker()
        evaluate(b, 0, 100, 101, 99)
        b.entry("stop", "long", stop=106)
        with self.assertRaisesRegex(PineBrokerError, "cancel the pending"):
            b.entry("stop", "long", stop=105)
        self.assertEqual(b.pending_orders[0].stop, D(106))


class StopAmendmentReceiptTests(unittest.TestCase):
    def test_native_records_require_timestamps_complete_and_ordered_rows(self):
        timestamps = [START+i*STEP for i in range(WINDOW)]
        valid = [f"{datetime.fromtimestamp(t/1000,timezone.utc).isoformat()},OMXSTOP16|{i}|{t}|100|0|NaN|NaN|0|NaN|NaN"
                 for i, t in enumerate(timestamps)]
        def encode(lines):
            return ("Date,Message\n"+"\n".join(lines)+"\n").encode()
        self.assertEqual(rows(encode(valid))[0], (D(100), D(0), None, None, D(0), None, None))
        for bad in (valid[:-1], [valid[0]]+valid, [valid[1],valid[0]]+valid[2:],
                    [valid[0].replace("00:00:00","00:10:00")]+valid[1:],
                    [valid[0].replace("|100|","|Infinity|")]+valid[1:]):
            with self.assertRaises(ValueError):
                rows(encode(bad))

    def test_only_observer_is_removed_and_margin_profile_mapped(self):
        source = PROBE.read_text()
        local = local_source(source)
        lines = lambda script: [line.strip() for line in script.splitlines()
                                if any(f"strategy.{name}(" in line for name in ("entry","close","cancel"))]
        self.assertEqual(lines(local),lines(source))
        self.assertNotIn("margin_long",local)
        self.assertNotIn("strategy.opentrades.entry_bar_index",local)
        with self.assertRaises(ValueError):
            local_source(source+"strategy.close(\"order\")")
