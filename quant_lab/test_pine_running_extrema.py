"""Running extrema stay causal, scalar-state and distinct from rolling ranks."""
import unittest

from pine_frontend import PineError
from pine_replay_checkpoint import capture, restore
from pine_runtime import Bar, PineRuntime
from pine_series_ops import SeriesCall

M=60_000


def source(version,body):
    return f'//@version={version}\nindicator("Running extremes")\n'+body


def row(i, close=10, *, period=1, opening=None, hi=None, lo=None):
    start=i*period*M
    return Bar(start,start+period*M,
               close if opening is None else opening,
               close if hi is None else hi,
               close if lo is None else lo,close,1)


def vals(result):
    return tuple(v for _,v in result.plots)


BASIC="""float sample = bar_index == 0 or bar_index == 4 ? float(na) : close
lowWater = ta.min(source=sample)
highWater = ta.max(sample)
plot(lowWater)
plot(highWater)
plot(highWater[1])
"""


class RunningExtremaTests(unittest.TestCase):
    def test_sparse_source_and_numeric_warmup_in_both_versions(self):
        closes=(1,4,-11,19,999,-12,5)
        want=((None,None,None),(4,4,None),(-11,4,4),(-11,19,4),
              (-11,19,19),(-12,19,19),(-12,19,19))
        for version in (5,6):
            vm=PineRuntime(source(version,BASIC))
            actual=[vals(vm.step(row(i,p))) for i,p in enumerate(closes)]
            self.assertEqual(tuple(actual),want)
            self.assertEqual((vm.types["lowWater"],vm.types["highWater"]),("float","float"))
            self.assertTrue(all(len(state.values)==0 for state in vm.ta.values()))

    def test_alltime_not_just_recent_and_ignores_missing_after_initial_sample(self):
        bounds=(SeriesCall("min"),SeriesCall("max"))
        feed=(-1000,1000)+(5,None,-5)*2400
        lo=hi=None
        for value in feed:
            if value is not None:
                lo=value if lo is None or value<lo else lo
                hi=value if hi is None or value>hi else hi
            self.assertEqual(tuple(call.update(value) for call in bounds),(lo,hi))
        self.assertEqual(tuple(call.running for call in bounds),(-1000,1000))
        self.assertEqual(tuple(len(call.values) for call in bounds),(0,0))

    def test_open_bar_extremes_rollback_to_last_confirmed_value(self):
        src=source(6,"plot(ta.min(close))\nplot(ta.max(close))\n")
        vm=PineRuntime(src)
        self.assertEqual(vals(vm.step(row(0,10))),(10,10))
        for closed,price,want in (
            (False,90,(10,90)),(False,1,(1,10)),(True,13,(10,13)),
        ):
            self.assertEqual(vals(vm.step(
                row(1,price,opening=10,hi=90,lo=1),mode="realtime",confirmed=closed,
            )),want)
        self.assertEqual(vals(vm.step(row(2,12))),(10,13))

    def test_remote_confirmed_sparse_child_replay_and_codec_restore(self):
        src=source(6, """plot(ta.max(close))
plot(request.security("X:B","2",ta.min(close)))
plot(request.security("X:B","2",ta.max(close)))
""")
        args=dict(chart_symbol="X:A",chart_timeframe="1",feeds={
            ("X:B","2"):(row(0,50,period=2),row(2,10,period=2),row(3,999,period=2)),
        })
        def step(vm,i,mode):
            vm.chart_meta["chart.right_visible_bar_time"]=i*M
            return vm.step(row(i,20+i),mode=mode)
        expected=((20,None,None),(21,50,50),(22,50,50),(23,50,50),(24,50,50),(25,10,50))
        hist=PineRuntime(src,**args)
        self.assertEqual(tuple(vals(step(hist,i,"historical")) for i in range(6)),expected)
        replay=PineRuntime(src,**args)
        for i in range(3):
            output=step(replay,i,"replay")
            self.assertEqual(vals(output),expected[i])
        packed=capture(3,(("water",replay),),(("water",output,None),))
        resumed=PineRuntime(src,**args)
        restore(packed,3,(("water",resumed),),row(2,22))
        for i in range(3,6):
            self.assertEqual(vals(step(resumed,i,"replay")),expected[i])
        for child,_ in resumed.remote_contexts.values():
            self.assertEqual(child.count,2)

    def test_invalid_source_and_arity_do_not_commit(self):
        for body,why in (("plot(ta.min(true))","numeric series"),
                         ("plot(ta.max(close,3))","one numeric source"),
                         ("plot(ta.max(length=3))","unknown or duplicate argument")):
            with self.subTest(body=body):
                vm=PineRuntime(source(6,body))
                with self.assertRaisesRegex(PineError,why):
                    vm.step(row(0))
                self.assertEqual(vm.count,0)
                self.assertFalse(vm.ta)
