"""Opt-in snapshots overlap transport setup, never the publication fence."""
import asyncio
from contextlib import asynccontextmanager
import json
import time
import unittest
from unittest.mock import patch
from urllib.parse import parse_qs, urlsplit

from binance_attributed_research import attributed_run
from binance_combined_research import combined_hold
from test_binance_attributed_research import response_args
from test_binance_combined_research import depth, frame

_BTC, _ETH = "BTCUSDT", "ETHUSDT"


class OverlappedSetupTests(unittest.IsolatedAsyncioTestCase):
    async def fixture(self, *, overlap, stale=False, broken_wire=False, restricted=False):
        sequence = {_BTC: 100, _ETH: 100}
        call_counts = dict.fromkeys(sequence, 0)
        started, reports = dict.fromkeys(sequence, False), []
        pre_open_calls, cancelled, fence_peek = [], [], []
        turned = 0

        async def receive():
            nonlocal turned
            await asyncio.sleep(.002)
            symbol = (_BTC, _ETH)[turned % 2]
            turned += 1
            sequence[symbol] += 1
            return frame(symbol, sequence[symbol])

        @asynccontextmanager
        async def connect():
            await asyncio.sleep(.01)  # fixture transport, not provider latency
            pre_open_calls.append(started.copy())
            if broken_wire:
                raise TimeoutError()
            yield type("Wire", (), {"recv": staticmethod(receive)})()

        async def run(args):
            path, url = response_args(args)
            parsed = urlsplit(url)
            self.assertEqual(parsed.netloc, "data-api.binance.vision")
            self.assertEqual(parsed.path, "/api/v3/depth")
            self.assertEqual(args[args.index("--connect-timeout") + 1], "11")
            self.assertEqual(args[args.index("--max-time") + 1], "11")
            symbol = parse_qs(parsed.query)["symbol"][0]
            call_counts[symbol] += 1
            started[symbol] = True
            if broken_wire:
                try:
                    await asyncio.sleep(10)
                finally:
                    cancelled.append(symbol)
            if restricted and symbol == _BTC:
                return 56, b'{"http_connect":503}\n', b""
            if stale and symbol == _BTC and call_counts[symbol] == 2:
                fence_peek.append({s: g.quote(now_ms=time.time_ns() // 10**6)
                                   is None for s, g in reports[-1].items()})
            snap_seq = (99 if stale and symbol == _BTC and call_counts[symbol] == 1
                        else sequence[symbol])
            path.write_text(json.dumps(depth(snap_seq)))
            return 0, b'{"response_code":200}\n', b""

        async def local_hold(gates, _seconds, **options):
            reports.append(gates)
            return await combined_hold(gates, .48, **options)

        with patch("binance_attributed_research.combined_hold", local_hold):
            receipt = await attributed_run((_BTC, _ETH), (10,), 0, connect=connect, runner=run,
                                           overlap_snapshot_setup=overlap)
        return receipt, call_counts, pre_open_calls, cancelled, fence_peek

    async def test_default_starts_only_after_wire_candidate_starts_concurrently(self):
        for overlap in (False, True):
            with self.subTest(overlap=overlap):
                row, calls, pre, _, _ = await self.fixture(overlap=overlap)
                self.assertTrue(row["all_sessions_passed"])
                self.assertEqual(pre, [{_BTC: overlap, _ETH: overlap}])
                self.assertEqual(calls, {_BTC: 1, _ETH: 1})
                hold, = row["ordered_holds"]
                self.assertEqual("overlapped_snapshot_setup" in hold, overlap)
                self.assertEqual({report["quote_safety_violations"] for report in
                                  hold["symbols"].values()}, {0})
                self.assertEqual({report["nonmonotonic_accepted_sequence"] for report in
                                  hold["symbols"].values()}, {0})
                self.assertTrue(all(hold["no_quotes_after_disconnect"].values()))

    async def test_early_snapshot_below_floor_keeps_healthy_peer_live(self):
        row, calls, _, _, peek = await self.fixture(overlap=True, stale=True)
        self.assertTrue(row["all_sessions_passed"])
        self.assertEqual(calls, {_BTC: 2, _ETH: 1})
        self.assertEqual(peek, [{_BTC: True, _ETH: False}])
        btc, eth = (row["ordered_holds"][0]["symbols"][s] for s in (_BTC, _ETH))
        self.assertEqual(btc["snapshot_attempts"][0]["failure"], {"error": "SnapshotBehindStream"})
        self.assertGreaterEqual(btc["snapshot_sequence"], btc["snapshot_sequence_floor"])
        self.assertEqual(eth["generation"], 1)

    async def test_aborted_wire_cancels_unclaimed_rest_without_publication(self):
        row, calls, _, cancelled, _ = await self.fixture(overlap=True, broken_wire=True)
        self.assertFalse(row["all_sessions_passed"])
        self.assertEqual(calls, {_BTC: 1, _ETH: 1})
        self.assertCountEqual(cancelled, [_BTC, _ETH])
        hold, = row["ordered_holds"]
        self.assertEqual(hold["symbols"], {})
        self.assertTrue(all(hold["no_quotes_after_disconnect"].values()))
        self.assertEqual(hold["overlapped_snapshot_setup"]["unclaimed_symbols"], 2)
        self.assertTrue(all(r["cancelled"] for r in hold["actual_rest_transports"]))

    async def test_observed_rest_refusal_fences_every_generation(self):
        row, calls, _, _, _ = await self.fixture(overlap=True, restricted=True)
        self.assertFalse(row["all_sessions_passed"])
        self.assertTrue(row["provider_or_proxy_restricted"])
        self.assertEqual(calls, {_BTC: 1, _ETH: 0})
        hold, = row["ordered_holds"]
        self.assertEqual(hold["symbols"], {})
        self.assertTrue(all(hold["no_quotes_after_disconnect"].values()))

    async def test_never_combines_experiment_with_other_rest_variants(self):
        for flag in ("paired_snapshot", "fast_first_rest"):
            with self.assertRaisesRegex(ValueError, "unchanged setup cap"):
                await attributed_run((_BTC,), (10,), 0, overlap_snapshot_setup=True, **{flag: True})
