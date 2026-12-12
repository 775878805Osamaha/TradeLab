"""Fixture-injected queue saturation with actual Spot books and snapshots."""
import asyncio
from contextlib import asynccontextmanager
import json
import unittest
from unittest.mock import patch

from binance_combined_research import CombinedBackpressure, _Subscription, combined_hold
from binance_live_smoke import ms_now
from binance_stability import WireDepth
from test_binance_combined_research import depth, frame, gates


class IsolatedOverflowTests(unittest.IsolatedAsyncioTestCase):
    async def trial(self, *, repair, give_ticket=True, stale=False, restrict_rest=False):
        by_symbol = gates()
        symbols = tuple(by_symbol)
        sequences = dict.fromkeys(symbols, 100)
        overflow_at = {}
        sibling_during_repair = []
        failed_quote_during_repair = []
        starts_by_symbol = dict.fromkeys(symbols, 0)
        ticket_attempts = []
        turns = 0

        def allow_once():
            ticket_attempts.append(True)
            return give_ticket and len(ticket_attempts) == 1

        async def recv():
            nonlocal turns
            await asyncio.sleep(.002)
            if not overflow_at and all(g.quote(now_ms=ms_now()) for g in by_symbol.values()):
                symbol = symbols[0]
                sequences[symbol] += 1
                overflow_at.update({s: g.last_published_sequence for s, g in by_symbol.items()})
                oversized_btc = json.loads(frame(symbol, sequences[symbol]))
                oversized_btc["data"]["b"] = [["100","1"]] * 100
                return json.dumps(oversized_btc)
            symbol = symbols[turns%len(symbols)]
            turns += 1
            sequences[symbol] += 1
            return frame(symbol, sequences[symbol])

        @asynccontextmanager
        async def connect():
            yield type("Wire", (), {"recv": staticmethod(recv)})()

        async def snapshot(symbol):
            starts_by_symbol[symbol] += 1
            if symbol == symbols[0] and starts_by_symbol[symbol] > 1:
                sibling_during_repair.append(by_symbol[symbols[1]].quote(now_ms=ms_now()))
                failed_quote_during_repair.append(by_symbol[symbols[0]].quote(now_ms=ms_now()))
                if restrict_rest:
                    from urllib.error import HTTPError
                    raise HTTPError(None, 429, "", {}, None)
                if stale:
                    return depth(overflow_at[symbol])
            return depth(sequences[symbol])

        with patch("binance_combined_research._QUEUE_BYTES", 512):
            r = await asyncio.wait_for(combined_hold(
                by_symbol, .07, connect=connect, snapshot=snapshot, blocked=asyncio.Event(),
                catch_up=True, take_symbol_repair=allow_once, repair_overflow=repair), timeout=1.5)
        return r, overflow_at, starts_by_symbol, ticket_attempts, sibling_during_repair, failed_quote_during_repair

    async def test_control_default_fences_both_symbols(self):
        r, _, starts, _, _, _ = await self.trial(repair=False)
        self.assertEqual(r["error"], {"error": "CombinedBackpressure"})
        self.assertTrue(r["wire_failure_fence"]["all_quotes_revoked"])
        self.assertEqual(starts, {"BTCUSDT": 1, "ETHUSDT": 1})

    async def test_repair_fences_only_btc_and_resumes_after_fresh_rest_bridge(self):
        r, prior, starts, tickets, sibling, failed = await self.trial(repair=True)
        self.assertTrue(all(q and q.sequence >= prior["ETHUSDT"] for q in sibling))
        self.assertTrue(sibling)
        self.assertEqual(failed, [None])
        self.assertEqual(tickets, [True])
        self.assertEqual(starts, {"BTCUSDT": 2, "ETHUSDT": 1})
        self.assertNotIn("wire_failure_fence", r)
        self.assertEqual([row["status"] for row in r["symbols"].values()], ["verified_hold"]*2)
        self.assertTrue(all(q["quote_safety_violations"] == 0
                            and q["nonmonotonic_accepted_sequence"] == 0
                            for q in r["symbols"].values()))
        self.assertTrue(all(r["no_quotes_after_disconnect"].values()))
        receipt = r["isolated_subscription_overflow"]["BTCUSDT"][0]
        self.assertTrue(receipt["rebootstrap_started"])
        self.assertGreater(receipt["snapshot_floor"], prior["BTCUSDT"])
        self.assertGreaterEqual(r["symbols"]["BTCUSDT"]["snapshot_sequence"], receipt["snapshot_floor"])
        self.assertGreaterEqual(receipt["fence_to_fresh_quote_ms"], 0)
        self.assertGreater(r["symbols"]["BTCUSDT"]["first_valid_sequence"], prior["BTCUSDT"])
        self.assertEqual(r["isolated_subscription_overflow"]["ETHUSDT"], [])

    async def test_no_ticket_leaves_btc_fenced_and_eth_uninterrupted(self):
        r, _, starts, tickets, _, _ = await self.trial(repair=True, give_ticket=False)
        self.assertEqual(tickets, [True])
        self.assertEqual(starts, {"BTCUSDT": 1, "ETHUSDT": 1})
        self.assertEqual(r["symbols"]["BTCUSDT"]["error"], {"error": "CombinedBackpressure"})
        self.assertEqual(r["symbols"]["ETHUSDT"]["status"], "verified_hold")
        self.assertFalse(r["isolated_subscription_overflow"]["BTCUSDT"][0]["rebootstrap_started"])

    async def test_stale_rest_does_not_republish_btc_and_keeps_eth(self):
        r, _, starts, _, _, _ = await self.trial(repair=True, stale=True)
        candidate = r["symbols"]["BTCUSDT"]
        self.assertEqual(candidate["accepted_diffs"], 0)
        self.assertEqual(candidate["error"], {"error": "SnapshotBehindStream"})
        self.assertEqual(starts, {"BTCUSDT": 3, "ETHUSDT": 1})
        self.assertEqual(r["symbols"]["ETHUSDT"]["status"], "verified_hold")
        self.assertNotIn("fence_to_fresh_quote_ms", r["isolated_subscription_overflow"]["BTCUSDT"][0])

    async def test_provider_restriction_still_revokes_both(self):
        r, _, _, _, _, _ = await self.trial(repair=True, restrict_rest=True)
        self.assertTrue(r["provider_restriction_observed"])
        self.assertTrue(all(r["no_quotes_after_disconnect"].values()))

    async def test_floor_captures_discarded_queue_and_later_skipped_intervals(self):
        pipe = _Subscription()
        pipe.observe_sequence({"U":2000, "u":2005})  # already in the private REST buffer
        queued = {"U":900, "u":901}
        pipe.observe_sequence(queued)
        pipe.enqueue(WireDepth(queued,100), 0)
        pipe.observe_sequence({"U":101, "u":101})   # this event overflows
        pipe.isolate_overflow(offset_ms=1)
        pipe.fenced_drop({"U":2008,"u":2009})
        self.assertFalse(pipe.active)
        self.assertEqual(pipe.bytes_pending, 0)
        with self.assertRaises(CombinedBackpressure):
            await pipe.recv_timestamped()
        self.assertEqual(pipe.take_overflow_fence(), {
            "offset_ms": 1, "discarded_wire_diffs": 3, "snapshot_floor": 2009})
        self.assertEqual(pipe.retired_frames, 1)
