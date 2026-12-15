"""Keltner envelopes use source/range EMA and closed chart coordinates."""
from fractions import Fraction
import unittest

from pine_frontend import PineError
from pine_replay_checkpoint import capture, restore
from pine_runtime import Bar, PineRuntime


ROWS = ((3,5,2,4), (8,9,7,8), (8,9,6,7), (2,3,1,2), (4,6,3,5), (5,9,4,8))
SCRIPT = """
indicator("Independent Keltner")
[b,u,l]=ta.kc(close,3,2)
[rb,ru,rl]=ta.kc(useTrueRange=false,mult=2,length=3,source=close)
plot(b)
plot(u)
plot(l)
plot(ta.kcw(close,3,2))
plot(rb)
plot(ru)
plot(rl)
plot(ta.kcw(useTrueRange=false,mult=2,length=3,source=close))
"""


def bar_of(i, row, volume=1):
    return Bar(60_000*i,60_000*(i+1),*row,volume)


def series_oracle(rows, *, use_true):
    basis, size, prior = None, None, None
    for _,high,low,close in rows:
        basis = Fraction(close) if basis is None else (basis+close)/2
        span = (high-low if not use_true else None if prior is None else
                max(high-low,abs(high-prior),abs(low-prior)))
        if span is not None:
            size=Fraction(span) if size is None else (size+span)/2
        prior=close
        if size is None:
            yield (float(basis),None,None,None)
        else:
            yield tuple(map(float,(basis,basis+2*size,basis-2*size,4*size/basis)))


class KeltnerTest(unittest.TestCase):
    def test_both_versions_and_span_modes_match_a_separate_exact_fraction_oracle(self):
        expected=tuple(zip(series_oracle(ROWS,use_true=True),series_oracle(ROWS,use_true=False)))
        for version in (5,6):
            vm=PineRuntime(f"//@version={version}"+SCRIPT)
            for i,row in enumerate(ROWS):
                actual=tuple(v for _,v in vm.step(bar_of(i,row)).plots)
                self.assertEqual(actual,(*expected[i][0],*expected[i][1]))

    def test_conditional_call_uses_actual_previous_chart_close_and_not_last_called_bar(self):
        code="""//@version=6
indicator("Conditional Keltner")
float top=na
if bar_index==0 or bar_index==2
    [b,u,l]=ta.kc(close,3,1)
    top:=u
plot(top)
"""
        vm=PineRuntime(code)
        output=[vm.step(bar_of(i,row)).plots[0][1] for i,row in enumerate(ROWS[:3])]
        # Updates site source on 4 then 7: EMA 5.5. Previous chart close 8,
        # not the first call's close 4, makes the new true range 3, not 5.
        self.assertEqual(output,[None,None,8.5])

    def test_realtime_rollback_and_closed_replay_resume(self):
        code="//@version=6"+SCRIPT
        offline,live,replay,resumed=(PineRuntime(code) for _ in range(4))
        for i,row in enumerate(ROWS):
            final=bar_of(i,row,4)
            o,h,l,c=row
            open_tick=bar_of(i,(o,h,l,o),1)
            live.step(open_tick,mode="realtime",confirmed=False)
            exact=offline.step(final).plots
            self.assertEqual(live.step(final,mode="realtime").plots,exact)
            replay.chart_meta["chart.right_visible_bar_time"]=final.time
            answer=replay.step(final,mode="replay")
            self.assertEqual(answer.plots,exact)
            if i==2:
                state=capture(3,(("kc",replay),),(("kc",answer,None),))
                restore(state,3,(("kc",resumed),),final)
            elif i>2:
                resumed.chart_meta["chart.right_visible_bar_time"]=final.time
                self.assertEqual(resumed.step(final,mode="replay"),answer)

    def test_foreign_option_and_zero_denominator_fail_without_mock_value(self):
        wrong='//@version=6\nindicator("KC")\nplot(ta.kcw(close,3,2,1))'
        with self.assertRaisesRegex(PineError,"useTrueRange"):
            PineRuntime(wrong).step(bar_of(0,ROWS[0]))
        zero='//@version=6\nindicator("KC")\nplot(ta.kcw(0.0,3,2,false))'
        self.assertIsNone(PineRuntime(zero).step(bar_of(0,ROWS[0])).plots[0][1])
