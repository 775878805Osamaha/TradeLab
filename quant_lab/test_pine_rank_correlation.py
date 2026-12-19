"""Independent rank formula witnesses for Pine's bounded causal RCI."""
import math
import random
import unittest

from pine_frontend import PineError
from pine_replay_checkpoint import capture, restore
from pine_runtime import Bar, PineRuntime
from pine_ta_statistics import TAStatisticsCall

M=60_000


def row(i, price=0, period=1, *, opening=None, hi=None, lo=None):
    start=i*period*M
    return Bar(start,start+period*M,price if opening is None else opening,
               price if hi is None else hi,price if lo is None else lo,price,1)


def oracle(values):
    # Pairwise definition deliberately independent of production sorting,
    # integer doubled midranks and closed-form time variance.
    if None in values or len(values)<2:
        return None
    ranks = [sum(q < p for q in values) + (sum(q == p for q in values)-1)/2
             for p in values]
    center=(len(values)-1)/2
    a=[i-center for i in range(len(values))]
    b=[rank-center for rank in ranks]
    denominator=math.sqrt(sum(x*x for x in a)*sum(y*y for y in b))
    return 100*sum(x*y for x,y in zip(a,b))/denominator if denominator else None


def source(version,body):
    return f'//@version={version}\nindicator("Rank correlation")\n'+body


def vals(out):
    return tuple(x for _,x in out.plots)


class PineRankCorrelationTests(unittest.TestCase):
    def same(self, actual, expected):
        if expected is None:
            self.assertIsNone(actual)
        else:
            self.assertAlmostEqual(actual,expected,places=11)

    def test_random_ties_sparse_flat_and_high_integer_rank_exactness(self):
        bins=[0,1,1,3,3,2,2,None,2**53,2**53+1]
        rng=random.Random(20261216)
        stream=[rng.choice(bins) for _ in range(190)]
        for length in (2,3,4,7,13):
            call=TAStatisticsCall("rci")
            for i,value in enumerate(stream):
                expected=oracle(stream[i-length+1:i+1]) if i+1>=length else None
                self.same(call.update(value,length),expected)
            self.assertEqual(call._window.maxlen,length)
        for sequence,want in (((1,2,3,4),100),((4,3,2,1),-100),
                              ((3,3,3,3),None),((10,12,15,12),63.245553203367585)):
            call=TAStatisticsCall("rci")
            for value in sequence:
                output=call.update(value,4)
            self.same(output,want)

    def test_v5_v6_named_and_positionally_missing_plot_is_float(self):
        code="""data = bar_index == 3 ? float(na) : close
r = ta.rci(length=4, source=data)
plot(r)
plot(ta.rci(data,4))
"""
        prices=(10,12,15,12,17,18,18,19,20)
        values=list(prices)
        values[3]=None
        for version in (5,6):
            vm=PineRuntime(source(version,code))
            for i,p in enumerate(prices):
                expected=oracle(values[i-3:i+1]) if i>=3 else None
                out=vals(vm.step(row(i,p)))
                self.same(out[0],expected)
                self.same(out[1],expected)
            self.assertEqual(vm.types["r"],"float")

    def test_realtime_rollback_never_commits_provisional_rank(self):
        code=source(6,"plot(ta.rci(close,3))")
        vm=PineRuntime(code)
        vm.step(row(0,1))
        vm.step(row(1,2))
        for price,done in ((9,False),(0,False),(3,True)):
            actual=vals(vm.step(row(2,price,opening=2,hi=9,lo=0),
                                mode="realtime",confirmed=done))[0]
            self.same(actual,oracle((1,2,price)))
        self.same(vals(vm.step(row(3,4)))[0],100)

    def test_multiple_timeframe_confirmed_history_and_replay_disk_shape(self):
        code=source(6,'plot(request.security("X:B","2",ta.rci(close,2)))')
        args=dict(chart_symbol="X:A",chart_timeframe="1",feeds={
            ("X:B","2"):(row(0,8,2),row(1,11,2),row(3,10,2),row(4,900,2)),
        })
        def step(vm,i,mode):
            vm.chart_meta["chart.right_visible_bar_time"]=i*M
            return vm.step(row(i,5),mode=mode)
        want=(None,None,None,100,100,100,100,-100)
        hist=PineRuntime(code,**args)
        self.assertEqual(tuple(vals(step(hist,i,"historical"))[0] for i in range(8)),want)
        original=PineRuntime(code,**args)
        for i in range(5):
            received=step(original,i,"replay")
        packed=capture(5,(("rank",original),),(("rank",received,None),))
        resumed=PineRuntime(code,**args)
        restore(packed,5,(("rank",resumed),),row(4,5))
        for i in range(5,8):
            self.assertEqual(step(original,i,"replay"),step(resumed,i,"replay"))
        self.assertEqual(next(iter(resumed.remote_contexts.values()))[0].count,3)

    def test_wrong_arity_nonnumeric_and_changed_length_fail_closed(self):
        for body,why in (("plot(ta.rci(close))","wrong arity"),
                         ("plot(ta.rci(true, 4))","numeric sample"),
                         ("plot(ta.rci(close, 10001))","lookback")):
            vm=PineRuntime(source(6,body))
            with self.assertRaisesRegex(PineError,why):
                vm.step(row(0,1))
            self.assertEqual(vm.count,0)
        vm=PineRuntime(source(6,"plot(ta.rci(close, 2 + bar_index))"))
        vm.step(row(0,1))
        with self.assertRaisesRegex(PineError,"dynamic lengths not supported"):
            vm.step(row(1,2))
        self.assertEqual(vm.count,1)
