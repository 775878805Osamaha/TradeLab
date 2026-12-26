import math
import unittest

from pine_runtime import Bar, PineRuntime


class AngleUnitTests(unittest.TestCase):
    def test_v5_v6_trigonometry_units_and_history_na(self):
        for version in (5, 6):
            runtime = PineRuntime(f"""//@version={version}
indicator("Angle conversions")
plot(math.todegrees(math.toradians(close)))
plot(math.toradians(close[1]))
""")
            previous = None
            for i, x in enumerate((180, 0, -90, 360)):
                t = i * 60_000
                output = runtime.step(Bar(t,t+60_000,x,x,x,x,1))
                roundtrip, lag = [v for _, v in output.plots]
                self.assertAlmostEqual(roundtrip, x)
                if previous is None:
                    self.assertIsNone(lag)
                else:
                    self.assertAlmostEqual(lag, previous * math.pi / 180)
                previous = x
