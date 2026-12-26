"""Array element type is not lost when a valid cell contains na."""
import unittest
from pine_feed_context import RequestContext, RequestObservation
from pine_runtime import Bar, PineRuntime


def bar(i, duration, value):
    start = i * duration
    return Bar(start, start + duration, value, value, value, value, 1)


def values(tick):
    return tuple(v for _, v in tick.plots)


class ArrayValueTypeTests(unittest.TestCase):
    def test_present_na_and_mutating_value_access(self):
        for version in (5, 6):
            with self.subTest(version=version):
                engine = PineRuntime(f"""//@version={version}
indicator("Nullable array elements")
a = array.new_int(2)
x = array.get(a, 0)
y = a.first()
z = a.pop()
w = array.remove(a, 0)
q = (array.new_float(1)).last()
plot(nz(x) + nz(y) + nz(z) + nz(w) + nz(q))
plot(a.size())
""")
                result = engine.step(bar(0, 60_000, 1))
                self.assertEqual(values(result), (0.0, 0))
                self.assertEqual([engine.types[key] for key in ("x", "y", "z", "w", "q")],
                                 ["int", "int", "int", "int", "float"])

    def test_nullable_intrabar_confirmation_lags_and_does_not_leak_future(self):
        second = 60_000
        for version in (5, 6):
            with self.subTest(version=version):
                source = f"""//@version={version}
indicator("Intrabar confirmations")
a = request.security_lower_tf("X:B", "1", close[1])
x = a.size() > 0 ? a.last() : na
y = array.size(a) > 0 ? array.get(a, 0) : na
plot(x)
plot(y)
plot(a.size())
"""
                provider = [bar(i, second, value) for i, value in enumerate((11.125, 28.75, 300.5, 901.25))]
                options = dict(chart_symbol="X:A", chart_timeframe="2", feeds={("X:B", "1"): provider})
                hist = PineRuntime(source, **options)
                live = PineRuntime(source, **options)
                for i, snapshots in enumerate((( (None,None,0), (None,None,1), (11.125,None,2) ),
                                                ( (None,None,0), (28.75,28.75,1), (300.5,28.75,2) ))):
                    current = bar(i, 2 * second, 1)
                    for offset, confirmed, expected in zip((1, second, 2 * second),
                                                             (False, False, True), snapshots):
                        out = live.step(current, mode="realtime", confirmed=confirmed,
                                        request_context=RequestContext("realtime"),
                                        request_observation=RequestObservation(current.time + offset))
                        self.assertEqual(values(out), expected)
                    self.assertEqual(values(hist.step(current)), snapshots[-1])
                    self.assertEqual((live.types["x"], live.types["y"]), ("float", "float"))

    def test_reading_out_of_bounds_is_not_a_typed_na(self):
        from pine_frontend import PineError
        for version in (5, 6):
            with self.subTest(version=version), self.assertRaisesRegex(PineError, "outside size"):
                PineRuntime(f"""//@version={version}
indicator("Missing index is not a cell")
before = array.new_float()
x = before.get(0)
plot(x)
""").step(bar(0, 60_000, 1))
