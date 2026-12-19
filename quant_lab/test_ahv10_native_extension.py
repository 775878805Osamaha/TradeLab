from decimal import Decimal as D
import os
from pathlib import Path
import unittest

from ahv10_acceptance import AcceptanceError
from ahv10_native_extension import append_verified, row_difference
from pine_context_archive import Candle
from pine_native_trade_list import NativeTrade


def bar(start, close="10"):
    return Candle(start,start+1,D(10),D(12),D(8),D(close),D(25))


class ExtensionTests(unittest.TestCase):
    def test_exact_overlap_preserves_original_bar_and_appends(self):
        old=(bar(1),bar(2),bar(3),bar(6))
        new=(bar(3),bar(6),bar(9))
        seq=append_verified(old,new,2)
        self.assertEqual(tuple(x.start for x in seq),(1,2,3,6,9))
        self.assertIs(seq[2],old[2])
        self.assertEqual(append_verified((),(),0),())

    def test_native_revision_and_absent_anchor_fail_closed(self):
        old=(bar(1),bar(2),bar(3))
        with self.assertRaisesRegex(AcceptanceError,"upstream revision at 3"):
            append_verified(old,(bar(2),bar(3,"11"),bar(4)),2)
        with self.assertRaisesRegex(AcceptanceError,"leading anchor"):
            append_verified(old,(bar(4),bar(5)),0)

    def test_extension_trade_difference_reports_field_without_rounding_price(self):
        native=NativeTrade(235,"short",9,11,"S","X",D("11.01"),D("10.21"),D(2),
                           D("1.61"),D(0),1)
        row=dict(entry_time=9,exit_time=11,direction="short",entry_id="S",exit_id="X",
                 entry_price=D("11.01"),exit_price=D("10.21"),quantity=D(2),fee=D(0),
                 net_profit=D("1.609"))
        self.assertEqual(row_difference(native,row),{})
        row["exit_price"]=D("10.211")
        self.assertEqual(row_difference(native,row),{"exit_price":{"native":D("10.21"),"local":D("10.211")}})


class PrivateExtendedAcceptance(unittest.TestCase):
    @unittest.skipUnless(os.getenv("TRADELAB_AHV10_EXTENDED_ACCEPTANCE") == "1",
                         "private extended TradingView fixture not enabled")
    def test_11481_original_source_extended_execution(self):
        from ahv10_native_extension import assert_extended_receipt, run
        receipt=assert_extended_receipt(run(
            Path(os.environ["TRADELAB_AHV10_FIXTURES"]),
            Path(os.environ["TRADELAB_AHV10_EXTENSION"]),
            Path(os.environ["TRADELAB_AHV10_SOURCE"])))
        self.assertEqual(receipt["locked_original_closes"],234)
        self.assertEqual(receipt["locked_original_fills"],453)


class ExtensionAcceptancePolicy(unittest.TestCase):
    def test_not_ledger_count_only(self):
        from ahv10_acceptance import PIN
        from ahv10_native_extension import PREFIX_SHA256, assert_extended_receipt
        fake={"mode": "original-extended","source_sha256":PIN["source"],"market_feed_counts":[11481,5990,11481],
              "bars":11481,"inputs_count":87,"last_close":1796850000000,"locked_original_closes":234,
              "locked_original_fills":453,"original_prefix_sha256":PREFIX_SHA256 | {"fills":"wrong"}}
        with self.assertRaisesRegex(AcceptanceError,"prefix differs"):
            assert_extended_receipt(fake)
        fake.update(original_prefix_sha256=PREFIX_SHA256,closed_ledger_all_match=True,observational_differences=[{"bad":1}])
        with self.assertRaisesRegex(AcceptanceError,"238"):
            assert_extended_receipt(fake)


class ClosedDrawdownScope(unittest.TestCase):
    def test_postfill_live_equity_and_intrabar_are_not_substituted(self):
        from ahv10_native_extension import compare_closed_equity_drawdown
        comparison=compare_closed_equity_drawdown({
            "closes":[{"net_profit": D(5)},{"net_profit": D("-3.013")}],
            "state":[{"post_fill":{"equity": D(4)}}],
            "strategy_tester_summary":{"full_strategy_tester_max_drawdown_close":"3.01",
                                       "full_strategy_tester_max_drawdown_intrabar":"123.00"},
        })
        self.assertEqual(comparison["local"],D("3.013"))
        self.assertEqual(comparison["difference"],D("0.003"))
        self.assertTrue(comparison["match_within_display"])
        self.assertFalse(comparison["intrabar_included"])


class RealizedEquityScope(unittest.TestCase):
    def test_uses_native_cumulative_value_not_sum_of_rounded_legs(self):
        from datetime import datetime, timezone
        from types import SimpleNamespace
        from unittest.mock import MagicMock, patch
        from ahv10_native_extension import compare_realized_curve
        opened=datetime(2025,1,1,0,0)
        closed=[datetime(2025,1,1,1,0),datetime(2025,1,1,2,0)]
        book=MagicMock()
        book.__getitem__.return_value.values=(
            ("Trade number","Type","Date and time","Cumulative PnL USD"),
            (1,"Exit long",closed[0],100.01),(1,"Entry long",opened,100.01),
            (2,"Exit short",closed[1],101.01),(2,"Entry short",closed[0],101.01),
        )
        events=[dict(direction=x,exit_time=int(t.replace(tzinfo=timezone.utc).timestamp())*1000,
                     net_profit=q) for x,t,q in zip(("long","short"),closed,("100.0049","1.0001"))]
        with patch.dict("sys.modules",{"openpyxl":SimpleNamespace(load_workbook=lambda *a,**k:book)}):
            actual=compare_realized_curve(events,b"synthetic")
        self.assertEqual(actual["matched"],1)
        self.assertEqual(actual["first_difference"]["close"],1)
        self.assertEqual(actual["max_absolute_difference"],D(".0051"))
        self.assertEqual(actual["native_terminal_realized_equity_display"],D("10101.01"))
