import asyncio
from decimal import Decimal
from types import SimpleNamespace
import unittest

from spot_feed import SpotDepthGate, cryptofeed_depth_callback


class MarketDepthTests(unittest.TestCase):
    def setUp(self):
        self.gate=SpotDepthGate("BTCUSDT")
        self.gen=self.gate.begin()

    def snap(self,gen=None,t=10000):
        return self.gate.snapshot(self.gen if gen is None else gen,
            {"lastUpdateId":20,"bids":[["99","3"],["98","1"]],
             "asks":[["101","6"],["102","2"]]},received_at_ms=t)

    def event(self,U=21,u=22,E=10001,b=None,a=None):
        return {"e":"depthUpdate","s":"BTCUSDT","U":U,"u":u,"E":E,
                "b":[["100","1"]] if b is None else b,"a":[] if a is None else a}

    def put(self,payload=None,now=10002,gen=None):
        return self.gate.update(self.gen if gen is None else gen,
                                self.event() if payload is None else payload,
                                received_at_ms=now)

    def test_snapshot_alone_never_releases_quote(self):
        self.assertEqual(self.put(),"snapshot_required")
        self.assertTrue(self.snap())
        self.assertIsNone(self.gate.quote(now_ms=10000))
        self.assertEqual(self.put(self.event(U=15)),"applied")
        q=self.gate.quote(now_ms=10003)
        self.assertEqual((q.sequence,q.bid,q.ask),(22,Decimal(100),Decimal(101)))

    def test_gap_revokes_previous_quote_until_new_generation_snapshot_and_diff(self):
        self.snap()
        self.put()
        self.assertEqual(self.put(self.event(U=25,u=25),now=10003),"sequence_gap")
        self.assertIsNone(self.gate.quote(now_ms=10004))
        new=self.gate.begin()
        self.assertNotEqual(self.put(gen=self.gen),"applied")
        self.assertFalse(self.snap(self.gen))
        self.assertTrue(self.snap(new,t=10005))
        self.assertEqual(self.put(self.event(E=10006),now=10007,gen=new),"applied")

    def test_duplicate_never_refreshes_heartbeat(self):
        self.snap()
        self.put()
        self.assertEqual(self.put(now=14900),"duplicate")
        self.assertIsNone(self.gate.quote(now_ms=15003))
        self.assertEqual(self.gate.reason,"heartbeat_expired")

    def test_conflicting_duplicate_invalidates(self):
        self.snap()
        self.put()
        self.assertEqual(self.put(self.event(b=[["99","9"]])),"conflicting_duplicate")
        self.assertIsNone(self.gate.quote(now_ms=10004))

    def test_removal_and_never_offer_crossed_or_outside_snapshot_book(self):
        self.snap()
        self.assertEqual(self.put(self.event(b=[["99","0"]])),"applied")
        self.assertEqual(self.gate.quote(now_ms=10003).bid,Decimal(98))
        self.assertEqual(self.put(self.event(23,24,E=10003,b=[["98","0"],["97","1"]]),now=10004),
                         "invalid_or_exhausted_book")
        gen=self.gate.begin()
        self.snap(gen)
        self.assertEqual(self.put(self.event(b=[["101","9"]]),gen=gen),"invalid_or_exhausted_book")

    def test_reject_futures_symbol_and_malformed_fields(self):
        for change in ({"pu":20},{"s":"ETHUSDT"},{"U":True},{"b":[["NaN","1"]]},
                       {"b":[["99","1"],["99.0","2"]]}):
            gen=self.gate.begin()
            self.snap(gen)
            self.assertEqual(self.put({**self.event(),**change},gen=gen),"invalid_diff")

    def test_public_callback_uses_real_payload_fields_and_rejects_missing_raw(self):
        self.snap()
        cb=cryptofeed_depth_callback(self.gate,self.gen)
        fake=SimpleNamespace(exchange="BINANCE",raw=self.event(),sequence_number=22)
        self.assertEqual(asyncio.run(cb(fake,10.002)),"applied")
        self.assertEqual(asyncio.run(cb(SimpleNamespace(exchange="BINANCE"),10.003)),
                         "untrusted_cryptofeed_callback")
        self.assertIsNone(self.gate.quote(now_ms=10004))

    def test_optional_real_cryptofeed_book_object(self):
        try:
            from cryptofeed.types import OrderBook
        except ImportError:
            self.skipTest("optional Cryptofeed not installed")
        self.snap()
        cb=cryptofeed_depth_callback(self.gate,self.gen)
        book=OrderBook("BINANCE","BTC-USDT")
        book.raw=self.event()
        book.sequence_number=22
        self.assertEqual(asyncio.run(cb(book,10.002)),"applied")
        self.assertEqual(self.gate.quote(now_ms=10002).sequence,22)

    def test_buffered_bridging_diff_may_precede_snapshot_receipt(self):
        self.snap(t=10020)
        self.assertEqual(self.put(self.event(E=10001),now=10002),"applied")
        self.assertEqual(self.gate.quote(now_ms=10020).sequence,22)
        self.assertEqual(self.put(self.event(U=23,u=24,E=10000),now=10001),
                         "stale_or_inconsistent_clock")

    def test_inconsistent_timing_fails_closed(self):
        for ev, now in ((self.event(E=5000),10002),(self.event(E=11000),10002),
                        (self.event(E=4000),4000),(self.event(E=16000),16000)):
            gen=self.gate.begin()
            self.snap(gen)
            self.assertEqual(self.put(ev,now=now,gen=gen),"stale_or_inconsistent_clock")


if __name__=="__main__":
    unittest.main()
