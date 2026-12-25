"""Ordinary TA tuples retain component types even before a numeric result."""
import unittest

from pine_frontend import PineError
from pine_replay_checkpoint import capture, restore
from pine_runtime import Bar, PineRuntime


SCRIPT = """
indicator("Typed TA tuples")
aPair() =>
    [basis, upper, lower] = ta.bb(close, 3, 2)
    [basis, upper, lower]
[basis, upper, lower] = aPair()
[_, ku, kl] = ta.kc(close, 3, 1)
[positive, negative, adx] = ta.dmi(2, 2)
[macd, signal, hist] = ta.macd(bar_index == 0 ? float(na) : close, 2, 3, 2)
[vwap, vu, vl] = ta.vwap(close, bar_index == 2, 1)
width = upper - lower
kcWidth = ku - kl
directional = positive - negative
trend = adx
momentum = hist
vwidth = vu - vl
plot(width)
plot(kcWidth)
plot(directional)
plot(trend)
plot(momentum)
plot(vwidth)
plot(upper[1])
"""


def bar(i, close=None):
    c = float(10 + 2*i if close is None else close)
    return Bar(i*60_000,(i+1)*60_000,c,c+1,c-1,c,2)


class BuiltinTupleWarmup(unittest.TestCase):
    def test_v5_v6_alias_history_and_independent_warmup(self):
        for version in (5, 6):
            with self.subTest(version=version):
                vm=PineRuntime(f"//@version={version}"+SCRIPT)
                outputs=[]
                for i in range(5):
                    outputs.append(tuple(v for _,v in vm.step(bar(i)).plots))
                self.assertEqual(outputs[0],(None,)*7)
                self.assertEqual(outputs[1],(None,6.,None,None,None,None,None))
                # The first input is missing. A 3-sample slow average and
                # two differences yield a histogram only on the fifth bar.
                self.assertEqual([row[4] for row in outputs], [None,None,None,None,0.])
                self.assertAlmostEqual(outputs[2][0],(8/3)**.5*4)
                self.assertEqual(outputs[2][2],200/3)
                self.assertEqual(outputs[2][3],None)
                self.assertEqual(outputs[2][5:],(0.,None))
                self.assertEqual(outputs[3][3],100.)
                self.assertEqual(outputs[3][5],2.)
                self.assertAlmostEqual(outputs[3][6],12+(8/3)**.5*2)
                for name in ("basis","upper","lower","ku","kl","positive","negative",
                             "adx","macd","signal","hist","vwap","vu","vl"):
                    self.assertEqual(vm.types[name],"float")
                self.assertNotIn("_",vm.types)

    def test_live_unconfirmed_and_restored_replay_match_closed_results(self):
        source="//@version=6"+SCRIPT
        history, live, replay, resumed=(PineRuntime(source) for _ in range(4))
        for i in range(5):
            c=bar(i)
            expected=history.step(c)
            live.step(Bar(c.time,c.time_close,c.open,c.open,c.low,c.low,1),
                      mode="realtime",confirmed=False)
            self.assertEqual(live.step(c,mode="realtime").plots,expected.plots)
            replay.chart_meta["chart.right_visible_bar_time"]=c.time
            frame=replay.step(c,mode="replay")
            self.assertEqual(frame.plots,expected.plots)
            if not i:
                packed=capture(1,(("typed",replay),),(("typed",frame,None),))
                restore(packed,1,(("typed",resumed),),c)
            else:
                resumed.chart_meta["chart.right_visible_bar_time"]=c.time
                self.assertEqual(resumed.step(c,mode="replay"),frame)

    def test_known_hint_does_not_type_a_different_tuple_or_wrong_arity(self):
        for body, error in (
                ("[a,b]=ta.bb(close,3,2)", "tuple arity mismatch"),
                ("[a,b,c]=ta.bb(close,3,2)\n[x,y]=[na,1]\nplain=x",
                 "declaration starts with na"),
                ("[a,b,c]=ta.vwap(close,true)", "tuple arity mismatch")):
            vm=PineRuntime('//@version=6\nindicator("Negative")\n'+body)
            with self.assertRaisesRegex(PineError,error):
                vm.step(bar(0))
            self.assertEqual(vm.count,0)
            self.assertFalse(vm.types)
