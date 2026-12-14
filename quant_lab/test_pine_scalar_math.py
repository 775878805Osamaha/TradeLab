import unittest

from pine_runtime import Bar, PineRuntime


class ScalarMathTests(unittest.TestCase):
    def test_connected_family_on_plots_history_and_na(self):
        for version in (5, 6):
            runtime=PineRuntime(f"""//@version={version}
indicator("Scalar math")
plot(math.sqrt(close))
plot(math.log(math.exp(close)))
plot(math.log10(1000))
plot(math.pow(close, 2))
plot(math.sin(0)+math.cos(0)+math.tan(0))
plot(math.sqrt(close[1]))
""")
            for i, (price, lag) in enumerate(((4, None),(9, 2))):
                t=i*60_000
                result=runtime.step(Bar(t,t+60_000,price,price,price,price,1))
                actual=[v for _,v in result.plots]
                self.assertEqual(actual,[price**0.5,price,3,price**2,1,lag])

    def test_local_domain_safety_does_not_publish_nan(self):
        runtime=PineRuntime("""//@version=6
indicator("Local domain behavior")
plot(math.sqrt(-1))
plot(math.log(0))
plot(math.exp(10000))
plot(math.pow(-1, 0.5))
""")
        self.assertEqual([value for _,value in runtime.step(Bar(0,60000,1,1,1,1,1)).plots],[None]*4)
