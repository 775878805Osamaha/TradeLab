"""Per-bar arithmetic mean keeps its float type, missing inputs and feed context."""
from fractions import Fraction
import unittest

from pine_frontend import PineError
from pine_replay_checkpoint import capture, restore
from pine_runtime import Bar, PineRuntime


def row(i, c, width=60_000):
    t=i*width
    return Bar(t,t+width,c,c+2,c-2,c,2)


class MathAverage(unittest.TestCase):
    def test_v5_and_v6_values_and_typed_na_on_first_bar(self):
        code="""
indicator("Mean vs smooth")
const float baseline=math.avg(1,2,6)
m=math.avg(close, close[1], 2)
spread=m-baseline
plot(baseline)
plot(m)
plot(spread)
plot(math.avg(10,20))
"""
        for version in (5,6):
            vm=PineRuntime(f"//@version={version}"+code)
            for i,c in enumerate((9,4,16,1)):
                actual=tuple(v for _,v in vm.step(row(i,c)).plots)
                expect=(None,5.,22/3,19/3)[i]
                self.assertEqual(actual,(3.,expect,None if expect is None else expect-3.,15.))
            self.assertEqual(vm.types["m"],"float")
            self.assertEqual(vm.types["baseline"],"float")

    def test_bounded_arity_numeric_only_and_large_exact_witnesses(self):
        code="//@version=6\nindicator(\"Mean\")\n"
        args=",".join(map(str,range(64)))
        terms=("math.avg(1.7e308,1.7e308)",
               "math.avg(9223372036854775807,-9223372036854775807,3)",
               "math.avg(1.7e308,-1.7e308,33.0)",
               "math.avg(9223372036854775807,-9223372036854775808.0,1)",
               f"math.avg({args})")
        vm=PineRuntime(code+"\n".join(f"plot({expr})" for expr in terms))
        expect=(1.7e308,1.,11.,0.,float(Fraction(sum(range(64)),64)))
        self.assertEqual(tuple(v for _,v in vm.step(row(0,9)).plots),expect)
        for expr in ("math.avg(1)", f"math.avg({args},0)", "math.avg(true,1)",
                     'math.avg("bad",float(na))'):
            with self.subTest(expr=expr):
                with self.assertRaises(PineError):
                    PineRuntime(code+f"plot({expr})").step(row(0,9))

    def test_confirmed_higher_frame_and_replay_restore(self):
        src="""//@version=6
indicator("Causal mean")
m=request.security("X:B","2",math.avg(close,low)[1],
                    gaps=barmerge.gaps_on,lookahead=barmerge.lookahead_on)
a=m
lag=a[1]
plot(lag)
plot(a)
"""
        args=dict(chart_symbol="X:A",chart_timeframe="1",
                  feeds={("X:B","2"):[row(0,12,120_000),row(1,25,120_000),row(2,999,120_000)]})
        vm,resumed=(PineRuntime(src,**args) for _ in range(2))
        for i, expected in enumerate(((None,None),(None,None),(None,11.),(11.,None),(None,24.))):
            c=row(i,8)
            vm.chart_meta["chart.right_visible_bar_time"]=c.time
            frame=vm.step(c,mode="replay")
            self.assertEqual(tuple(v for _,v in frame.plots),expected)
            if not i:
                saved=capture(1,(("avg",vm),),(("avg",frame,None),))
                restore(saved,1,(("avg",resumed),),c)
            else:
                resumed.chart_meta["chart.right_visible_bar_time"]=c.time
                self.assertEqual(resumed.step(c,mode="replay"),frame)

    def test_unconfirmed_tick_does_not_enter_history(self):
        code="""//@version=6
indicator("Tick mean")
m=math.avg(close,open)
plot(m)
plot(m[1])
"""
        vm = PineRuntime(code)
        for i in range(3):
            c=row(i,10+i)
            preview=Bar(c.time,c.time_close,c.open,c.high,c.low,c.low,1)
            self.assertEqual(vm.step(preview,mode="realtime",confirmed=False).plots[0][1],9+i)
            self.assertEqual(tuple(v for _,v in vm.step(c,mode="realtime").plots),
                             (10+i,None if i==0 else 9+i))
