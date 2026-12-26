from concurrent.futures import ThreadPoolExecutor
from dataclasses import replace
from datetime import timedelta
from decimal import Decimal as D
import unittest

import test_paper
from paper import PaperError


class ManagementTests(unittest.TestCase):
    setUp = test_paper.PaperBrokerTest.setUp
    quote = test_paper.PaperBrokerTest.quote
    reopen = test_paper.PaperBrokerTest.reopen

    def enter(self):
        self.position = self.broker.submit(self.order, self.quote())
        self.now += timedelta(seconds=1)
        self.up = self.quote("110", "111")

    def reduce(self, key="cut"):
        return self.broker.manage(key, "intent-1", 0, self.up, reduce_by="1")

    def test_restart_partial_and_cash(self):
        self.enter()
        fill = self.reduce()
        self.broker = self.reopen()
        self.assertEqual(fill, self.reduce())
        self.assertEqual(D(fill["remaining"]), D(self.position["qty"]) - 1)
        self.now += timedelta(seconds=1)
        final = self.broker.mark(self.quote("121", "122"))
        self.assertEqual("target", final["reason"])
        self.assertEqual(D(self.broker.status()["cash"]), 10000+D(fill["pnl"])+D(final["pnl"]))

    def test_concurrent_revision(self):
        self.enter()
        def attempt(key):
            try:
                return self.reduce(key)["reason"]
            except PaperError as exc:
                return str(exc)
        with ThreadPoolExecutor(2) as pool:
            self.assertCountEqual(["manual", "stale position"], pool.map(attempt, ["a","b"]))

    def test_expired(self):
        self.db = self.db.with_name("expiry.sqlite")
        broker = self.reopen(approved=(replace(self.approved[0], expires_at=self.now),))
        self.assertEqual("approval_expired", broker.submit(self.order, self.quote())["reason"])

    def test_break_even_after_both_fees_and_slippage(self):
        self.enter()
        p = self.broker.manage("protect","intent-1",0,self.up,break_even=True)
        self.now += timedelta(seconds=1)
        self.assertGreaterEqual(D(self.broker.mark(self.quote(p["stop"],"110"))["pnl"]),0)

    def test_trail_persists_and_halt_allows_exit(self):
        self.enter()
        self.broker.manage("protect","intent-1",0,self.up,trail="3")
        self.broker = self.reopen()
        self.broker.emergency_halt()
        for bid in ("115","113","111"):
            self.now += timedelta(seconds=1)
            fill = self.broker.mark(self.quote(bid,"116"))
        self.assertEqual("stop",fill["reason"])
        self.assertEqual("111",fill["bid"])
        self.assertIsNone(self.broker.status()["position"])

    def test_stop_precedes_reduction(self):
        self.enter()
        self.up = self.quote("90","91")
        self.assertEqual("stop",self.reduce()["reason"])
        self.assertIsNone(self.broker.status()["position"])

    def test_stale_and_bad_lot_rollback(self):
        self.enter()
        before = self.broker.status()
        for q, amount in ((self.quote(age=31),"1"),(self.up,"0.0001"),(self.up,"999")):
            with self.assertRaises(PaperError):
                self.broker.manage("cut","intent-1",0,q,reduce_by=amount)
        self.assertEqual(before,self.broker.status())

    def test_depth_fill_dust_freshness_and_consumption(self):
        from spot_feed import SpotDepthGate
        gate = SpotDepthGate("ETHUSDT")
        gen = gate.begin()
        now = int(self.now.timestamp()*1000)
        self.assertTrue(gate.snapshot(gen, {"lastUpdateId":2, "bids":[["99","1"]],
            "asks":[["100","0.3079"]]}, received_at_ms=now))
        with self.assertRaisesRegex(PaperError, "unavailable"):
            self.broker.submit_spot_depth(self.order, gate)
        event = dict(e="depthUpdate",s="ETHUSDT",U=3,u=3,E=now,b=[["99","2"]],a=[])
        self.assertEqual(gate.update(gen,event,received_at_ms=now), "applied")
        fill = self.broker.submit_spot_depth(self.order, gate)
        self.assertEqual(fill["qty"], "0.307")
        self.assertTrue(fill["partial"])
        self.assertEqual(D(fill["qty"])+D(fill["cancelled_qty"]),D(fill["requested_qty"]))
        self.broker = self.reopen()
        self.assertEqual(self.broker.submit_spot_depth(self.order, gate),fill)
        self.broker.manage("flat","intent-1",0,self.quote(),reduce_by="0.307")
        other = replace(self.order,request_id="intent-2")
        self.assertEqual(self.broker.submit_spot_depth(other, gate)["reason"],"depth_already_consumed")
        self.now += timedelta(seconds=6)
        with self.assertRaisesRegex(PaperError,"unavailable"):
            self.broker.submit_spot_depth(other, gate)
