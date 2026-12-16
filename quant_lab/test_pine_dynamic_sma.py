"""Dynamic Pine SMA preserves the actual historical non-NA sample suffix."""
from fractions import Fraction
import random
import unittest

from pine_frontend import PineError
from pine_replay_checkpoint import capture, restore
from pine_runtime import Bar, PineRuntime
from pine_series_ops import SeriesCall
from pine_ta import TACall

M=60_000


def bar(i, price=10, *, period=1, opening=None, high=None, low=None):
    t=i*period*M
    return Bar(t,t+period*M,price if opening is None else opening,
               price if high is None else high,price if low is None else low,price,1)


def src(v,body):
    return f'//@version={v}\nindicator("Series-width average")\n'+body


def vals(result):
    return tuple(value for _,value in result.plots)


class DynamicSMA(unittest.TestCase):
    def test_random_exact_oracle_fixed_budget_and_overflow_safe_average(self):
        rng=random.Random(77)
        values=[]
        dynamic=SeriesCall("dynamic_sma")
        for i in range(5200):
            sample=rng.choice((1,2,-3,15,None))
            if sample is not None:
                values.append(sample)
            length=rng.choice((1,2,7,20,57,200,5000))
            expected=float(Fraction(sum(values[-length:]),length)) if len(values)>=length else None
            self.assertEqual(dynamic.update(sample,length),expected)
        self.assertEqual(dynamic.values.maxlen,5000)
        bounded=SeriesCall("dynamic_sma")
        for value in range(5100):
            self.assertEqual(bounded.update(value,1),value)
        self.assertEqual((len(bounded.values),bounded.values[0]),(5000,100))
        self.assertEqual(bounded.update(5100,5000),2600.5)
        largest=SeriesCall("dynamic_sma")
        self.assertIsNone(largest.update(1e308,2))
        self.assertEqual(largest.update(1e308,2),1e308)

    def test_v5_v6_widen_shrink_named_and_aggregate_valid_data_only(self):
        body="""float sample = bar_index == 2 ? float(na) : close
int width = bar_index == 0 or bar_index == 4 ? 1 : (bar_index == 3 ? 3 : 2)
a = ta.sma(length=width, source=sample)
b = ta.sma(sample, 2)
calc(float value, int n) => ta.sma(value,n)
c = calc(sample,width)
plot(a)
plot(b)
plot(c)
plot(a[1])
"""
        widened=70/3
        want=((10,None,10,None),(15,15,15,10),(15,15,15,15),(widened,30,widened,15),
              (50,45,50,widened),(55,55,55,50))
        for v in (5,6):
            vm=PineRuntime(src(v,body))
            for i,expected in enumerate(want):
                self.assertEqual(vals(vm.step(bar(i,10+i*10))),expected)
            self.assertEqual(sum(type(state) is TACall for state in vm.ta.values()),1)
            self.assertEqual(sum(type(state) is SeriesCall and state.name=="dynamic_sma"
                                 for state in vm.ta.values()),2)
            self.assertEqual(vm.types["a"],"float")

    def test_realtime_does_not_retain_earlier_provisional_price_or_width(self):
        vm=PineRuntime(src(6,"""int n = close > 40 ? 1 : 2
a=ta.sma(close,n)
plot(a)
plot(a[1])
"""))
        self.assertEqual(vals(vm.step(bar(0,10))),(None,None))
        for price,done,want in (
            (100,False,(100,None)),(2,False,(6,None)),(20,True,(15,None)),
        ):
            current=bar(1,price,opening=10,high=100,low=2)
            self.assertEqual(vals(vm.step(current,mode="realtime",confirmed=done)),want)
        self.assertEqual(vals(vm.step(bar(2,30))),(25,15))

    def test_sparse_confirmed_htf_child_and_replay_checkpoint(self):
        code=src(6,"""plot(request.security("X:B","2",
                ta.sma(close,bar_index % 2 == 0 ? 1 : 2)))
""")
        opts=dict(chart_symbol="X:A",chart_timeframe="1",feeds={
            ("X:B","2"):(bar(0,12,period=2),bar(2,30,period=2),
                          bar(3,7,period=2),bar(4,999,period=2)),
        })
        want=(None,12,12,12,12,21,21,7)
        def step(vm,i,mode):
            vm.chart_meta["chart.right_visible_bar_time"]=i*M
            return vm.step(bar(i),mode=mode)
        a,b=(PineRuntime(code,**opts) for _ in range(2))
        self.assertEqual(tuple(vals(step(a,i,"historical"))[0] for i in range(8)),want)
        for i in range(6):
            tick=step(b,i,"replay")
        packed=capture(6,(("sma",b),),(("sma",tick,None),))
        resumed=PineRuntime(code,**opts)
        restore(packed,6,(("sma",resumed),),bar(5))
        for i in range(6,8):
            self.assertEqual(vals(step(resumed,i,"replay")),(want[i],))
        self.assertEqual(next(iter(resumed.remote_contexts.values()))[0].count,3)

    def test_invalid_dynamic_width_does_not_write_history_and_fixed_limit_is_unchanged(self):
        for value in ("5001","0","1.5","int(na)"):
            code=f"n = bar_index == 0 ? 1 : {value}\nplot(ta.sma(close,n))"
            vm=PineRuntime(src(6,code))
            with self.subTest(value=value):
                if value == "1.5":
                    with self.assertRaisesRegex(PineError,"dynamic ta.sma length"):
                        vm.step(bar(0,8))
                    self.assertEqual(vm.count,0)
                    continue
                self.assertEqual(vals(vm.step(bar(0,8))),(8,))
                with self.assertRaisesRegex(PineError,"dynamic ta.sma length"):
                    vm.step(bar(1,100))
                self.assertEqual(vm.count,1)
                self.assertEqual(tuple(next(iter(vm.ta.values())).values),(8,))
        fixed=PineRuntime(src(6,"plot(ta.sma(close, 6000))"))
        self.assertEqual(vals(fixed.step(bar(0))),(None,))
        self.assertIs(type(next(iter(fixed.ta.values()))),TACall)
