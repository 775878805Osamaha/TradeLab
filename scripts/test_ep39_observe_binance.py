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
    async def window(self, fail_close=False, end=None, finish=16200, final_seq=10):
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
            i = next(rows)
            return {"complete": True, "available": 1800 * i, "sequence": i+1}, {}

        client = MagicMock()
        stream = client.connect.return_value
        stream.__aenter__.return_value.__aiter__.side_effect = messages
        if fail_close:
            stream.__aexit__.side_effect = ConnectionError()
        gate = MagicMock()
        gate.begin.return_value = gate.generation = 1
        gate.quote.return_value = None if final_seq is None else MagicMock(sequence=final_seq)
        clock = MagicMock()
        clock.monotonic.side_effect = [0, *range(0, 22, 2)]
        with patch.dict(sys.modules, {"websockets.asyncio.client": client}), \
             patch.object(diagnostic, "time", clock), \
             patch.object(diagnostic, "now", return_value=finish), \
             patch.object(diagnostic, "snapshot", return_value=({},42)), \
             patch.object(diagnostic, "admit", side_effect=admit):
            report = await diagnostic.observe(gate)
        self.assertEqual(len(report["frames"]), 9 if end else 10)
        gate.disconnect.assert_called_once()
        return report

    async def test_stale_tail_and_clock_reversal(self):
        for finish in (16199, 20200):
            self.assertFalse((await self.window(finish=finish))["qualified"])
        self.assertTrue((await self.window(finish=20199))["qualified"])

    async def test_expired_or_unsampled_quote(self):
        for seq in (None, 11):
            self.assertFalse((await self.window(final_seq=seq))["qualified"])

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


class IdleReader(unittest.IsolatedAsyncioTestCase):
    async def test_empty_queue_surfaces_reader_cause(self):
        import asyncio
        from ep39_observe_binance import next_event

        async def close(error):
            await asyncio.sleep(0)
            if error:
                raise ValueError("invalid stream")

        for error in (True, False):
            reader = asyncio.create_task(close(error))
            with self.assertRaises(ValueError if error else ConnectionError):
                await next_event(asyncio.Queue(), reader, timeout=1)

    async def test_timeout_and_cancellation_do_not_steal_next_event(self):
        import asyncio
        from ep39_observe_binance import next_event

        reader = asyncio.create_task(asyncio.Event().wait())
        queue = asyncio.Queue()
        try:
            with self.assertRaises(TimeoutError):
                await next_event(queue, reader, timeout=0)
            waiter = asyncio.create_task(next_event(queue, reader))
            await asyncio.sleep(0)
            waiter.cancel()
            with self.assertRaises(asyncio.CancelledError):
                await waiter
            self.assertFalse(reader.done())
            queue.put_nowait("first")
            self.assertEqual(await next_event(queue, reader, timeout=1), "first")
        finally:
            reader.cancel()
            await asyncio.gather(reader, return_exceptions=True)


class Reconnect(unittest.TestCase):
    def test_reconnect_diagnostics(self):
        from ep39_observe_binance import reconnect_summary
        a = dict(qualified=True, checked=110, end=120, frames=[dict(sequence=10, available=100)])
        b = dict(qualified=True, start=120, frames=[dict(sequence=11, available=150)])
        self.assertEqual(reconnect_summary(a,b)["observation_gap_ms"], 50)
        self.assertEqual(reconnect_summary(a,dict(b,start=119))["reason"],"clock_discontinuity")
        self.assertFalse(reconnect_summary(a,dict(b,frames=[]))["qualified"])
        b["frames"][0]["sequence"] = 10
        self.assertEqual(reconnect_summary(a,b)["reason"],"sequence_not_advanced")
