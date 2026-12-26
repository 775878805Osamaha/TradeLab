import unittest

from pine_mtf import FixedTimeframeFeed, TimedValue
from pine_runtime import Bar, PineRuntime
from pine_session_feed import ObservedTimeframeFeed, ObservedValue

MIN = 60_000


class _Observe:
    def __init__(self, n, reads):
        self.n, self.reads = n, reads

    @property
    def close(self):
        self.reads.append(self.n)
        return self.n * 10


class RawProjectionTests(unittest.TestCase):
    def test_fixed_offset_and_gaps_only_access_selected_fields(self):
        reads = []
        f = FixedTimeframeFeed(2 * MIN, tuple(
            TimedValue(i * 2 * MIN, _Observe(i, reads)) for i in (0, 1, 3, 4)
        ))
        self.assertEqual(f.security(2 * MIN, MIN, field="close"), 0)
        self.assertIsNone(f.security(4 * MIN, MIN, gaps="on", field="close"))
        self.assertEqual(f.security(6 * MIN, MIN, lookahead="on", offset=1, field="close"), 10)
        self.assertEqual(f.security(6 * MIN, MIN, lookahead="on", offset=1, field="bar_index"), 1)
        self.assertEqual(reads, [0, 1])

    def test_observed_short_bar_offset_and_lower_tf(self):
        reads = []
        f = ObservedTimeframeFeed(2 * MIN, tuple(
            ObservedValue(a * MIN, b * MIN, _Observe(i, reads))
            for i, (a, b) in enumerate(((1, 3), (3, 4), (10, 12), (12, 14)))
        ))
        self.assertEqual(f.security(3 * MIN, 4 * MIN, MIN, gaps="on", field="close"), 10)
        self.assertIsNone(f.security(4 * MIN, 5 * MIN, MIN, gaps="on", field="close"))
        self.assertEqual(f.lower_tf(10 * MIN, 14 * MIN, 4 * MIN, 1, field="close"), (10, 20))
        self.assertEqual(reads, [1, 1, 2])

    def test_raw_runtime_requests_do_not_retain_projection_copies(self):
        source = """//@version=6
indicator("raw fields")
[o, c, i] = request.security("X:B", "2", [open, close, bar_index])
rows = request.security_lower_tf("X:B", "1", close[1])
plot(o)
plot(c)
plot(i)
plot(array.size(rows))
plot(array.get(rows, 1))
"""
        def row(i, duration):
            o = 100 + i
            return Bar(i * duration, (i + 1) * duration, o, o + 2, o - 1, o + 1, 10)

        feeds = {("X:B", width): tuple(row(i, int(width) * MIN) for i in range(1000))
                 for width in ("1", "2")}
        for key in ("feeds", "observed_feeds"):
            engine = PineRuntime(source, chart_symbol="X:A", chart_timeframe="2", **{key: feeds})
            for i in range(3):
                result = engine.step(row(i, 2 * MIN))
                self.assertEqual([val for _, val in result.plots], [100 + i, 101 + i, i, 2, 101 + 2 * i])
            self.assertFalse(engine.remote_series)
            self.assertFalse(engine.remote_contexts)
