"""Pine percent rank compares only to real preceding source observations."""
from fractions import Fraction
import random
import unittest

from pine_feed_context import RequestContext, RequestObservation
from pine_frontend import PineError
from pine_replay_checkpoint import capture, restore
from pine_runtime import Bar, PineRuntime
from pine_ta_statistics import TAStatisticsCall

M=60_000


def row(i, x=10, *, width=1, opening=None, hi=None, lo=None):
    return Bar(i*width*M,(i+1)*width*M,x if opening is None else opening,
               x if hi is None else hi,x if lo is None else lo,x,1)


def source(version,body):
    return f'//@version={version}\nindicator("Previous rank")\n'+body


def vals(out):
    return tuple(v for _,v in out.plots)


class PinePercentRankTests(unittest.TestCase):
    def test_exact_prior_windows_ties_large_ints_and_positional_missing(self):
        prices=[2**53,2**53+1,2**53,0,None,0,1,1,-2,5,4]
        rng=random.Random(2)
        prices.extend(rng.choice(prices[:11]) for _ in range(220))
        for n in (1,2,3,7,19):
            kernel=TAStatisticsCall("percentrank")
            for i,value in enumerate(prices):
                prior=prices[i-n:i] if i>=n else []
                if value is None or not prior or None in prior:
                    expected=None
                else:
                    count=len([p for p in prior if p <= value])
                    expected=float(Fraction(100*count,n))
                self.assertEqual(kernel.update(value,n),expected)
            self.assertEqual(len(kernel._window),n)

    def test_typed_na_named_and_off_by_one_in_both_versions(self):
        code="""float sample = bar_index == 2 ? float(na) : close
r = ta.percentrank(length=1, source=sample)
plot(r)
plot(r[1])
"""
        prices=(10,1,999,3,3,2)
        expected=((None,None),(0,None),(None,0),(None,None),(100,None),(0,100))
        for version in (5,6):
            vm=PineRuntime(source(version,code))
            for i,p in enumerate(prices):
                self.assertEqual(vals(vm.step(row(i,p))),expected[i])
            self.assertEqual(vm.types["r"],"float")

    def test_provisional_rank_does_not_replace_previous_or_confirmed_history(self):
        vm=PineRuntime(source(6,"r = ta.percentrank(close,1)\nplot(r)\nplot(r[1])\n"))
        vm.step(row(0,10))
        for price,confirmed,want in (
            (900,False,(100,None)),(0,False,(0,None)),(20,True,(100,None)),
        ):
            current=row(1,price,opening=10,hi=900,lo=0)
            self.assertEqual(vals(vm.step(current, mode="realtime", confirmed=confirmed)),want)
        self.assertEqual(vals(vm.step(row(2,30))), (100,100))

    def test_lagged_sparse_htf_rank_agrees_at_confirmed_boundary_and_replay_restore(self):
        code=source(6,"""plot(request.security("X:B","2",ta.percentrank(close,1)[1],
                             lookahead=barmerge.lookahead_on))
plot(request.security("X:B","2",ta.percentrank(close,1)[1],
                      gaps=barmerge.gaps_on,lookahead=barmerge.lookahead_on))
""")
        opts=dict(chart_symbol="X:A",chart_timeframe="1",feeds={
            ("X:B","2"):(row(0,10,width=2), row(1,20,width=2), row(3,5,width=2),
                          row(4,999,width=2)),
        })
        expected=((None,None),(None,None),(None,None),(None,None),
                  (100,100),(100,None),(100,None),(100,None),(0,0),(0,None))
        historical, replay, live=(PineRuntime(code,**opts) for _ in range(3))
        def step(vm,i,mode):
            vm.chart_meta["chart.right_visible_bar_time"]=i*M
            options={} if mode!="realtime" else dict(request_context=RequestContext("realtime"),
                    request_observation=RequestObservation((i+1)*M))
            return vm.step(row(i),mode=mode,**options)
        for i, want in enumerate(expected):
            self.assertEqual(vals(step(historical,i,"historical")),want)
            self.assertEqual(vals(step(live,i,"realtime")),want)
        for i in range(7):
            tick=step(replay,i,"replay")
        state=capture(7,(("percent",replay),),(("percent",tick,None),))
        restored=PineRuntime(code,**opts)
        restore(state,7,(("percent",restored),),row(6))
        for i in range(7,len(expected)):
            self.assertEqual(vals(step(restored,i,"replay")),expected[i])

    def test_diagnostics_remain_fail_closed(self):
        for body,why in (("plot(ta.percentrank(true,2))","numeric sample"),
                         ("plot(ta.percentrank(close))","wrong arity"),
                         ("plot(ta.percentrank(close,10001))","lookback")):
            vm=PineRuntime(source(6,body))
            with self.assertRaisesRegex(PineError,why):
                vm.step(row(0))
            self.assertEqual(vm.count,0)
        vm=PineRuntime(source(6,"plot(ta.percentrank(close, bar_index + 1))"))
        vm.step(row(0))
        with self.assertRaisesRegex(PineError,"dynamic lengths"):
            vm.step(row(1))
        self.assertEqual(vm.count,1)
