"""A failed symbol retires its queue while a second wire consumer remains active."""
import asyncio
from contextlib import asynccontextmanager
import unittest
from unittest.mock import patch

from binance_combined_research import combined_hold
from test_binance_combined_research import frame, gates


class QueueRetirementTest(unittest.IsolatedAsyncioTestCase):
    async def test_release_early_failed_symbol_backlog_while_peer_alive(self):
        # Inject a deterministic failure after three packets are buffered.
        btc_buffered = asyncio.Event()
        peer_checked = asyncio.Event()
        late_handled = asyncio.Event()
        never = asyncio.Event()
        pipes = {}
        inputs = [frame("BTCUSDT", seq) for seq in range(11, 14)]
        inputs.append(frame("ETHUSDT", 71))
        inputs.append(frame("BTCUSDT", 14))
        wire_frames = iter(inputs)


        @asynccontextmanager
        async def connect():
            yield type("Socket", (), {"recv": staticmethod(controlled_recv)})()

        async def consume(gate, _seconds, *, connect, snapshot, **kwargs):
            pipe = pipes[gate.symbol] = connect.__self__
            if gate.symbol == "BTCUSDT":
                # Use queue occupancy as the handshake rather than relying on timing.
                await btc_buffered.wait()
                self.assertEqual(pipe.pending.qsize(), 3)
                return {"status": "transport_or_gate_blocked"}
            btc = pipes["BTCUSDT"]
            while btc.pending.qsize() < 3:
                await asyncio.sleep(0)
            btc_buffered.set()
            while btc.active:
                await asyncio.sleep(0)
            self.assertTrue(pipe.active)
            self.assertTrue(btc.pending.empty())
            self.assertEqual(btc.bytes_pending, 0)
            await asyncio.wait_for(btc.pending.join(), .1)
            packet, _arrival = await pipe.recv_timestamped()
            self.assertEqual(packet.data["u"], 71)
            await asyncio.wait_for(pipe.pending.join(), .1)
            peer_checked.set()
            await late_handled.wait()
            self.assertTrue(btc.pending.empty())
            return {"status": "verified_hold"}

        # Hold extra BTC input until peer has seen the empty retired queue.
        async def controlled_recv():
            raw = next(wire_frames, None)
            if raw == inputs[-1]:
                await peer_checked.wait()
            if raw is None:
                late_handled.set()
                await never.wait()
            return raw

        with patch("binance_combined_research.session", consume):
            receipt = await asyncio.wait_for(combined_hold(
                gates(), 1, connect=connect, snapshot=None,
                blocked=asyncio.Event()), .5)
        self.assertTrue(peer_checked.is_set(), receipt)
        self.assertEqual(receipt["wire_diffs"]["BTCUSDT"], 4)
        self.assertTrue(all(receipt["no_quotes_after_disconnect"].values()))
        self.assertEqual(receipt["retired_queue"]["BTCUSDT"],
                         {"frames": 3, "bytes": sum(len(p.encode()) for p in inputs[:3])})
        self.assertEqual(receipt["retired_queue"]["ETHUSDT"], {"frames": 0, "bytes": 0})
