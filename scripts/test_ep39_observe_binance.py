import unittest
from ep39_observe_binance import SpotDepthGate, admit


class Bootstrap(unittest.TestCase):
    def setUp(self):
        self.gate = SpotDepthGate("BTCUSDT")
        self.gen = self.start(20, 10010)

    def start(self, sequence, t):
        gen = self.gate.begin(hold_publication=True)
        self.assertTrue(self.gate.snapshot(gen, dict(lastUpdateId=sequence,
            bids=[[str(99-i), "1"] for i in range(20)],
            asks=[[str(101+i), "1"] for i in range(20)]), received_at_ms=t))
        return gen

    def event(self, sequence, t):
        return dict(e="depthUpdate", s="BTCUSDT", U=sequence, u=sequence, E=t,
                    b=[["99","2"]], a=[]), t

    def test_buffer_and_duplicate(self):
        event = self.event(21, 10001)
        row, _ = admit(self.gate, self.gen, [event], 10012)
        self.assertTrue(row["complete"])
        self.assertEqual(self.gate.liquidity_history(through_ms=10011), ())
        self.assertEqual(len(self.gate.liquidity_history(through_ms=10012)), 1)
        self.assertIsNone(admit(self.gate, self.gen, [event], 10013)[0])

    def test_gap_never_publishes_partial_batch(self):
        row, stats = admit(self.gate, self.gen,
                           [self.event(21, 10011), self.event(23, 10013)], 10014)
        self.assertIsNone(row)
        self.assertEqual(stats["sequence_gap"], 1)
        self.assertEqual(self.gate.liquidity_history(through_ms=10014), ())
        fresh = self.start(24, 10015)
        event = self.event(25, 10016)
        self.assertIsNone(admit(self.gate, self.gen, [event], 10017)[0])
        self.assertEqual(admit(self.gate, fresh, [event], 10018)[0]["sequence"], 25)


class Transport(unittest.IsolatedAsyncioTestCase):
    async def window(self, fail_close=False, end=None):
        import asyncio
        import sys
        from unittest.mock import patch, MagicMock
        import ep39_observe_binance as diagnostic

        ready = asyncio.Event()
        ready.set()

        async def messages():
            for _ in range(10):
                await ready.wait()
                ready.clear()
                yield "{}"
            if end == "eof":
                return
            if end == "invalid":
                yield "{"
            await ready.wait()
            await asyncio.Event().wait()

        rows = iter(range(10))

        def admit(*args):
            ready.set()
            return {"complete": True, "available": 1800 * next(rows)}, {}

        client = MagicMock()
        stream = client.connect.return_value
        stream.__aenter__.return_value.__aiter__.side_effect = messages
        if fail_close:
            stream.__aexit__.side_effect = ConnectionError()
        gate = MagicMock()
        gate.begin.return_value = gate.generation = 1
        clock = MagicMock()
        clock.monotonic.side_effect = [0, *range(0, 22, 2)]
        with patch.dict(sys.modules, {"websockets.asyncio.client": client}), \
             patch.object(diagnostic, "time", clock), \
             patch.object(diagnostic, "now", return_value=42), \
             patch.object(diagnostic, "snapshot", return_value=({},42)), \
             patch.object(diagnostic, "admit", side_effect=admit):
            report = await diagnostic.observe(gate)
        self.assertEqual(len(report["frames"]), 9 if end else 10)
        gate.disconnect.assert_called_once()
        return report

    async def test_close_error_revokes_success(self):
        report = await self.window(fail_close=True)
        self.assertEqual(report["reason"], "ConnectionError")
        self.assertFalse(report["qualified"])

    async def test_clean_close_retains_success(self):
        self.assertTrue((await self.window())["qualified"])

    async def test_eof_alongside_last_message_discards_batch(self):
        report = await self.window(end="eof")
        self.assertFalse(report["qualified"])
        self.assertEqual(report["reason"], "ConnectionError")

    async def test_invalid_tail_revokes_last_batch(self):
        report = await self.window(end="invalid")
        self.assertFalse(report["qualified"])
        self.assertEqual(report["reason"], "JSONDecodeError")
