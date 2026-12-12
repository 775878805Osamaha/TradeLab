import hashlib
import json
import unittest
from dataclasses import replace
from datetime import datetime,timedelta,timezone
from pathlib import Path
from tempfile import TemporaryDirectory

from freqtrade_parity import SpotProfile, audit, simulate_profile
from lab import Idea
from market_data import Dataset, MarketBar


class OfflineProfileTests(unittest.TestCase):
    def setUp(self):
        self.start=datetime(2025,1,1,tzinfo=timezone.utc)
        data=[]
        for i,p in enumerate((10,10,11.25,12,12.75)):
            t=self.start+timedelta(hours=i)
            c=10+i
            data.append(MarketBar(t,p,max(p,c),min(p,c),c,1,t+timedelta(hours=1)))
        self.data=Dataset(tuple(data),dict(provider="binance",scope={"market":"spot"},
                          price_basis="last_trade",symbol="BTCUSDT",timeframe="1h",bar_count=5,sha256="a"*64))
        self.idea=Idea(1,2,0)
        self.profile=SpotProfile("1000","100",".1",".25",".001","10")
        self.temp=TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)

    def test_terminal_at_last_open_and_downward_lot(self):
        ev=simulate_profile(self.data,self.idea,self.profile)
        self.assertEqual(len(ev),2)
        self.assertEqual(str(ev[0]["quantity"]),"8.8")
        self.assertEqual(str(ev[0]["fee"]),"0.099000")
        self.assertEqual(ev[1]["at"],"2025-01-01T04:00:00Z")
        self.assertEqual(str(ev[1]["price"]),"12.75")
        self.assertEqual(str(ev[1]["net"]),"12.988800")
        self.assertEqual(ev[1]["reason"],"force_exit")

    def ext(self,**override):
        trade={"pair":"BTC/USDT","is_short":False,"is_open":False,"leverage":1,
               "open_date":"2025-01-01T02:00:00Z","close_date":"2025-01-01T04:00:00Z",
               "open_timestamp":1735696800000,"close_timestamp":1735704000000,
               "amount":8.8,"open_rate":11.25,"close_rate":12.75,"fee_open":.001,"fee_close":.001,
               "profit_abs":12.9888,"exit_reason":"force_exit",**override}
        raw=json.dumps([trade]).encode()
        p=Path(self.temp.name)/"result.json"
        p.write_bytes(raw)
        return p,hashlib.sha256(raw).hexdigest()

    def check(self,**override):
        p,d=self.ext(**override)
        return audit(self.data,self.idea,self.profile,p,expected_result_sha256=d)

    def test_exact_qty_and_fee_and_net_sanity(self):
        report=self.check()
        self.assertTrue(report["fixture_execution_match"])
        self.assertEqual(report["matched_prefix"],2)
        self.assertFalse(report["full_parity_certified"])
        self.assertFalse(report["paper_or_live_activation"])
        self.assertEqual(self.check(amount=8.9)["first_mismatch"]["field"],"quantity")
        self.assertEqual(self.check(profit_abs=12.99)["first_mismatch"]["field"],"net")

    def test_reject_wrong_fees_or_metadata_and_bad_hash(self):
        with self.assertRaisesRegex(ValueError,"fee"):
            self.check(fee_close=.002)
        with self.assertRaisesRegex(ValueError,"Spot"):
            self.check(is_short=True)
        with self.assertRaisesRegex(ValueError,"timestamps"):
            self.check(open_timestamp=0)
        p,d=self.ext()
        with self.assertRaisesRegex(ValueError,"SHA-256 mismatch"):
            audit(self.data,self.idea,self.profile,p,expected_result_sha256="b"*64)

    def test_refuse_gap_and_binding_limits_without_risk_path(self):
        with self.assertRaisesRegex(ValueError,"min-notional"):
            simulate_profile(self.data,self.idea,replace(self.profile,min_notional="999"))
        old=self.data.bars
        with self.assertRaisesRegex(ValueError,"contiguous"):
            simulate_profile(replace(self.data,bars=old[:3]+(replace(old[3],time=old[4].time),)+old[4:]),
                             self.idea,self.profile)


if __name__=="__main__":
    unittest.main()
