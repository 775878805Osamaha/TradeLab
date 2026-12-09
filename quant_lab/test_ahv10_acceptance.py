from dataclasses import replace
from decimal import Decimal as D
import os
from pathlib import Path
import tempfile
import unittest

from ahv10_acceptance import (AcceptanceError, PIN, checked_bytes, compare_closes,
                              compare_margins, matches, run)
from pine_native_trade_list import NativeTrade


def ledger():
    out=[]
    for i, label in enumerate(["Margin call", "BUY EXIT"] * 15 + ["BUY EXIT"] * 122 + ["SELL EXIT"] * 82, 1):
        # The first 30 rows are distinct two-leg positions.
        entry = (i-1)//2 if i <= 30 else i
        out.append(NativeTrade(i,"long",entry,i,"BUY",label,D("10.001"),D("9.1"),
                               D(1) if label=="Margin call" else D("2.5"),D("1.03"),D(0),5))
    return out


def local_row(a):
    return dict(entry_time=a.entry_ms,exit_time=a.exit_ms,direction=a.side,
                entry_price=a.entry_price,exit_price=a.exit_price,quantity=a.size,entry_id=a.entry_id,
                exit_id="Close position order" if a.exit_id=="Margin call" else a.exit_id,
                net_profit=a.net_profit_displayed,fee=a.commission_displayed)


class TestAcceptanceGuards(unittest.TestCase):
    def test_wrong_hash_and_observation_types(self):
        with tempfile.TemporaryDirectory() as tmp:
            f=Path(tmp)/"changed"
            f.write_bytes(b"changed evidence")
            with self.assertRaisesRegex(AcceptanceError,"hash mismatch"):
                checked_bytes(f,"source")
        self.assertTrue(all(len(x)==64 for x in PIN.values()))
        self.assertFalse(matches(True,1))
        self.assertFalse(matches(None,0))
        self.assertTrue(matches("1.023000001",D("1.023")))

    def test_ordered_ledger_rejects_wrong_close_despite_same_cardinality(self):
        native=ledger()
        local=[local_row(a) for a in native]
        compare_closes(native,local)
        local[14]["quantity"]=D("0.1")
        with self.assertRaisesRegex(AcceptanceError,"close 15, quantity"):
            compare_closes(native,local)

    def test_margin_remainder_is_checked_not_assumed(self):
        native=ledger()
        events=[dict(time=a.exit_ms,price=a.exit_price,liquidated=a.size,remaining=D("2.5"))
                for a in native if a.exit_id=="Margin call"]
        compare_margins(native,events)
        events[0]["remaining"]=D("1")
        with self.assertRaisesRegex(AcceptanceError,"margin 1"):
            compare_margins(native,events)
        orphan = list(native)
        orphan[1] = replace(orphan[1], entry_ms=1000)
        with self.assertRaisesRegex(AcceptanceError,"not independently inferable"):
            compare_margins(orphan,events)


class TestPrivateNativeAcceptance(unittest.TestCase):
    @unittest.skipUnless(os.getenv("TRADELAB_AHV10_ACCEPTANCE") == "1", "private native fixtures not enabled")
    def test_original_and_observer_against_locked_native_inputs(self):
        root = Path(os.environ["TRADELAB_AHV10_FIXTURES"])
        source = Path(os.environ["TRADELAB_AHV10_SOURCE"])
        original = run(root, source, "original")
        observer = run(root, source, "observer")
        self.assertEqual(original["source_sha256"], PIN["source"])
        self.assertNotEqual(original["source_sha256"], observer["source_sha256"])
        self.assertEqual(original["closes"], observer["closes"])
        self.assertEqual(original["fills"], observer["fills"])
        self.assertEqual(original["margin"], observer["margin"])
        self.assertEqual((original["fields"], observer["fields"]), (1485,2673))
        self.assertEqual(len(original["state"]),11298)


class TestWindowMetrics(unittest.TestCase):
    def test_additive_and_undefined_metrics(self):
        from ahv10_acceptance_metrics import ledger_metrics, close_equity_drawdown
        self.assertIsNone(ledger_metrics([])["average_trade"])
        self.assertIsNone(ledger_metrics([1,0])["profit_factor"])
        self.assertEqual(ledger_metrics([4,-2,0])["net"],D(2))
        self.assertEqual(ledger_metrics([4,-2,0])["profit_factor"],D(2))
        self.assertEqual(close_equity_drawdown([98,102,97,110,107],100),D(5))
        with self.assertRaises(ValueError):
            ledger_metrics(["NaN"])
