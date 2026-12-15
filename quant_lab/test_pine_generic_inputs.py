"""Ordinary scalar/source inputs across contexts, not cross-script linking."""
import unittest

from pine_feed_context import RequestContext, RequestObservation
from pine_frontend import PineError, compile_pine
from pine_primitives import PineColor
from pine_replay_session import PineReplaySession, ReplayScript
from pine_runtime import Bar, PineRuntime

MIN = 60_000


def row(i, value, *, size=MIN):
    return Bar(i * size, (i + 1) * size, 5, max(5, value) + 2,
               min(5, value) - 1, value, 1)


class GenericInputTests(unittest.TestCase):
    def test_typed_generic_overrides_rollback_and_rewind_for_both_versions(self):
        bars = tuple(row(i, v) for i, v in enumerate((4, 8, 2, 9, 7, 3, 12, 2, 10, 1)))
        for version in (5, 6):
            with self.subTest(version=version):
                active = ',active=enabled' if version == 6 else ''
                src = f'''//@version={version}
indicator("Input settings")
int length=input(title="Length",defval=2)
float adjust=input(1.25,"Adjust","tip","inline","group",display.none)
bool enabled=input(true,"Enabled")
color ink=input(color.orange,"Ink")
string mode=input("initial","Mode")
float price=input.source(title="Price",defval=high{active})
float generic=input(high,"Generic")
plot(price,"source",color=ink)
plot(generic,"generic")
plot(ta.sma(price,length)*adjust,"adjusted")
plot(enabled and mode=="changed" ? 1 : 0,"enabled")
'''
                ink = PineColor(2, 3, 4, 255)
                opts = dict(inputs={"Length": 3, "Adjust": 2.5, "Enabled": True,
                                    "Ink": ink, "Mode": "changed", "Price": "hlc3",
                                    "Generic": "high", "9:15": "ohlc4"})
                historical = PineRuntime(src, **opts)
                live = PineRuntime(src, **opts)
                replay = PineReplaySession(bars, (ReplayScript("witness", src, opts),),
                                           symbol="EX:A", timeframe="1", stride=8)
                golden = []
                for i, bar in enumerate(bars):
                    last = i == len(bars) - 1
                    tick = historical.step(bar, dataset_last=last)
                    golden.append(tick.plots)
                    v = dict(tick.plots)
                    self.assertAlmostEqual(v["source"], bar.hlc3)
                    self.assertEqual(v["generic"], bar.ohlc4)
                    self.assertEqual(v["enabled"], 1)
                    self.assertEqual(dict(tick.visuals[0][1])["color"], ink)
                    if i < 2:
                        self.assertIsNone(v["adjusted"])
                    else:
                        self.assertAlmostEqual(v["adjusted"],
                                               2.5 * sum(b.hlc3 for b in bars[i-2:i+1]) / 3)
                    pending = Bar(bar.time, bar.time_close, 5, 5, 5, 5, 0)
                    provisional = live.step(pending, mode="realtime", confirmed=False)
                    self.assertEqual(dict(provisional.plots)["source"], 5)
                    self.assertEqual(live.step(bar, mode="realtime").plots, tick.plots)
                for cursor in (10, 5, 6, 9, 2, 10):
                    self.assertEqual(replay.seek(cursor).scripts[0][1].plots, golden[cursor-1])

    def test_calculated_request_resolves_only_sealed_child_candle(self):
        for version in (5, 6):
            source = f'''//@version={version}
indicator("Confirmed source setting")
plot(request.security("EX:B", "2", input.source(close,"Peer")[1], lookahead=barmerge.lookahead_on), "peer")
'''
            bars = tuple(Bar(i * 2 * MIN, (i + 1) * 2 * MIN, 10, 30+i, 5+i, 7+i, 1) for i in range(4))
            settings = dict(chart_symbol="EX:A", chart_timeframe="1",
                            feeds={("EX:B", "2"): bars}, inputs={"Peer": "hlc3"})
            hist, live = PineRuntime(source, **settings), PineRuntime(source, **settings)
            realtime = RequestContext("realtime")
            for i in range(8):
                chart = Bar(i * MIN, (i + 1) * MIN, 999, 999, 999, 999, 1)
                expected = None if i < 2 else bars[i//2-1].hlc3
                self.assertEqual(dict(hist.step(chart).plots)["peer"], expected)
                self.assertEqual(dict(live.step(chart, mode="realtime",
                    request_context=realtime, request_observation=RequestObservation((i+1)*MIN)).plots)["peer"], expected)

    def test_defaults_and_strict_qualification(self):
        for version in (5, 6):
            header = f'//@version={version}\nindicator("Scoped inputs")\n'
            bar = row(0, 20)
            variants = {"hl2": bar.hl2, "hlcc4": bar.hlcc4}
            for name, expected in variants.items():
                for form in ("input", "input.source"):
                    out = PineRuntime(header + f"plot({form}({name}))").step(bar)
                    self.assertEqual(dict(out.plots)["Plot"], expected)
            for code in (
                    'simple float s=input(close)\nplot(s)',
                    'const float s=input.source(close)\nplot(s)',
                    'plot(input.source(close+1))',
                    'plot(input.source("External plot"))',
                    'plot(input(title="A",2))',
                    'plot(input(defval=2,defval=3))',
                    'plot(input(na))',
                    'plot(input(2,display="bad"))',
                    'plot(input(2,title=str.tostring(close)))',
            ):
                with self.subTest(version=version, code=code), self.assertRaises(PineError):
                    PineRuntime(header + code).step(bar)
            for form, override in [('input.source(close,"P")', "EX:B"),
                                   ('input(close,"P")', 1),
                                   ('input(2,"P")', 1.5)]:
                with self.subTest(version=version, form=form), self.assertRaises(PineError):
                    PineRuntime(header + f"plot({form})", inputs={"P": override}).step(bar)
        with self.assertRaises(PineError):
            compile_pine('//@version=5\nindicator("Metadata")\nplot(input(2,active=true))')
