"""Raw stochastic percentage, before optional K/D smoothing.

Formula from TradingView's Stochastic indicator guide. Local engine profile
for warm-up and sparse inputs is not a TradingView runtime parity assertion.
"""
import unittest
from tempfile import TemporaryDirectory

from pine_frontend import PineError
from pine_replay_checkpoint_store import ReplayCheckpointStore
from pine_replay_session import ReplayScript
from pine_runtime import Bar, PineRuntime
from pine_ta_statistics import TAStatisticsCall
from test_pine_replay_session import create

M = 60_000

def bar(i, hi, lo, close):
    return Bar(i*M,(i+1)*M,close,hi,lo,close,1)

def vals(result):
    return tuple(value for _,value in result.plots)


class StochasticWindowTests(unittest.TestCase):
    def test_v5_and_v6_positional_named_and_causal_window_match_reference(self):
        src = '''
indicator("Raw stochastic")
plot(ta.stoch(close,high,low,3))
plot(ta.stoch(period=3,valley=low,source=close,peak=high))
plot(ta.dev(length=2,source=close))
'''
        rows = [(12,8,9),(14,7,10),(16,11,15),(18,12,12),(20,15,19)]
        for v in (5,6):
            vm = PineRuntime(f'//@version={v}\n'+src)
            for i,(hi,lo,close) in enumerate(rows):
                pair = rows[max(0,i-1):i+1]
                dev = abs(pair[0][2]-pair[1][2])/2 if len(pair)==2 else None
                ref = None
                if i>=2:
                    window=rows[i-2:i+1]
                    minimum=min(item[1] for item in window)
                    ref=(close-minimum)/(max(item[0] for item in window)-minimum)*100
                self.assertEqual(vals(vm.step(bar(i,hi,lo,close))), (ref,ref,dev))

    def test_series_period_and_provisional_update_do_not_leak_into_committed_window(self):
        src = '''//@version=6
indicator("changing stochastic")
n = bar_index % 2 == 0 ? 3 : 2
plot(ta.stoch(close, high, low, n))
'''
        truth = PineRuntime(src)
        live = PineRuntime(src)
        rows = [(11,9,10),(13,10,12),(13,8,11),(15,7,14),(15,10,11)]
        for i,(hi,lo,close) in enumerate(rows):
            provisional=Bar(i*M,(i+1)*M,close,hi,lo,lo,1)
            live.step(provisional, mode="realtime", confirmed=False)
            final=bar(i,hi,lo,close)
            self.assertEqual(vals(live.step(final,mode="realtime")),vals(truth.step(final)))

    def test_sparse_zero_span_and_extreme_finite_bounds(self):
        tap=TAStatisticsCall("stoch")
        self.assertIsNone(tap.update(2,2,2,2))
        self.assertIsNone(tap.update(2,2,2,2))
        self.assertIsNone(tap.update(None,4,1,2))
        self.assertEqual(tap.update(3,None,1,2), 2/3*100)
        self.assertEqual(TAStatisticsCall("stoch").update(0,1.7e308,-1.7e308,1), 50)
        with self.assertRaisesRegex(ValueError,"dynamic stochastic period"):
            TAStatisticsCall("stoch",dynamic=True).update(1,2,0,5001)
        with self.assertRaisesRegex(PineError,"invalid or unsupported lookback"):
            PineRuntime('//@version=6\nindicator("bad")\nplot(ta.stoch(close,high,low,0))').step(bar(0,12,8,9))

    def test_durable_resume_keeps_dynamic_window_and_retains_historical_prefix(self):
        src='''//@version=6
indicator("dynamic stochastic Replay")
p = bar_index % 2 == 0 ? 3 : 6
plot(ta.stoch(close,high,low,p))
'''
        bars=tuple(bar(i,12+i,8+i,9+i) for i in range(32))
        scripts=(ReplayScript("stochastic",src),)
        with TemporaryDirectory() as root:
            with ReplayCheckpointStore(root) as store:
                a=create(bars,scripts,checkpoint_store=store,max_checkpoints=0)
                a.seek(12)
                self.assertGreater(a.persist_checkpoint(),0)
                expected=a.seek(23).scripts
            with ReplayCheckpointStore(root) as store:
                b=create(bars,scripts,checkpoint_store=store,max_checkpoints=0)
                self.assertEqual(b.seek(12).processed_bars,0)
                self.assertEqual(b.checkpoint_restore_status,("disk",0))
                self.assertEqual(b.seek(23).scripts,expected)
