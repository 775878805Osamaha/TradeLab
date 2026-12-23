import asyncio
from decimal import Decimal
from types import SimpleNamespace
import unittest

from spot_feed import SpotDepthGate, cryptofeed_depth_callback


class MarketDepthTests(unittest.TestCase):
    def setUp(self):
        self.gate=SpotDepthGate("BTCUSDT")
        self.gen=self.gate.begin()

    def snap(self,gen=None,t=10000,seq=20):
        return self.gate.snapshot(self.gen if gen is None else gen,
            {"lastUpdateId":seq,"bids":[["99","3"],["98","1"]],
             "asks":[["101","6"],["102","2"]]},received_at_ms=t)

    def event(self,U=21,u=22,E=10001,b=None,a=None):
        return {"e":"depthUpdate","s":"BTCUSDT","U":U,"u":u,"E":E,
                "b":[["100","1"]] if b is None else b,"a":[] if a is None else a}

    def put(self,payload=None,now=10002,gen=None):
        return self.gate.update(self.gen if gen is None else gen,
                                self.event() if payload is None else payload,
                                received_at_ms=now)

    def test_incomplete_ladder_excludes_uncovered_tail(self):
        self.assertTrue(self.snap())
        self.assertEqual(self.put(self.event(b=[["97","80"]],a=[["103","90"]])), "applied")
        self.assertIsNone(self.gate.depth(now_ms=10001))
        frame = self.gate.depth(now_ms=10002)
        self.assertFalse(frame["complete"])
        self.assertEqual((frame["bid_quantity"], frame["ask_quantity"]), (4, 8))
        self.assertEqual(frame["visible_imbalance"], Decimal(-1)/3)
        self.assertTrue(self.gate.depth(now_ms=10002, levels=2)["complete"])

    def test_heatmap_duplicate_gap_reconnect_and_cutoff(self):
        self.assertTrue(self.snap())
        self.assertEqual(self.put(),"applied")
        self.assertTrue(self.gate.sample_liquidity(now_ms=10002))
        self.assertEqual(self.put(),"duplicate")
        self.assertFalse(self.gate.sample_liquidity(now_ms=10003))
        self.assertEqual(self.put(self.event(23,23,10005,b=[["100","8"]]),10004),"applied")
        self.assertFalse(self.gate.sample_liquidity(now_ms=10004))
        self.assertTrue(self.gate.sample_liquidity(now_ms=10005))
        history = self.gate.liquidity_history
        self.assertEqual(history(through_ms=10001), ())
        self.assertEqual([r[2][0][1] for r in history(through_ms=10004)], [1])
        self.assertEqual([r[2][0][1] for r in history(through_ms=10005)], [1,8])
        self.assertEqual(self.put(self.event(25,25,10006),10006),"sequence_gap")
        self.assertEqual(history(through_ms=10007), ())
        self.gen=self.gate.begin(hold_publication=True)
        self.assertTrue(self.snap(seq=25,t=10008))
        self.assertEqual(self.put(self.event(26,26,10009),10009),"applied")
        self.assertFalse(self.gate.sample_liquidity(now_ms=10009))
        self.assertTrue(self.gate.release_bootstrap(self.gen, now_ms=10010))
        self.assertFalse(self.gate.sample_liquidity(now_ms=10009))
        self.assertTrue(self.gate.sample_liquidity(now_ms=10010))
        self.assertEqual(len(history(through_ms=10010)),1)
        self.assertFalse(self.gate.sample_liquidity(now_ms=16000))
        self.assertEqual(history(through_ms=16000), ())

    def test_quote_and_ladder_share_visibility_without_retiring_generation(self):
        for snapshot, received, event, release in (
                (10020, 10002, 10001, None), (10000, 10002, 10005, None),
                (10000, 10002, 10001, 10010), (10000, 10002, 10001, None)):
            gate = self.gate = SpotDepthGate("BTCUSDT")
            self.gen = gate.begin(hold_publication=release is not None)
            self.assertTrue(self.snap(t=snapshot))
            self.assertEqual(self.put(self.event(E=event), now=received), "applied")
            if release:
                self.assertTrue(gate.release_bootstrap(self.gen, now_ms=release))
            visible = max(snapshot, received, event, release or 0)
            self.assertIsNone(gate.quote(now_ms=visible-1))
            self.assertIsNone(gate.last_published_sequence)
            self.assertIsNone(gate.depth(now_ms=visible-1))
            self.assertEqual(gate.generation, self.gen)
            quote = gate.quote(now_ms=visible)
            self.assertEqual(quote.sequence, 22)
            self.assertEqual(quote, gate.depth(now_ms=visible)["quote"])

    def test_private_release_is_causal_and_single_use(self):
        for snapshot, event in [(10020, 10001), (10000, 10020)]:
            with self.subTest(snapshot=snapshot, event=event):
                self.gate = SpotDepthGate("BTCUSDT")
                self.gen = self.gate.begin(hold_publication=True)
                self.assertTrue(self.snap(t=snapshot))
                self.assertEqual(self.put(self.event(E=event)), "applied")
                self.assertFalse(self.gate.release_bootstrap(self.gen, now_ms=10019))
                self.assertIsNone(self.gate.quote(now_ms=10020))
                self.assertTrue(self.gate.release_bootstrap(self.gen, now_ms=10020))
                self.assertFalse(self.gate.release_bootstrap(self.gen, now_ms=10050))
                self.assertTrue(self.gate.sample_liquidity(now_ms=10021))
                self.assertEqual(len(self.gate.liquidity_history(through_ms=10021)), 1)

    def test_samples_are_bounded(self):
        self.assertTrue(self.snap())
        for seq in range(21,151):
            now=10000+seq
            self.assertEqual(self.put(self.event(seq,seq,now),now),"applied")
            self.assertTrue(self.gate.sample_liquidity(now_ms=now))
        rows=self.gate.liquidity_history(through_ms=10150)
        self.assertEqual((len(rows),rows[0][1].sequence),(120,31))

    def test_snapshot_alone_never_releases_quote(self):
        self.assertEqual(self.put(),"snapshot_required")
        self.assertTrue(self.snap())
        self.assertIsNone(self.gate.quote(now_ms=10000))
        self.assertEqual(self.put(self.event(U=15)),"applied")
        q=self.gate.quote(now_ms=10003)
        self.assertEqual((q.sequence,q.bid,q.ask),(22,Decimal(100),Decimal(101)))

    def test_depth_ladder_sequence_freshness_and_imbalance(self):
        self.snap()
        self.assertIsNone(self.gate.depth(now_ms=10000))
        self.put()
        before = self.gate.depth(now_ms=10003, levels=2)
        self.assertEqual(before["visible_imbalance"], Decimal(-4)/12)
        self.assertEqual([p for p, _ in before["bids"]], [100, 99])
        self.assertEqual(before["spread"], 1)
        self.put(self.event(U=23, u=23, b=[["100","0"]]))
        self.assertEqual(self.gate.depth(now_ms=10003)["spread"], 2)
        self.assertEqual(before["bids"][0][0], 100)
        self.put(self.event(U=25,u=25))
        self.assertIsNone(self.gate.depth(now_ms=10003))
        with self.assertRaises(ValueError):
            self.gate.depth(now_ms=10003, levels=True)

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
        self.assertEqual(self.gate.reason_detail, "outside_snapshot_coverage")
        gen=self.gate.begin()
        self.assertIsNone(self.gate.reason_detail)
        self.snap(gen,seq=22)
        self.assertEqual(self.put(self.event(U=23,u=23,b=[["101","9"]]),gen=gen),
                         "invalid_or_exhausted_book")
        self.assertEqual(self.gate.reason_detail, "crossed_book")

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

    def test_disconnected_generation_cannot_publish_a_regressive_snapshot(self):
        self.assertTrue(self.snap())
        self.assertEqual(self.put(), "applied")
        self.assertEqual(self.gate.quote(now_ms=10003).sequence, 22)
        gen = self.gate.begin()
        self.assertFalse(self.snap(gen,t=10004,seq=21))
        self.assertEqual(self.gate.reason,"snapshot_sequence_regression")
        self.assertIsNone(self.gate.quote(now_ms=10004))
        gen = self.gate.begin()
        self.assertTrue(self.snap(gen,t=10005,seq=22))
        self.assertIsNone(self.gate.quote(now_ms=10005))
        self.assertEqual(self.put(self.event(23,23,E=10005),now=10006,gen=gen),"applied")
        self.assertEqual(self.gate.quote(now_ms=10006).sequence,23)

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

class DepthExtremaDifferential(unittest.TestCase):
    def test_incremental_book_matches_full_price_scan_for_seeded_mutations(self):
        from random import Random
        rng = Random(20261210)
        gate = SpotDepthGate("ETHUSDT")
        gen = gate.begin()
        bids = {Decimal(p): Decimal(1) for p in range(50, 100)}
        asks = {Decimal(p): Decimal(1) for p in range(101, 151)}
        gate.snapshot(gen, {"lastUpdateId":1,
                           "bids":[[str(p),str(n)] for p,n in bids.items()],
                           "asks":[[str(p),str(n)] for p,n in asks.items()]},
                      received_at_ms=1000)
        for seq in range(2,10002):
            b = []; a = []
            for out, side, domain in ((b,bids,range(51,100)), (a,asks,range(101,150))):
                # Leave one safety level per side, frequently remove and replace the best.
                chosen = rng.sample(domain, 3)
                candidate = max(side) if out is b else min(side)
                if candidate in domain and seq % 7 == 0 and candidate not in chosen:
                    chosen.append(int(candidate))
                for price in chosen:
                    quantity = rng.choice((0,0,1,2))
                    out.append([str(price),str(quantity)])
                    if quantity:
                        side[Decimal(price)] = Decimal(quantity)
                    else:
                        side.pop(Decimal(price),None)
            now = 1000+seq
            self.assertEqual(gate.update(gen, {"e":"depthUpdate","s":"ETHUSDT",
                "U":seq,"u":seq,"E":now,"b":b,"a":a},received_at_ms=now),"applied")
            quote = gate.quote(now_ms=now)
            self.assertEqual((quote.bid, quote.ask,quote.sequence),(max(bids), min(asks),seq))
