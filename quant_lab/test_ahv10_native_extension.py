from decimal import Decimal as D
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
