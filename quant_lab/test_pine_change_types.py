"""Typed ta.change warmup and causal higher-timeframe confirmation."""
import unittest

from pine_feed_context import FeedIdentity, RequestContext, RequestObservation
from pine_runtime import Bar, PineRuntime

M = 60_000


def bar(i, frame, close):
    t = i * frame * M
    return Bar(t, t + frame * M, 10, 999, 1, close, 1)


def values(tick):
    return tuple(v for _, v in tick.plots)


class PineChangeTypes(unittest.TestCase):
    def test_integer_float_and_bool_warmup(self):
        for version in (5, 6):
            with self.subTest(version=version):
                p = PineRuntime(f"""//@version={version}
indicator("Typed changes")
ints = ta.change(length=2,source=bar_index)
floats = ta.change(close)
flag = ta.change(close > 20)
plot(ints)
plot(floats)
plot(flag == false ? 0 : flag == true ? 1 : na)
""")
                # Pine v5 can carry bool na; v6 must produce false instead.
                expected = [(None,None,None if version == 5 else 0),
                            (None,20.25,1),(2,-1.25,0),(2,-14.125,1)]
                for i, price in enumerate((10.125,30.375,29.125,15)):
                    self.assertEqual(values(p.step(bar(i,1,price))), expected[i])
                    self.assertEqual(tuple(p.types[k] for k in ("ints","floats","flag")),
                                     ("int","float","bool"))

    def test_peer_delta_remains_missing_until_two_closed_source_bars(self):
        for version in (5, 6):
            with self.subTest(version=version):
                p = PineRuntime(f"""//@version={version}
indicator("Peer change confirmation")
delta = request.security("X:B","2",ta.change(close)[1],gaps=barmerge.gaps_on,lookahead=barmerge.lookahead_on)
clock = request.security("X:B","2",ta.change(source=time)[1],gaps=barmerge.gaps_on,lookahead=barmerge.lookahead_on)
plot(delta)
plot(clock)
""", chart_symbol="X:A", chart_timeframe="1",
                    feeds={("X:B","2"):[bar(i,2,v) for i,v in enumerate((14.5,30.75,60.25,80.5))]})
                for i, expected in enumerate(((None,None),)*4 + ((16.25,2*M),(None,None),(29.5,2*M))):
                    row = bar(i,1,20)
                    for confirmed, instant in ((False,row.time+1),(True,row.time_close)):
                        out = p.step(row,mode="realtime",confirmed=confirmed,
                                     request_context=RequestContext("realtime"),
                                     request_observation=RequestObservation(instant,
                                         {FeedIdentity("X:B", 2 * M): bar(instant // (2*M), 2, 999)}))
                        self.assertEqual(values(out), expected)
                    self.assertEqual((p.types["delta"],p.types["clock"]), ("float","int"))
