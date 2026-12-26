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
