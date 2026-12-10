import asyncio
from contextlib import asynccontextmanager
import json
import unittest
from urllib.error import HTTPError
from unittest.mock import patch

from binance_combined_research import (
    CombinedBackpressure, CombinedProtocolError, CombinedServerShutdown, _Subscription, combined_hold, combined_run, decode_frame,
    subscription_names, websocket_combined,
)
from binance_live_smoke import ms_now
from binance_stability import SnapshotBufferBytes, WireDepth, _read_timestamped, fetch_snapshot_buffered
from spot_feed import SpotDepthGate


def gates():
    return {s: SpotDepthGate(s) for s in ("BTCUSDT", "ETHUSDT")}


def frame(symbol, sequence, *, actual=None, now=None):
    return json.dumps({"stream": symbol.lower()+"@depth@100ms",
                       "data": {"e":"depthUpdate", "s": actual or symbol, "E": now or ms_now(),
                                "U":sequence, "u":sequence, "a":[], "b":[]}})


def depth(seq):
    return {"lastUpdateId": seq, "bids": [["100","1"]], "asks": [["101","1"]]}


class EnvelopeTest(unittest.TestCase):
    def test_verified_domains_and_fixed_official_endpoint(self):
        names = subscription_names(gates())
        self.assertEqual(decode_frame(frame("ETHUSDT", 41), names)[0], "ETHUSDT")
        connect = unittest.mock.Mock()
        with patch.dict("sys.modules", {"websockets": type("WS", (), {"connect": connect})()}):
            websocket_combined(gates())
        self.assertEqual(connect.call_args.args[0], "wss://data-stream.binance.vision/"
                         "stream?streams=btcusdt@depth@100ms/ethusdt@depth@100ms")
        for s in (("BTCUSDT","BTCUSDT"), ("ABC/X",), (), ("BTCUSDT","ETHUSDT","SOLUSDT")):
            with self.subTest(s=s), self.assertRaises(ValueError):
                subscription_names(s)

    def test_documented_shutdown_is_reported_as_control_not_malformed_depth(self):
        raw = '{"stream":"!serverShutdown","data":{"e":"serverShutdown","E":100,"T":200}}'
        with self.assertRaises(CombinedServerShutdown):
            decode_frame(raw, subscription_names(gates()))

    def test_reject_wrong_venue_shape_or_symbol_without_guessing(self):
        names = subscription_names(gates())
        for bad in (frame("SOLUSDT", 1), frame("BTCUSDT", 1, actual="ETHUSDT"),
                    '{"stream":"btcusdt@depth@100ms","data":{"e":"depthUpdate","s":"BTCUSDT","pu":2}}',
                    '{"stream":"btcusdt@depth@100ms","data":{"e":"depthUpdate","s":"BTCUSDT","s":"BTCUSDT"}}',
                    '{"unknown":"value"}', "{", b"[]" * 1_000_001, []):
            with self.assertRaises(CombinedProtocolError):
                decode_frame(bad, names)


class SafetyTest(unittest.IsolatedAsyncioTestCase):
    async def test_queue_does_not_restamp_old_frames(self):
        buffer = _Subscription()
        payload = WireDepth({"sample": 2}, 17)
        buffer.enqueue(payload, 523)
        self.assertEqual(await _read_timestamped(buffer, lambda: 24179), (payload, 523))
        self.assertEqual(buffer.bytes_pending, 0)
        self.assertEqual(buffer.high_water_bytes, 17)

    async def test_queue_byte_and_rest_buffer_caps_reject_before_publishing(self):
        buffer = _Subscription()
        with patch("binance_combined_research._QUEUE_BYTES", 6):
            frame = WireDepth({}, 4)
            buffer.enqueue(frame, 523)
            with self.assertRaises(CombinedBackpressure):
                buffer.enqueue(frame, 524)
        started = asyncio.Event()
        async def wait_for_rest():
            started.set()
            await asyncio.Event().wait()
        async def recv():
            await started.wait()
            return "12345"
        stream = type("Stream", (), {"recv":staticmethod(recv)})()
        with self.assertRaises(SnapshotBufferBytes):
            await fetch_snapshot_buffered(stream, ("123",1), [],
                                          snapshot=wait_for_rest, buffer_bytes=7)

    async def test_transport_failure_revoke_ready_gates_before_socket_exit(self):
        gate_by_symbol = gates()
        first_sync = asyncio.Event()
        all_synced = set()
        boundary = []
        kill = asyncio.Event()
        async def recv():
            await kill.wait()
            raise ConnectionResetError()
        @asynccontextmanager
        async def connect():
            try:
                yield type("Socket", (), {"recv": staticmethod(recv)})()
            finally:
                boundary.append([g.quote(now_ms=1001) for g in gate_by_symbol.values()])
        async def ready(g, *_args, **_kwargs):
            gen = g.begin()
            self.assertTrue(g.snapshot(gen, depth(10), received_at_ms=1001))
            data = json.loads(frame(g.symbol,11,now=1001))["data"]
            self.assertEqual(g.update(gen,data,received_at_ms=1001), "applied")
            self.assertEqual(g.quote(now_ms=1001).sequence, 11)
            all_synced.add(g.symbol)
            if len(all_synced) == 2:
                first_sync.set()
            await asyncio.Event().wait()
        with patch("binance_combined_research.session", ready):
            task = asyncio.create_task(combined_hold(gate_by_symbol, 10, connect=connect,
                                                    snapshot=None, blocked=asyncio.Event(),
                                                    clock=lambda:1001))
            await asyncio.wait_for(first_sync.wait(), timeout=1)
            kill.set()
            result = await asyncio.wait_for(task, timeout=2)
        self.assertEqual(result["error"], {"error":"ConnectionResetError"})
        self.assertEqual(result["status"], "blocked")
        self.assertEqual(boundary, [[None,None]])
        self.assertEqual(result["no_quotes_after_disconnect"], {"BTCUSDT":True, "ETHUSDT":True})

    async def test_queue_overflow_fails_shared_wire_without_dropping(self):
        async def recv():
            return frame("BTCUSDT",11)
        @asynccontextmanager
        async def connect():
            yield type("Socket", (), {"recv": staticmethod(recv)})()
        async def no_consumer(*_args, **_kwargs):
            await asyncio.Event().wait()
        with patch("binance_combined_research.session", no_consumer):
            result = await asyncio.wait_for(combined_hold(gates(), 10, connect=connect, snapshot=None,
                                                          blocked=asyncio.Event()), timeout=1)
        self.assertEqual(result["error"], {"error":"CombinedBackpressure"})
        self.assertEqual(result["wire_diffs"], {"BTCUSDT":33,"ETHUSDT":0})
        self.assertEqual(result["queue_high_water"], {"BTCUSDT":32,"ETHUSDT":0})
        self.assertTrue(all(result["no_quotes_after_disconnect"].values()))

    async def test_cancellation_revokes_before_transport_exit(self):
        gate_by_symbol = gates()
        waiting = asyncio.Event()
        observed = []
        async def recv():
            waiting.set()
            await asyncio.Event().wait()
        @asynccontextmanager
        async def connect():
            try:
                yield type("Socket", (), {"recv": staticmethod(recv)})()
            finally:
                observed.extend(g.reason for g in gate_by_symbol.values())
        task = asyncio.create_task(combined_hold(gate_by_symbol, 10, connect=connect,
                                                snapshot=None, blocked=asyncio.Event()))
        await asyncio.wait_for(waiting.wait(), timeout=1)
        task.cancel()
        with self.assertRaises(asyncio.CancelledError):
            await asyncio.wait_for(task, timeout=1)
        self.assertEqual(observed, ["disconnected","disconnected"])

    async def test_actual_gate_gap_only_closes_affected_symbol(self):
        gate_by_symbol = gates()
        seq = {"BTCUSDT":100,"ETHUSDT":100_000}
        phase = 0
        async def recv():
            nonlocal phase
            symbol = tuple(seq)[phase % 2]
            phase += 1
            await asyncio.sleep(.005)
            seq[symbol] += 2 if phase==9 else 1
            return frame(symbol, seq[symbol])
        @asynccontextmanager
        async def connect():
            yield type("Socket", (), {"recv": staticmethod(recv)})()
        async def snapshot(symbol):
            return depth(seq[symbol])
        audit = await asyncio.wait_for(combined_hold(gate_by_symbol, .15, connect=connect,
                                                      snapshot=snapshot, blocked=asyncio.Event()),
                                       timeout=2)
        btc, eth = audit["symbols"]["BTCUSDT"], audit["symbols"]["ETHUSDT"]
        self.assertEqual(btc["status"], "sequence_gap")
        self.assertEqual(eth["status"], "verified_hold")
        self.assertGreater(eth["first_valid_sequence"], 100_000)
        self.assertGreaterEqual(eth["whole_wire_bootstrap_ms"], eth["bootstrap_ms"] - .001)
        self.assertTrue(all(audit["no_quotes_after_disconnect"].values()))
        self.assertEqual(btc["quote_safety_violations"] + eth["quote_safety_violations"], 0)

    async def test_provider_restriction_prevents_next_shared_connection(self):
        calls = []
        @asynccontextmanager
        async def refused():
            calls.append(None)
            raise HTTPError("https://example.invalid",429, "limited", None, None)
            yield
        report = await asyncio.wait_for(combined_run(gates(), [10,10], 5,
                                                      connect=refused), timeout=1)
        self.assertEqual(len(calls), 1)
        self.assertTrue(report["provider_restriction_observed"])
        self.assertFalse(report["all_sessions_passed"])
        self.assertEqual(report["shared_wire_holds"][0]["error"], {"error":"http_error", "status":429})
