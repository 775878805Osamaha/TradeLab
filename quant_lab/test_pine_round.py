"""Pine v5/v6 rounding overloads, not Python's ties-to-even rounding."""
import unittest
from decimal import Decimal, ROUND_FLOOR

from pine_frontend import PineError
from pine_runtime import Bar, PineRuntime
from test_pine_request_dispersion import PEER, SOURCE, _cases


class PineRoundTests(unittest.TestCase):
    def test_overloads_na_type_named_and_signed_ties(self):
        for version in (5, 6):
            with self.subTest(version=version):
                engine = PineRuntime(f"""//@version={version}
indicator("Rounding")
whole = math.round(close[1])
fraction = math.round(precision=2, number=close[1])
plot(whole)
plot(fraction)
plot(math.round(2.5))
plot(math.round(-2.5))
plot(math.round(9223372036854775807))
""")
                for i, (value, expected) in enumerate((
                    (1.125, (None, None)),
                    (-1.125, (1, 1.13)),
                    (0, (-1, -1.12)),
                )):
                    t = i * 60_000
                    out = engine.step(Bar(t, t + 60_000, value, value, value, value, 1))
                    self.assertEqual(tuple(v for _, v in out.plots),
                                     (*expected, 3, -2, 9223372036854775807))
                    self.assertEqual(engine.types["whole"], "int")
                    self.assertEqual(engine.types["fraction"], "float")

    def test_confirmed_peer_request_and_missing_feed_preserve_type(self):
        chart, _, _, provider = _cases()
        for version in (5, 6):
            with self.subTest(version=version):
                source = f"""//@version={version}
indicator("Rounding peer")
a = request.security("{PEER}", "15", math.round(close)[1], lookahead=barmerge.lookahead_on, ignore_invalid_symbol=true)
b = request.security("{PEER}", "15", math.round(close, 1)[1], lookahead=barmerge.lookahead_on, ignore_invalid_symbol=true)
plot(a)
plot(b)
"""
                engine = PineRuntime(source, chart_symbol=SOURCE, chart_timeframe="5")
                out = engine.step(chart[0])
                self.assertEqual(tuple(v for _, v in out.plots), (None, None))
                self.assertEqual((engine.types["a"], engine.types["b"]), ("int", "float"))

                engine = PineRuntime(source, chart_symbol=SOURCE, chart_timeframe="5",
                                     feeds={(PEER, "15"): provider})
                count = 0
                for bar in chart:
                    eligible = [row for row in provider if row.time_close <= bar.time]
                    expected = (None, None)
                    if eligible:
                        close = Decimal(str(eligible[-1].close))
                        expected = (
                            int((close + Decimal(".5")).to_integral_value(rounding=ROUND_FLOOR)),
                            float((close * 10 + Decimal(".5")).to_integral_value(rounding=ROUND_FLOOR) / 10),
                        )
                        count += 1
                    self.assertEqual(tuple(v for _, v in engine.step(bar).plots), expected)
                self.assertGreater(count, 0)

    def test_precision_validation_and_bounded_extremes(self):
        bar = Bar(0, 60_000, 1, 1, 1, 1, 1)
        for call, message in (
            ("math.round(precision=1)", "missing required argument"),
            ("math.round(7, number=8)", "unknown or duplicate argument"),
            ("math.round(7, 0.5)", "precision requires an int"),
            ("math.round(true)", "requires numeric input"),
            ("math.round(1e20)", "outside supported integer range"),
        ):
            with self.subTest(call=call), self.assertRaisesRegex(PineError, message):
                PineRuntime(f'//@version=6\nindicator("Round")\nplot({call})').step(bar)
        out = PineRuntime("""//@version=6
indicator("Bounded round")
plot(math.round(2.5, 9223372036854775807))
plot(math.round(-2.5, -9223372036854775807))
plot(math.round(1.125, 0))
plot(math.round(1.125, int(na)))
""").step(bar)
        self.assertEqual(tuple(v for _, v in out.plots), (2.5, 0.0, 1.0, None))
        self.assertIs(type(out.plots[2][1]), float)
