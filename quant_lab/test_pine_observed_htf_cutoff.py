from bisect import bisect_right
import unittest

from pine_frontend import PineError
from pine_replay_checkpoint import capture, restore
from pine_runtime import Bar, PineRuntime


REMOTE_OPEN = (0, 120000, 240000, 360000, 480000)
REMOTE_CLOSE = (120000, 210000, 360000, 450000, 600000)
CHART_BOUNDS = (
    (0,60000), (60000,120000), (120000,180000), (180000,210000),
    (210000,240000), (240000,300000), (300000,360000), (360000,420000),
    (420000,450000), (450000,480000), (480000,540000), (540000,600000),
)
CHART = tuple(Bar(a,b,999.,999.,999.,999.,1.) for a,b in CHART_BOUNDS)
PROBE = '''
probe() =>
    array<float> prices = array.from(close)
    array.get(prices, close == 99 ? 1 : 0)
plot(request.security("X:B","2",probe()[1],lookahead=barmerge.lookahead_on))
'''
MORE = '''
plot(request.security("X:B","2",probe()[2],lookahead=barmerge.lookahead_on))
plot(request.security("X:B","2",probe()[1],gaps=barmerge.gaps_on,lookahead=barmerge.lookahead_on))
'''


def engine(version, *, poisoned, extra=False):
    remote = [Bar(a,b,p,p,p,p,1.) for a,b,p in zip(
        REMOTE_OPEN,REMOTE_CLOSE,(10.,99. if poisoned else 20.,30.,40.,50.))]
    return PineRuntime(f'//@version={version}\nindicator("Observed lag")\n'
                       + PROBE + (MORE if extra else ""),
                       chart_symbol="X:A",chart_timeframe="1",observed_chart=True,
                       observed_feeds={("X:B","2"):remote})


class ObservedConfirmedLookaheadTest(unittest.TestCase):
    def test_unselected_shortened_bucket_is_not_executed(self):
        for version in (5,6):
            runtime=engine(version,poisoned=True)
            expected=[None,None,10,10,10]
            self.assertEqual([runtime.step(row).plots[0][1] for row in CHART[:5]], expected)
            child,_=next(iter(runtime.remote_contexts.values()))
            self.assertEqual(child.count,1)
            # At the next actual bucket open the shortened sample becomes
            # the selected prior result, so its deterministic error applies.
            with self.assertRaisesRegex(PineError,"array index 1"):
                runtime.step(CHART[5])

    def test_gaps_offsets_and_replay_restore_preserve_exact_values(self):
        values=(10.,20.,30.,40.,50.)
        def inspected(runtime, row):
            runtime.chart_meta['chart.right_visible_bar_time']=row.time
            return runtime.step(row,mode="replay")
        for version in (5,6):
            reference=engine(version,poisoned=False,extra=True)
            actual=[]
            for row in CHART:
                frame=inspected(reference,row)
                k=bisect_right(REMOTE_OPEN,row.time)-1
                expected=(values[k-1] if k>=1 else None,
                          values[k-2] if k>=2 else None,
                          values[k-1] if k>=1 and row.time==REMOTE_OPEN[k] else None)
                self.assertEqual(tuple(v for _,v in frame.plots),expected)
                actual.append(frame)
                counts=[child.count for child,_ in reference.remote_contexts.values()]
                self.assertEqual(sorted(counts), sorted([max(0,k),max(0,k-1),max(0,k)]))
            first=engine(version,poisoned=False,extra=True)
            for row in CHART[:4]:
                last=inspected(first,row)
            state=capture(4,(("observed",first),),(("observed",last,None),))
            restored=engine(version,poisoned=False,extra=True)
            restore(state,4,(("observed",restored),),CHART[3])
            self.assertEqual([inspected(restored,row) for row in CHART[4:]],actual[4:])
