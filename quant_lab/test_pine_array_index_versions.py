"""Versioned Pine negative array indices through actual runtime call paths."""
import unittest

from pine_feed_context import RequestContext, RequestObservation
from pine_frontend import PineError
from pine_runtime import Bar, PineRuntime

MIN = 60_000


def bar(i, size, price):
    start = i * size
    return Bar(start, start + size, 10, 100, 1, price, 1)


class PineArrayIndexVersionTests(unittest.TestCase):
    CASES = (
        ("x = array.get(a, index)", "get", 30),
        ("x = (a).get(index)", "get", 30),
        ("a.set(index, 60)\nx = a.last()", "set", 60),
        ("array.insert(a, index, 60)\nx = a.get(2)", "insert", 60),
        ("x = (a).remove(index)", "remove", 30),
    )

    def test_versioned_dynamic_indices_and_last(self):
        for version in (5, 6):
            for operation, name, result in self.CASES:
                with self.subTest(version=version, operation=operation):
                    p = PineRuntime(f"""//@version={version}
indicator("Array index")
a = array.from(10, 20, 30)
index = int(close) - 11
{operation}
plot(x)
plot(a.last())
""")
                    if version == 5:
                        with self.assertRaisesRegex(PineError, f"array.{name}.*negative index.*v6"):
                            p.step(bar(0, MIN, 10))
                        self.assertEqual(p.count, 0)
                    else:
                        out = p.step(bar(0, MIN, 10))
                        self.assertEqual(out.plots[0][1], result)
                        self.assertEqual(out.plots[1][1], {"set": 60, "remove": 20}.get(name, 30))

    def test_lower_frame_closed_tail_and_empty_guard(self):
        for version in (5, 6):
            with self.subTest(version=version):
                index = "-1" if version == 6 else "raw.size() - 1"
                script = f"""//@version={version}
indicator("Last sealed peer")
raw = request.security_lower_tf("X:B", "1", close)
plot(raw.size() > 0 ? raw.get({index}) : na)
"""
                p = PineRuntime(script, chart_symbol="X:A", chart_timeframe="2",
                    feeds={("X:B", "1"): [bar(0, MIN, 20.5), bar(1, MIN, 31.75)]})
                for offset, closed, expected in ((1, False, None), (MIN, False, 20.5), (2*MIN, True, 31.75)):
                    out = p.step(bar(0, 2 * MIN, 10), mode="realtime", confirmed=closed,
                                 request_context=RequestContext("realtime"),
                                 request_observation=RequestObservation(offset))
                    self.assertEqual(out.plots[0][1], expected)

    def test_user_method_and_v6_underflow_are_not_rewritten(self):
        p = PineRuntime("""//@version=5
indicator("Method id")
method get(array<int> src, int index) =>
    index + src.last()
a = array.from(1, 4)
plot(a.get(-2))
""")
        self.assertEqual(p.step(bar(0, MIN, 10)).plots[0][1], 2)
        p = PineRuntime("""//@version=6
indicator("Index bounds")
a = array.from(1, 4)
plot(a.get(-3))
""")
        with self.assertRaisesRegex(PineError, "outside size"):
            p.step(bar(0, MIN, 10))
