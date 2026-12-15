"""Independently check Pine named crossover families and causal event history."""
import unittest

from pine_feed_context import RequestContext, RequestObservation
from pine_frontend import PineError
from pine_primitives import PineColor
from pine_replay_checkpoint import capture, restore
from pine_runtime import Bar, PineRuntime

MIN = 60_000
HI = PineColor(0x12, 0x34, 0x56, 0x7f)
LO = PineColor(0xab, 0xcd, 0xef, 0x11)
ORDER = """bool up=ta.crossover(source2=5,source1=close)
bool down=ta.crossunder(source1=close,source2=5)
bool hit=ta.cross(close,source2=5)
int elapsed=ta.barssince(condition=hit)
int key=9007199254740993+bar_index
color mark=hit ? (up ? #1234567F : #ABCDEF11) : na
int earliest=ta.valuewhen(occurrence=1,source=key,condition=hit)
color latest=ta.valuewhen(occurrence=0,condition=hit,source=mark)
plot(up ? 1 : 0,"up")
plot(down ? 1 : 0,"down")
plot(hit ? 1 : 0,"hit")
plot(elapsed,"time")
plot(earliest,"prior")
plot(1,"paint",color=latest)
"""
POSITIONAL = (ORDER.replace("source2=5,source1=close", "close,5")
              .replace("source1=close,source2=5", "close,5")
              .replace("close,source2=5", "close,5")
              .replace("ta.barssince(condition=hit)", "ta.barssince(hit)")
              .replace("occurrence=1,source=key,condition=hit", "hit,key,1")
              .replace("occurrence=0,condition=hit,source=mark", "hit,mark,0"))


def script(version, body):
    return f'//@version={version}\nindicator("Named events")\n{body}'


def bar(i, value, frame=MIN, vol=1):
    return Bar(i*frame, (i+1)*frame, 5, max(value,10), min(value,5), value, vol)


class NamedEventTests(unittest.TestCase):
    def test_independent_4096_bar_oracle_and_reordered_argument_types(self):
        values = [5,7,5,3,5,8,9,5,2,1,5,6,5,4,5,8]
        values += [(i*i*13+17*i+(i//17)*19)%11 for i in range(4096-len(values))]
        for version in (5, 6):
            a = PineRuntime(script(version, ORDER))
            b = PineRuntime(script(version, POSITIONAL))
            last = previous = None
            paint = None
            for i, value in enumerate(values):
                old = values[i-1] if i else None
                up = old is not None and old <= 5 < value
                down = old is not None and old >= 5 > value
                if up or down:
                    last, previous = i, last
                    paint = HI if up else LO
                tick = a.step(bar(i,value))
                self.assertEqual(tick, b.step(bar(i,value)))
                self.assertEqual(dict(tick.plots), {
                    "up": int(up), "down": int(down), "hit": int(up or down),
                    "time": None if last is None else i-last,
                    "prior": None if previous is None else 9007199254740993 + previous,
                    "paint": 1,
                })
                self.assertEqual(dict(tick.visuals[0][1])["color"], paint)

    def test_realtime_provisional_and_durable_replay_keep_events_separate(self):
        values = [5,7,5,3,5,8,9,5,2,1,5,6,5,4,5,8]
        for version in (5,6):
            source = script(version, ORDER)
            a, live, replay, resumed = [PineRuntime(source) for _ in range(4)]
            for i, value in enumerate(values):
                candle = bar(i,value)
                expected = a.step(candle)
                live.step(bar(i,9,vol=0),mode="realtime",confirmed=False)
                self.assertEqual(live.step(candle,mode="realtime").plots,expected.plots)
                replay.chart_meta["chart.right_visible_bar_time"] = candle.time
                witness = replay.step(candle,mode="replay")
                if i==5:
                    graph=capture(6,(("r",replay),),(("r",witness,None),))
                    restore(graph,6,(("r",resumed),),candle)
                if i>5:
                    resumed.chart_meta["chart.right_visible_bar_time"] = candle.time
                    self.assertEqual(resumed.step(candle,mode="replay"),witness)

    def test_confirmed_requested_context_uses_only_previous_sealed_witnesses(self):
        body = '''plot(request.security("X:B", "2", ta.valuewhen(source=close,
condition=ta.cross(source2=5,source1=close),occurrence=0)[1],lookahead=barmerge.lookahead_on))
'''.replace("\ncondition", " condition")
        values = [5,7,5,3,5,8,9,5,2,1,5,6,5,4,5,8]
        bars = [bar(i,v,2*MIN) for i,v in enumerate(values)]
        opts = dict(chart_symbol="X:A", chart_timeframe="1", feeds={("X:B","2"):bars})
        for version in (5,6):
            a, live = PineRuntime(script(version,body), **opts), PineRuntime(script(version,body), **opts)
            context=RequestContext("realtime")
            for i in range(32):
                local=Bar(i*MIN,(i+1)*MIN,999,1000,998,999,1)
                events=[values[j] for j in range(1,i//2)
                        if values[j-1]<=5<values[j] or values[j-1]>=5>values[j]]
                last=events[-1] if events else None
                self.assertEqual(dict(a.step(local).plots)["Plot"], last)
                self.assertEqual(dict(live.step(local,mode="realtime",request_context=context,
                      request_observation=RequestObservation((i+1)*MIN)).plots)["Plot"], last)

    def test_legacy_nullable_booleans_and_invalid_named_shapes(self):
        prior = PineRuntime(script(5, 'bool condition=bar_index == 1 ? true : na\nplot(ta.barssince(condition=condition))'))
        self.assertEqual([dict(prior.step(bar(i,4)).plots)["Plot"] for i in range(4)],
                         [None,0,1,2])
        for body in (
            'plot(ta.barssince(condition=123))',
            'plot(ta.valuewhen(condition=true,source=close,occurrence=5000))',
            'plot(ta.valuewhen(condition=true,condition=false,source=close,occurrence=0))',
            'plot(ta.valuewhen(condition=true,occurrence=0))',
            'plot(ta.cross(source1=close,bogus=5) ? 1 : 0)',
        ):
            with self.subTest(body=body), self.assertRaises(PineError):
                PineRuntime(script(6,body)).step(bar(0,8))
