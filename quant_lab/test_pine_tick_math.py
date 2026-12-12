import unittest
from pine_runtime import Bar,PineError,PineRuntime


class ExplicitMintickTests(unittest.TestCase):
    def test_explicit_round_positive_negative_ties_and_na(self):
        p=PineRuntime("""//@version=6
indicator("tick")
plot(math.round_to_mintick(close))
plot(math.round_to_mintick(close[1]))
""",symbol_mintick=.05)
        for i,(start,actual) in enumerate([(.124,.1),(.125,.15),(-.126,-.15),(-.125,-.15)]):
            out=p.step(Bar(i,i+1,start,start,start,start,0))
            self.assertAlmostEqual(out.plots[0][1],actual)
            if not i:
                self.assertIsNone(out.plots[1][1])

    def test_observed_native_gold_signed_half_tick(self):
        p=PineRuntime("""//@version=6
indicator("tick")
plot(math.round_to_mintick(0.0005))
plot(math.round_to_mintick(-0.0005))
""",symbol_mintick=.001)
        self.assertEqual([v for _,v in p.step(Bar(0,1,10,10,10,10,0)).plots],
                         [.001,-.001])

    def test_explicit_round_does_not_guess_tick(self):
        p=PineRuntime("""//@version=6
indicator("tick")
plot(math.round_to_mintick(close))
""")
        with self.assertRaisesRegex(PineError,"explicit symbol mintick"):
            p.step(Bar(0,1,10,10,10,10,0))
        self.assertEqual(p.count,0)
