"""Typed conditional branches and signed expressions across causal Pine requests."""
import unittest

from pine_feed_context import RequestContext, RequestObservation
from pine_runtime import Bar, PineRuntime

MIN = 60_000


def bar(index, frame, close):
    start = index * frame * MIN
    return Bar(start, start + frame * MIN, close, close, close, close, 1)


def values(result):
    return tuple(value for _, value in result.plots)


class PineConditionalTests(unittest.TestCase):
    def test_int_selected_first_does_not_lock_in_wrong_type(self):
        for version in (5, 6):
            with self.subTest(version=version):
                engine = PineRuntime(f"""//@version={version}
indicator("Lazy promoted ternary")
float[] empty = array.new_float()
mixed = bar_index == 0 ? 3 : close
safe = bar_index >= 0 ? 5 : empty.get(0)
plain = bar_index == 0 ? 2 : 4
plot(mixed)
plot(bar_index == 0 ? safe : 0)
plot(plain)
""")
                self.assertEqual(values(engine.step(bar(0, 1, 10.25))), (3.0, 5, 2))
                self.assertEqual(engine.types["mixed"], "float")
                self.assertEqual(engine.types["plain"], "int")
                self.assertEqual(values(engine.step(bar(1, 1, 10.75))), (10.75, 0, 4))

    def test_signed_confirmed_peer_and_empty_lower_arrays_keep_type(self):
        for version in (5, 6):
            with self.subTest(version=version):
                body = f"""//@version={version}
indicator("Signed peer")
signed = request.security("X:B", "2", -(close[1]), gaps=barmerge.gaps_on, lookahead=barmerge.lookahead_on)
a = request.security_lower_tf("X:C", "1", -time, ignore_invalid_symbol=true)
b = request.security_lower_tf("X:C", "1", bar_index > 0 ? 2 : close, ignore_invalid_symbol=true)
plot(signed)
plot(array.size(a) + array.size(b))
"""
                engine = PineRuntime(body, chart_symbol="X:A", chart_timeframe="1",
                                     feeds={("X:B", "2"): [bar(0, 2, 21.75), bar(1, 2, 90.5)]})
                for i, expected in enumerate((None, None, -21.75, None, -90.5)):
                    current = bar(i, 1, 10)
                    provisional = engine.step(current, mode="realtime", confirmed=False,
                        request_context=RequestContext("realtime"),
                        request_observation=RequestObservation(current.time + 1))
                    settled = engine.step(current, mode="realtime", confirmed=True,
                        request_context=RequestContext("realtime"),
                        request_observation=RequestObservation(current.time_close))
                    self.assertEqual(values(provisional), (expected, 0))
                    self.assertEqual(values(settled), (expected, 0))
                    self.assertEqual(engine.types["a"], "array<int>")
                    self.assertEqual(engine.types["b"], "array<float>")

    def test_calculated_intrabar_signed_times_transition_from_empty(self):
        for version in (5, 6):
            with self.subTest(version=version):
                engine = PineRuntime(f"""//@version={version}
indicator("Signed lower clock")
a = request.security_lower_tf("X:B", "1", -time)
b = request.security_lower_tf("X:B", "1", bar_index == 0 ? 2 : close)
plot(a.size())
plot(a.size() > 0 ? a.get(a.size() - 1) : int(na))
plot(b.size() > 0 ? b.get(b.size() - 1) : float(na))
""", chart_symbol="X:A", chart_timeframe="2",
                    feeds={("X:B", "1"): [bar(0, 1, 110.25), bar(1, 1, 150.75)]})
                first = bar(0, 2, 5)
                for asof, confirmed, want in (
                    (1, False, (0, None, None)),
                    (MIN, False, (1, 0, 2.0)),
                    (2 * MIN, True, (2, -MIN, 150.75)),
                ):
                    out = engine.step(first, mode="realtime", confirmed=confirmed,
                                      request_context=RequestContext("realtime"),
                                      request_observation=RequestObservation(asof))
                    self.assertEqual(values(out), want)
                    self.assertEqual(engine.types["a"], "array<int>")
                    self.assertEqual(engine.types["b"], "array<float>")

    def test_const_int_division_in_unchosen_arm_is_versioned(self):
        for version in (5, 6):
            with self.subTest(version=version):
                engine = PineRuntime(f"""//@version={version}
indicator("Conditional constant division")
chosen = bar_index == 0 ? 2 : 3 / 2
plot(chosen)
""")
                first = engine.step(bar(0, 1, 10))
                second = engine.step(bar(1, 1, 10))
                self.assertEqual(values(first), (2,))
                self.assertEqual(engine.types["chosen"], "int" if version == 5 else "float")
                self.assertEqual(values(second), (1 if version == 5 else 1.5,))
