from decimal import Decimal as D
import unittest

from ict_htf_context_probe import capture, compare, compare_with_feed
from ict_replay_developing import PriceBar


def message(time, *, mode="reload", first=0, revision=1, flags="true,false,true",
            reading="0,10,9", previous="NaN,NaN,NaN", child=None):
    child = child or f"{time},10,9"
    return (f"OMXHTF1|{mode}|BTC|ETH|5|{first}|{time}|{time+300_000}|{revision}|{flags}|"
            f"{reading}|{reading}|{reading}|{reading}|{previous}|{child}")


def read(messages, *, mode="reload", end=600_000):
    return capture(messages, mode=mode, chart="BTC", pair="ETH", start=0, end=end)


class ProbeTest(unittest.TestCase):
    def test_complete_grid_and_realtime_ticks(self):
        a = read([message(0), message(300_000)])
        b = read([message(0, mode="live", flags="false,true,false", reading="0,9,9"),
                  message(0, mode="live", flags="false,true,true", revision=2),
                  message(300_000, mode="live", flags="false,true,true", reading="0,11,9")],
                 mode="live")
        answer = compare(a, b)
        self.assertEqual(len(b[1][0]), 2)
        self.assertEqual(answer["first_difference"][0], 300_000)
        self.assertEqual(answer["differences_by_query"]["lookahead_on"], 1)
        self.assertFalse(answer["causality_established"])

    def test_grid_completeness(self):
        for messages in ([message(0)], [message(0), message(0), message(300_000)],
                         [message(0), message(300_000, revision=2)],
                         [message(0), message(300_000, flags="false,true,false")],
                         [message(300_000), message(0)],
                         [message(0), message(300_000, reading="0,NaN,9")]):
            with self.assertRaises(ValueError):
                read(messages)

    def test_warmup_mismatch(self):
        a = read([message(0), message(300_000)])
        with self.assertRaisesRegex(ValueError, "warm-up"):
            compare(a, (100, a[1]))

    def test_independent_feed_controls(self):
        children = [
            PriceBar(i, i + 300_000, (D(10), D(11 if i == 3_300_000 else 10), D(9), D(10)))
            for i in range(0, 3_600_000, 300_000)]
        sealed = [PriceBar(0, 3_600_000, (D(10), D(11), D(9), D(10)))]
        obs = read([message(0, reading="0,11,9"), message(300_000, reading="0,10,9")])
        result = compare_with_feed(obs, children, sealed)
        self.assertEqual(result["classes"], {"sealed_only": 1, "prefix_only": 1})
        self.assertEqual(result["control_differences"],
                         {"previous_confirmed_unavailable_in_feed": 2})
        self.assertFalse(result["causality_established"])
        with self.assertRaises(ValueError):
            compare_with_feed(obs, children[:-1], sealed)
