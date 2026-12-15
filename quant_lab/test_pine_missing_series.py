"""Exact admitted scalar carry, typed color fill and replay continuation."""
import unittest

from pine_feed_context import RequestContext, RequestObservation
from pine_frontend import PineError
from pine_primitives import PineColor
from pine_replay_checkpoint import capture, restore
from pine_runtime import Bar, PineRuntime

MIN = 60_000
BODY = """int mark=bar_index % 3 == 1 ? 9007199254740993+bar_index : na
color paint=bar_index % 3 == 1 ? #1234567F : na
int held=fixnan(mark)
color memo=fixnan(paint)
color substitute=nz(paint)
color alternate=nz(paint,#AABBCC11)
float price=fixnan(close > 7 ? close : na)
plot(held,"held")
plot(1,"memory",color=memo)
plot(1,"fallback",color=substitute)
plot(1,"replacement",color=alternate)
plot(price,"price")
"""


def script(v, body=BODY):
    return f"//@version={v}\nindicator(\"Verified missing values\")\n{body}"


def bar(i, close, *, width=MIN, volume=1):
    return Bar(i * width, (i+1) * width, 5, max(10, close), min(5, close), close, volume)


class MissingSeriesTests(unittest.TestCase):
    def test_type_fidelity_and_rollback_and_checkpoint(self):
        mark = PineColor(0x12, 0x34, 0x56, 0x7f)
        blank = PineColor(0, 0, 0, 0)
        filled = PineColor(0xaa, 0xbb, 0xcc, 0x11)
        candles = [bar(i, v) for i, v in enumerate((3,4,9,4,10,7,2,8,1,6))]
        for version in (5, 6):
            with self.subTest(version=version):
                src = script(version)
                historical, realtime, replay, resumed = [PineRuntime(src) for _ in range(4)]
                last_price = last_int = last_color = None
                for i, candle in enumerate(candles):
                    tick = historical.step(candle)
                    if i % 3 == 1:
                        last_int = 9007199254740993 + i
                        last_color = mark
                    if candle.close > 7:
                        last_price = candle.close
                    self.assertEqual(dict(tick.plots)["held"], last_int)
                    if last_int is not None:
                        self.assertIs(type(dict(tick.plots)["held"]), int)
                    self.assertEqual(dict(tick.plots)["price"], last_price)
                    self.assertEqual([dict(v)["color"] for _, v in tick.visuals],
                                     [last_color, mark if i % 3 == 1 else blank,
                                      mark if i % 3 == 1 else filled])
                    self.assertEqual(dict(realtime.step(bar(i, 9, volume=0), mode="realtime",
                                                        confirmed=False).plots)["price"], 9)
                    self.assertEqual(realtime.step(candle, mode="realtime").plots, tick.plots)
                    replay.chart_meta["chart.right_visible_bar_time"] = candle.time
                    expected = replay.step(candle, mode="replay")
                    if i == 4:
                        packed = capture(5, (("x", replay),), (("x", expected, None),))
                        restore(packed, 5, (("x", resumed),), candle)
                    if i > 4:
                        resumed.chart_meta["chart.right_visible_bar_time"] = candle.time
                        self.assertEqual(resumed.step(candle, mode="replay"), expected)

    def test_confirmed_remote_carry_and_version_specific_overload(self):
        for version in (5, 6):
            src = script(version, '''plot(request.security("X:B","2",
    fixnan(close > 7 ? close : na)[1], lookahead=barmerge.lookahead_on))\n'''.replace("\n    ", " "))
            remote = tuple(bar(i, v, width=2*MIN) for i,v in enumerate((2,12,4,13)))
            settings = dict(chart_symbol="X:A", chart_timeframe="1", feeds={("X:B","2"):remote})
            historical,live = PineRuntime(src, **settings), PineRuntime(src, **settings)
            context = RequestContext("realtime")
            for i, expected in enumerate((None,None,None,None,12,12,12,12)):
                local = Bar(i*MIN, (i+1)*MIN, 999,999,999,999,1)
                self.assertEqual(dict(historical.step(local).plots)["Plot"], expected)
                self.assertEqual(dict(live.step(local,mode="realtime",request_context=context,
                    request_observation=RequestObservation((i+1)*MIN)).plots)["Plot"], expected)
        v5 = PineRuntime(script(5, '''bool sample = bar_index == 1 ? true : na
bool held = fixnan(sample)
plot(na(held) ? -1 : held ? 1 : 0)
'''))
        self.assertEqual([dict(v5.step(bar(i, 8)).plots)["Plot"] for i in range(4)], [-1,1,1,1])
        for patch in ('plot(fixnan(true) ? 1 : 0)', 'plot(fixnan("abc"))',
                      'plot(fixnan())', 'plot(fixnan(close, close))',
                      'color ink=na\nplot(close,color=nz(ink,2))',
                      'float missing=na\nplot(close,color=nz(missing,#123456))'):
            with self.subTest(patch=patch), self.assertRaises(PineError):
                PineRuntime(script(6, patch)).step(bar(0, 10))
