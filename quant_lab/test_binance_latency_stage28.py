"""Boundaries and unchanged retry budget for an opt-in setup deadline experiment."""
import asyncio
import json
from pathlib import Path
import unittest
from unittest.mock import patch

from binance_attributed_research import attributed_run, attributed_snapshot
from binance_stability import session
from spot_feed import SpotDepthGate
from test_binance_combined_research import depth


class Stage28LatencyTests(unittest.IsolatedAsyncioTestCase):
    async def test_first_is_capped_only_for_setup_retry_restores_original_budget(self):
        calls = []

        async def curl(args):
            url = args[-1]
            settings = tuple(args[args.index(k)+1] for k in ("--connect-timeout", "--max-time"))
            calls.append((url, settings))
            if settings[0] == "7":
                return 28, b'{"proxy_used":1}\n', b"00:00:00.000000 > CONNECT redacted\n"
            Path(args[args.index("--output")+1]).write_text(json.dumps(depth(100)))
            return 0, b'{"response_code":200,"http_connect":200}\n', b""

        async def consumer(gates, hold, *, snapshot, **kwargs):
            for symbol in gates:
                with self.assertRaises(TimeoutError):
                    await snapshot(symbol)
                self.assertEqual(await snapshot(symbol), depth(100))
                self.assertIsNone(gates[symbol].last_published_sequence)
            return {"status": "finished", "symbols": {}}

        with patch("binance_attributed_research.combined_hold", side_effect=consumer):
            result = await attributed_run(("BTCUSDT", "ETHUSDT"), (10,), 0, depth=1000,
                                          runner=curl, fast_first_rest=True, deadline_policy="split")
        self.assertEqual([budget for _, budget in calls], [("7", "15"), ("11", "15")] * 2)
        self.assertEqual(calls[0][0], calls[1][0])
        self.assertEqual(calls[2][0], calls[3][0])
        rows = result["ordered_holds"][0]["actual_rest_transports"]
        self.assertEqual([row["fast_first_setup"] for row in rows], [True, False] * 2)
        for row in rows:
            self.assertGreaterEqual(row["local_total_wall_ms"], row["subprocess_wall_ms"])
        self.assertEqual(rows[0]["deadline_evidence"]["last_observed_boundary"],
                         "connect_request_observed_reply_unobserved")
        self.assertGreaterEqual(rows[1]["json_decode_wall_ms"], 0)

    async def test_snapshot_declared_failure_leaves_unmeasured_phases_null(self):
        async def malformed():
            return {"lastUpdateId": 100, "bids": [], "asks": []}

        event = {"e": "depthUpdate", "s": "BTCUSDT", "a": [], "b": [],
                 "U": 100, "u": 100, "E": 1}

        class Wire:
            async def __aenter__(self):
                return self

            async def __aexit__(self, *exc):
                return None

            async def recv(self):
                if not getattr(self, "first", False):
                    self.first = True
                    return json.dumps(event)
                await asyncio.Future()

        out = await session(SpotDepthGate("BTCUSDT"), 0, connect=Wire,
                            snapshot=malformed, catch_up=True)
        phases = out["local_publication_phases_ms"]
        self.assertGreaterEqual(phases["first_depth_frame_wait"], 0)
        self.assertGreaterEqual(phases["snapshot_fetch_retries_and_buffering"], 0)
        self.assertIsNone(phases["snapshot_book_validation"])
        self.assertIsNone(phases["sequence_bridge_and_private_catchup"])
        self.assertIsNone(phases["connect_to_fresh_quote"])
        self.assertTrue(out["no_quote_after_disconnect"])
