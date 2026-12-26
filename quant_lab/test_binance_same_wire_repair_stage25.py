"""Actual gate + event-pump proof for bounded same-wire gap recovery."""

import asyncio
from contextlib import asynccontextmanager
import unittest
from urllib.error import HTTPError

from binance_combined_research import combined_hold
from binance_live_smoke import ms_now
from binance_stability import SnapshotProxyRefusal, _retry_snapshot_error
from binance_attributed_research import attributed_run
from test_binance_combined_research import depth, frame, gates
from unittest.mock import patch


class SameWireGapRepairTest(unittest.IsolatedAsyncioTestCase):
    async def exercise(self, *, enabled, mode="clean"):
        orderbooks = gates()
        btc = orderbooks["BTCUSDT"]
        eth = orderbooks["ETHUSDT"]
        seq = {"BTCUSDT": 100, "ETHUSDT": 100_000}
        calls, broken, seen_eth = [], [], []
        budget = []
        transport_open_count = 0
        stop_pump = asyncio.Event()
        frame_no = 0
        failed_seq = 0
        second_gap_sequence = None

        async def recv():
            nonlocal frame_no, failed_seq, second_gap_sequence
            # This case tests the provider response, not wire pacing. Yield
            # fairly without spending the short hold on 25 timer wakeups.
            await asyncio.sleep(0 if mode == "rate_limit" else .003)
            symbol = tuple(seq)[frame_no % 2]
            frame_no += 1
            # Inject the second gap only after the actual repair publishes.
            # A hard-coded late frame races the repaired session's hold timer.
            repaired_quote = (btc.quote(now_ms=ms_now())
                              if mode == "second_gap" and symbol == "BTCUSDT"
                              and failed_seq and second_gap_sequence is None else None)
            second_gap = repaired_quote is not None and repaired_quote.sequence > failed_seq
            gap = frame_no == 25 or second_gap
            seq[symbol] += 2 if gap else 1
            if second_gap:
                second_gap_sequence = seq[symbol]
            if frame_no == 25:
                failed_seq = seq[symbol]
            if failed_seq and symbol == "ETHUSDT":
                quote = eth.quote(now_ms=ms_now())
                if quote:
                    seen_eth.append((eth.generation, quote.sequence))
            return frame(symbol, seq[symbol])

        @asynccontextmanager
        async def connect():
            nonlocal transport_open_count
            transport_open_count += 1
            try:
                yield type("Socket", (), {"recv": staticmethod(recv)})()
            finally:
                self.assertIsNone(btc.quote(now_ms=ms_now()))
                self.assertIsNone(eth.quote(now_ms=ms_now()))
                stop_pump.set()

        async def snapshot(symbol):
            calls.append(symbol)
            if symbol == "BTCUSDT" and calls.count(symbol) > 1:
                broken.append((btc.quote(now_ms=ms_now()), btc.last_published_sequence))
                if mode == "rate_limit":
                    raise HTTPError("https://example.invalid", 429, "limited", {}, None)
                if mode == "snapshot_behind":
                    return depth(failed_seq-1)
                await asyncio.sleep(.028)
                return depth(seq[symbol]) | {"bids": [["100", "19"]]}
            return depth(seq[symbol])

        def take():
            budget.append(None)
            return len(budget) == 1

        report = await asyncio.wait_for(combined_hold(
            orderbooks, .21, connect=connect, snapshot=snapshot, blocked=asyncio.Event(),
            take_symbol_repair=take if enabled else None,
        ), timeout=3)
        if mode == "second_gap":
            self.assertIsNotNone(second_gap_sequence, "repair never published before next gap")
            self.assertEqual(report["symbols"]["BTCUSDT"]["failed_diff_sequence"],
                             second_gap_sequence)
        self.assertEqual(transport_open_count, 1)
        self.assertTrue(stop_pump.is_set())
        self.assertTrue(all(report["no_quotes_after_disconnect"].values()))
        for session in report["symbols"].values():
            self.assertEqual(session["quote_safety_violations"], 0)
            self.assertEqual(session["nonmonotonic_accepted_sequence"], 0)
        return report, calls, broken, seen_eth, failed_seq

    async def test_controlled_repair_restores_only_gap_symbol_in_same_wire(self):
        base, calls, _, _, _ = await self.exercise(enabled=False)
        self.assertEqual(base["symbols"]["BTCUSDT"]["status"], "sequence_gap")
        self.assertEqual(calls.count("BTCUSDT"), 1)
        trial, calls, broken, eth_quotes, floor = await self.exercise(enabled=True)
        self.assertGreater(len(eth_quotes), 5)
        self.assertEqual(len(set(g for g, _ in eth_quotes)), 1)
        self.assertEqual(calls.count("BTCUSDT"), 2)
        self.assertEqual(calls.count("ETHUSDT"), 1)
        btc, eth = trial["symbols"]["BTCUSDT"], trial["symbols"]["ETHUSDT"]
        self.assertEqual(btc["status"], "verified_hold")
        self.assertEqual(eth["status"], "verified_hold")
        first = btc["same_wire_repair"]["first"]
        self.assertEqual(first["status"], "sequence_gap")
        self.assertEqual(first["failed_diff_sequence"], floor)
        self.assertNotEqual(first["generation"], btc["generation"])
        self.assertEqual(broken, [(None, first["last_valid_sequence"])])
        self.assertGreater(btc["first_valid_sequence"], floor)
        self.assertGreaterEqual(btc["snapshot_sequence_floor"], floor)

    async def test_snapshot_behind_rejected_and_no_publish(self):
        report, calls, broken, _, floor = await self.exercise(enabled=True, mode="snapshot_behind")
        self.assertEqual(calls.count("BTCUSDT"), 3)  # pre-existing bounded REST retry
        self.assertTrue(all(quote is None for quote, _ in broken))
        btc = report["symbols"]["BTCUSDT"]
        self.assertEqual(btc["error"], {"error": "SnapshotBehindStream"})
        self.assertIsNone(btc.get("first_valid_sequence"))
        self.assertGreaterEqual(btc["snapshot_sequence_floor"], floor)

    async def test_second_gap_cannot_produce_a_third_generation(self):
        report, calls, broken, _, floor = await self.exercise(enabled=True, mode="second_gap")
        btc = report["symbols"]["BTCUSDT"]
        self.assertEqual(btc["status"], "sequence_gap")
        self.assertGreater(btc["failed_diff_sequence"], floor)
        self.assertEqual(calls.count("BTCUSDT"), 2)
        self.assertIsNone(broken[0][0])

    async def test_proxy_connect_502_never_retried_as_a_provider_502(self):
        self.assertFalse(_retry_snapshot_error(
            SnapshotProxyRefusal("https://example.invalid", 502, "limited", {}, None)))
        self.assertTrue(_retry_snapshot_error(
            HTTPError("https://example.invalid", 502, "origin failure", {}, None)))

    async def test_provider_limit_during_repair_terminates_route(self):
        report, calls, broken, _, _ = await self.exercise(enabled=True, mode="rate_limit")
        self.assertEqual(calls.count("BTCUSDT"), 2)
        self.assertTrue(report["provider_restriction_observed"])
        self.assertEqual(report["status"], "blocked")
        self.assertIsNone(broken[0][0])

    async def test_attributed_repair_budget_spans_holds_and_both_symbols(self):
        tickets = []

        async def fake_hold(gates, seconds, *, take_symbol_repair, **_kwargs):
            tickets.append([take_symbol_repair() for _ in gates])
            return {"status": "finished", "symbols": {}, "no_quotes_after_disconnect": {
                symbol: True for symbol in gates}}

        async def pause(_seconds):
            return None

        with patch("binance_attributed_research.combined_hold", fake_hold):
            report = await attributed_run(("BTCUSDT", "ETHUSDT"), (10, 10), 3,
                                          pause=pause, repair_gap_once=True)
        self.assertEqual(tickets, [[True, False], [False, False]])
        self.assertEqual(report["same_wire_symbol_repairs_started"], 1)
