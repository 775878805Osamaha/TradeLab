"""Recover an exhausted coverage envelope without accepting an unsafe quote."""
import asyncio
from contextlib import asynccontextmanager
import json
import unittest

from binance_combined_research import combined_hold
from binance_live_smoke import ms_now
from test_binance_combined_research import depth, frame, gates


class SnapshotCoverageRecoveryTests(unittest.IsolatedAsyncioTestCase):
    async def exercise(self, *, enabled, problem):
        books = gates()
        seq = dict(BTCUSDT=100, ETHUSDT=10000)
        calls, tickets, wire_opens, peer_during_repair = [], [], [], []
        index = 0

        async def recv():
            nonlocal index
            await asyncio.sleep(.003)
            symbol = tuple(seq)[index % 2]
            index += 1
            seq[symbol] += 1
            raw = frame(symbol, seq[symbol])
            if index == 11:
                row = json.loads(raw)
                row["data"]["b"] = ([["100", "0"], ["99", "1"]] if problem == "coverage"
                                    else [["101", "1"]])
                raw = json.dumps(row)
            return raw

        @asynccontextmanager
        async def connect():
            wire_opens.append(True)
            yield type("Socket", (), {"recv": staticmethod(recv)})()

        async def snapshot(symbol):
            calls.append(symbol)
            if calls.count("BTCUSDT") > 1 and symbol == "BTCUSDT":
                self.assertIsNone(books["BTCUSDT"].quote(now_ms=ms_now()))
                peer_during_repair.append(books["ETHUSDT"].quote(now_ms=ms_now()))
            return depth(seq[symbol])

        def ticket():
            tickets.append(True)
            return len(tickets) == 1

        out = await combined_hold(books, .14, connect=connect, snapshot=snapshot,
                                  blocked=asyncio.Event(), take_symbol_repair=ticket,
                                  catch_up=True, repair_coverage=enabled)
        self.assertEqual(wire_opens, [True])
        self.assertTrue(all(out["no_quotes_after_disconnect"].values()))
        self.assertEqual(out["symbols"]["ETHUSDT"]["status"], "verified_hold")
        return out["symbols"], tickets, calls, peer_during_repair

    async def test_opt_in_only_resnapshots_and_revalidates_with_rejected_sequence_floor(self):
        base, tickets, calls, _ = await self.exercise(enabled=False, problem="coverage")
        self.assertEqual(tickets, [])
        self.assertEqual(calls.count("BTCUSDT"), 1)
        self.assertEqual(base["BTCUSDT"]["gate_detail"], "outside_snapshot_coverage")
        out, tickets, calls, peer = await self.exercise(enabled=True, problem="coverage")
        self.assertEqual(tickets, [True])
        self.assertEqual(calls.count("BTCUSDT"), 2)
        btc = out["BTCUSDT"]
        old = btc["same_wire_repair"]["first"]
        self.assertEqual(btc["same_wire_repair"]["trigger"], "outside_snapshot_coverage")
        self.assertEqual(btc["status"], "verified_hold")
        self.assertGreaterEqual(btc["snapshot_sequence_floor"], old["failed_diff_sequence"])
        self.assertGreater(btc["first_valid_sequence"], old["last_valid_sequence"])
        self.assertEqual(btc["quote_safety_violations"], 0)
        self.assertIsNotNone(peer[0])

    async def test_crossed_book_is_not_coverage_and_remains_blocked(self):
        out, tickets, calls, _ = await self.exercise(enabled=True, problem="crossed")
        self.assertEqual(tickets, [])
        self.assertEqual(calls.count("BTCUSDT"), 1)
        self.assertEqual(out["BTCUSDT"]["gate_detail"], "crossed_book")
