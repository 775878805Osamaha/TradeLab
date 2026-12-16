"""Official Pine volume-index series with an independent rational oracle."""
from fractions import Fraction
import os
import unittest

from pine_feed_context import FeedIdentity, RequestContext, RequestObservation
from pine_replay_checkpoint import capture, restore
from pine_replay_checkpoint_binary import decode_binary, encode_binary
from pine_replay_checkpoint_codec import decode_graph, encode_graph
from pine_runtime import Bar, PineRuntime
from test_pine_request_dispersion import _receipt
from test_pine_williams_flow import M, fixture, script, values


def oracle(rows):
    negative = positive = Fraction(1)
    before = None
    for row in rows:
        c, h, l, v = (Fraction(x) for x in (row.close, row.high, row.low, row.volume))
        if before is not None:
            prior_c, prior_v = before
            negative, positive = negative or Fraction(1), positive or Fraction(1)
            if c and prior_c:
                if v < prior_v:
                    negative = negative * c / prior_c
                elif v > prior_v:
                    positive = positive * c / prior_c
        yield float(negative), float(positive), float((2*c-h-l)*v/(h-l)) if h != l else None
        before = c, v


class VolumeIndexTests(unittest.TestCase):
    def assert_samples(self, frame, expected):
        actual = values(frame)
        self.assertEqual(len(actual), len(expected))
        for got, want in zip(actual, expected):
            if want is None:
                self.assertIsNone(got)
            else:
                self.assertAlmostEqual(got, want, delta=max(abs(want), 1)*1e-12)

    def check_primary(self, rows):
        for version in (5, 6):
            code = script(version, '''
p = ta.pvi
n = ta.nvi
i = ta.iii
plot(bar_index > 1 ? n : na)
plot(p)
plot(i)
plot(ta.nvi[1])
''')
            live, replay, fresh = (PineRuntime(code) for _ in range(3))
            last_n = None
            for j, (bar, (n,p,i)) in enumerate(zip(rows,oracle(rows))):
                with self.subTest(version=version, j=j):
                    expected = (n if j > 1 else None,p,i,last_n)
                    poison = Bar(bar.time,bar.time_close,bar.open,bar.high,bar.low,bar.open,bar.volume/2)
                    live.step(poison,mode="realtime",confirmed=False)
                    self.assert_samples(live.step(bar,mode="realtime",confirmed=True),expected)
                    replay.chart_meta["chart.right_visible_bar_time"] = bar.time
                    tape = replay.step(bar,mode="replay")
                    self.assert_samples(tape,expected)
                    for name in ("p","i","n"):
                        self.assertEqual(replay.types[name],"float")
                    if j == 2:
                        self.assertEqual(len(replay.ta[("ta.nvi",)].values),1)
                        document=capture(3,(("flow",replay),),(("flow",tape,None),))
                        wire = encode_binary(encode_graph(document), 2 * 1024 * 1024)
                        restore(decode_graph(decode_binary(wire)),3,(("flow",fresh),),bar)
                        self.assertEqual(fresh.ta[("ta.nvi",)].values.maxlen,1)
                    elif j > 2:
                        fresh.chart_meta["chart.right_visible_bar_time"] = bar.time
                        self.assertEqual(fresh.step(bar,mode="replay"),tape)
                    last_n = n

    def test_advance_once_per_confirmed_bar_checkpoint_and_discard_live_tick(self):
        self.check_primary(fixture(M))

    def test_confirmed_mtf_peer_does_not_use_provisional_volume_or_alias_chart(self):
        rows=fixture(2*M)
        expected=tuple(oracle(rows))
        for version in (5,6):
            code=script(version,'''
float n=request.security("X:B","2",ta.nvi[1],lookahead=barmerge.lookahead_on)
float p=request.security("X:B","2",ta.pvi[1],lookahead=barmerge.lookahead_on)
float i=request.security("X:B","2",ta.iii[1],lookahead=barmerge.lookahead_on)
plot(n)
plot(p)
plot(i)
''')
            args=dict(feeds={("X:B","2"):rows},chart_symbol="X:A",chart_timeframe="1")
            hist,live=(PineRuntime(code,**args) for _ in range(2))
            for j, bar in enumerate(fixture(M)):
                expected_row=expected[j//2-1] if j>=2 else (None,None,None)
                self.assert_samples(hist.step(bar),expected_row)
                for confirmed, asof in ((False,bar.time+1),(True,bar.time_close)):
                    opening=(asof//(2*M))*(2*M)
                    poison=Bar(opening,opening+2*M,400,999,1,999,3000)
                    result=live.step(bar,mode="realtime",confirmed=confirmed,
                        request_context=RequestContext("realtime"),
                        request_observation=RequestObservation(asof,{FeedIdentity("X:B",2*M):poison}))
                    self.assert_samples(result,expected_row)

    @unittest.skipUnless(os.getenv("TRADELAB_DISPERSION_REQUEST_PUBLIC_5M"),
                         "held checksummed public receipt not set")
    def test_independent_public_btc_eth_5m_confirmed_closes(self):
        rows=_receipt(os.environ["TRADELAB_DISPERSION_REQUEST_PUBLIC_5M"],
                      "1bca1fcd918f2b221d5d9f1123e1ec9008ab8bc547324cadb899fc5c71e9f5e9","5m")
        for symbol in rows:
            self.check_primary(symbol)
