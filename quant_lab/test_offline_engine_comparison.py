import importlib.util
from dataclasses import replace
import unittest
from decimal import Decimal as D

from offline_engine_comparison import compare, pine, run, synthetic
from offline_nautilus_ohlc import run as run_nautilus


class OfflineEngineComparisonTests(unittest.TestCase):
    def test_local_controls(self):
        for side,price in (("long",D(90)),("short",D(110))):
            for stop,on_close in ((False,False),(False,True),(True,False)):
                with self.subTest(side=side,stop=stop,on_close=on_close):
                    trade,=pine(synthetic(side),side,stop,on_close=on_close)
                    self.assertEqual((trade["entry"],trade["exit"]),
                                     (1,5) if on_close else (2,3) if stop else (2,6))
                    self.assertEqual(trade["entry_px"],D(100))
                    self.assertEqual(trade["exit_px"],price if stop else D(100))
                    self.assertEqual(trade["fees"],(D(100)+trade["exit_px"])*D(".001"))

    def test_comparison_cannot_hide_wrong_bar_and_price(self):
        [row]=pine(synthetic("long"),"long",True,on_close=False)
        diffs=compare([row],[row|{"exit":4,"exit_px":D(95)}],[c.time for c in synthetic("long")])
        self.assertEqual(set(diffs),{"1.exit","1.exit_time_ms","1.exit_px"})
        self.assertEqual(compare([row],[row|{"fees":row["fees"]+D(".000000001")}]),{})
        self.assertEqual(compare([row],[]),{"count":[1,0]})

    @unittest.skipUnless(importlib.util.find_spec("backtesting"),"optional isolated Backtesting.py wheel")
    def test_pinned_synthetic_suite(self):
        result=run()
        self.assertFalse(result["paper_or_live_activation"])
        self.assertEqual(result["paired_cases"],6)
        self.assertEqual([r["case"] for r in result["cases"] if r["differences"]],[])

    @unittest.skipUnless(importlib.util.find_spec("nautilus_trader"),"optional isolated Nautilus wheel")
    def test_nautilus_close_control_and_non_equivalent_low_volume(self):
        data=tuple(replace(bar,volume=D(100)) for bar in synthetic("long"))
        result=run_nautilus(data)
        self.assertFalse(result["paper_or_live_activation"])
        self.assertEqual(result["differences"],{})
        self.assertEqual([f["i"] for f in result["native_fills"]],[1,5])
        self.assertEqual([f["ts_ns"] for f in result["native_fills"]],
                         [(data[i].time+3_600_000)*1_000_000 for i in (1,5)])
        lower_volume=run_nautilus(synthetic("long"))
        self.assertEqual(lower_volume["differences"],{"fill_count":[2,4]})
        self.assertEqual(len(lower_volume["native_fills"]),4)


if __name__=="__main__":
    unittest.main()
