"""Admit only proved lags of remote, already-computed chart-derived series."""
import os
import unittest

from pine_feed_context import FeedIdentity, RequestContext, RequestObservation
from pine_replay_checkpoint import capture, restore
from pine_runtime import Bar, PineError, PineRuntime
from test_pine_request_dispersion import _receipt
from test_pine_williams_flow import fixture, oracle

M=60_000


def values(frame):
    return tuple(value for _,value in frame.plots)


def script(version, body):
    return f'//@version={version}\nindicator("Confirmed chart-derived series")\n{body}'


class ConfirmedChartSeriesTests(unittest.TestCase):
    def run_pair(self, main, remote, chart_minutes, peer_minutes):
        width=peer_minutes*M
        feed={("X:B",str(peer_minutes)):remote}
        expected=oracle(remote)
        for version in (5,6):
            code=script(version,f"""
float w = request.security("X:B","{peer_minutes}",ta.wad[1],lookahead=barmerge.lookahead_on)
float mix = request.security("X:B","{peer_minutes}",ta.wad[1] + ta.wvad[2],lookahead=barmerge.lookahead_on)
float price = request.security("X:B","{peer_minutes}",hlc3[1],lookahead=barmerge.lookahead_on,gaps=barmerge.gaps_on)
float span = request.security("X:B","{peer_minutes}",ta.tr[1] + ohlc4[2],lookahead=barmerge.lookahead_on)
plot(w)
plot(mix)
plot(price)
plot(span)
""")
            options=dict(feeds=feed,chart_symbol="X:A",chart_timeframe=str(chart_minutes))
            live,hist,replay,resumed=(PineRuntime(code,**options) for _ in range(4))
            for i,row in enumerate(main):
                prior=(row.time//width*width-remote[0].time)//width-1
                want=(None,None,None,None)
                if prior>=0:
                    peer=remote[prior]
                    previous=remote[prior-1] if prior>0 else None
                    span=(max(peer.high-peer.low,abs(peer.high-previous.close),
                              abs(peer.low-previous.close)) +
                          (previous.open+previous.high+previous.low+previous.close)/4
                          if previous is not None else None)
                    want=(expected[prior][0],
                          expected[prior][0]+expected[prior-1][1]
                          if prior>0 and expected[prior-1][1] is not None else None,
                          (peer.high+peer.low+peer.close)/3 if row.time%width==0 else None,
                          span)
                clean=hist.step(row)
                for observed,answer in zip(values(clean),want):
                    if answer is None:
                        self.assertIsNone(observed)
                    else:
                        self.assertAlmostEqual(observed,answer,places=8)
                for settled,asof in ((False,row.time+1),(True,row.time_close)):
                    active=asof//width*width
                    poison=Bar(active,active+width,900,999,1,999,15000)
                    tick=live.step(row,mode="realtime",confirmed=settled,
                                   request_context=RequestContext("realtime"),
                                   request_observation=RequestObservation(asof,{FeedIdentity("X:B",width):poison}))
                    self.assertEqual(values(tick),values(clean))
                replay.chart_meta["chart.right_visible_bar_time"]=row.time
                tape=replay.step(row,mode="replay")
                self.assertEqual(values(tape),values(clean))
                if i==6:
                    document=capture(i+1,(("plot",replay),),(("plot",tape,None),))
                    restore(document,i+1,(("plot",resumed),),row)
                elif i>6:
                    resumed.chart_meta["chart.right_visible_bar_time"]=row.time
                    self.assertEqual(resumed.step(row,mode="replay"),tape)

    def test_confirmed_direct_and_mixed_lags_are_causal_and_durable(self):
        self.run_pair(fixture(M),fixture(2*M),1,2)

    @unittest.skipUnless(os.getenv("TRADELAB_DISPERSION_REQUEST_PUBLIC_5M")
                         and os.getenv("TRADELAB_DISPERSION_REQUEST_PUBLIC_15M"),
                         "optional checksum-qualified public receipts")
    def test_raw_public_btc_eth_exact_5m_15m(self):
        main,_=_receipt(os.environ["TRADELAB_DISPERSION_REQUEST_PUBLIC_5M"],
                        "1bca1fcd918f2b221d5d9f1123e1ec9008ab8bc547324cadb899fc5c71e9f5e9","5m")
        _,remote=_receipt(os.environ["TRADELAB_DISPERSION_REQUEST_PUBLIC_15M"],
                         "7eabe05e86b74f9e591c693d96d1adb634b59ba4295f52a01ef43ba0df7d880e","15m")
        self.run_pair(main,remote,5,15)

    def test_missing_feed_still_requires_every_leaf_confirmed(self):
        for version in (5,6):
            for expr in ("ta.wad", "ta.wad[1]+ta.wvad", "ta.wad[1]+close", "ta.wad[bar_index]"):
                with self.subTest(version=version,expr=expr):
                    text=script(version,f'''
float w=request.security("X:B","2",{expr},lookahead=barmerge.lookahead_on,ignore_invalid_symbol=true)
plot(w)
''')
                    for feeds in ({},{("X:B","2"):fixture(2*M)}):
                        p=PineRuntime(text,chart_symbol="X:A",chart_timeframe="1",feeds=feeds)
                        with self.assertRaisesRegex(PineError,"unoffset higher-timeframe"):
                            p.step(fixture(M)[0])

    def test_ignored_unavailable_safe_flow_retains_a_missing_float(self):
        for version in (5,6):
            code=script(version, """
w=request.security("X:B","2",ta.wad[1]+ta.wvad[2],lookahead=barmerge.lookahead_on,ignore_invalid_symbol=true)
plot(w)
""")
            p=PineRuntime(code,chart_symbol="X:A",chart_timeframe="1")
            self.assertEqual(values(p.step(fixture(M)[0])),(None,))
            self.assertEqual(p.types["w"],"float")
