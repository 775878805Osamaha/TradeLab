"""Fixture-driven recovery: measure custody without recording live payloads."""
import asyncio
from contextlib import asynccontextmanager
import unittest
from unittest.mock import patch
import weakref

from binance_stability import session, WireDepth
from spot_feed import SpotDepthGate
from test_binance_recovery_stage24 import SNAPSHOT, diff


class TrackablePayload(dict):
    pass


class PayloadLifetimeTest(unittest.IsolatedAsyncioTestCase):
    async def test_bootstrap_payloads_are_not_held_by_live_session(self):
        gate = SpotDepthGate("BTCUSDT")
        final_bootstrap_read = asyncio.Event()
        snapshot_refs, frame_refs = [], []
        alive_when_live = []
        counter = 100

        class Stream:
            async def recv_timestamped(self):
                nonlocal counter
                counter += 1
                if counter == 103:
                    final_bootstrap_read.set()
                if counter >= 104:
                    # The snapshot fetch may start one cancellable probe
                    # receive. Only check after verified publication.
                    if gate.last_published_sequence is not None:
                        alive_when_live.append(sum(ref() is not None
                                                   for ref in snapshot_refs + frame_refs))
                        raise EOFError
                    # Cancellation of a receive must not advance sequence.
                    counter -= 1
                    await asyncio.Future()

                wire, received = diff(counter, 10_000)
                payload = TrackablePayload(wire.data)
                frame_refs.append(weakref.ref(payload))
                return WireDepth(payload, 130), received

        @asynccontextmanager
        async def connect():
            yield Stream()

        async def snapshot():
            await final_bootstrap_read.wait()
            payload = TrackablePayload(SNAPSHOT)
            snapshot_refs.append(weakref.ref(payload))
            return payload

        with patch("binance_stability.ms_now", return_value=10_000):
            receipt = await session(gate, 1, connect=connect, snapshot=snapshot, catch_up=True)
        self.assertEqual(alive_when_live, [0])
        self.assertEqual(receipt["buffered_diffs"], 3)
        self.assertEqual(receipt["buffered_wire_bytes"], 390)
        self.assertEqual(receipt["first_valid_sequence"], 103)
        self.assertEqual(receipt["private_bootstrap_diffs"], 2)
        self.assertEqual(receipt["quote_safety_violations"], 0)
        self.assertEqual(receipt["nonmonotonic_accepted_sequence"], 0)
        self.assertTrue(receipt["no_quote_after_disconnect"])


if __name__ == "__main__":
    unittest.main()
