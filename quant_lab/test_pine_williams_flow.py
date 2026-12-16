"""Williams flow variables use the admitted bar, not lexical call history."""
from fractions import Fraction
import os
import unittest

from pine_feed_context import FeedIdentity, RequestContext, RequestObservation
from pine_replay_checkpoint import capture, restore
from pine_runtime import Bar, PineRuntime
from test_pine_request_dispersion import _receipt

M = 60_000


def fixture(width):
    return tuple(Bar(i*width, (i+1)*width, o,h,l,c,v)
                 for i,(o,h,l,c,v) in enumerate((
                     (10,12,8,11,3), (15,17,15,17,8), (25,26,24,24,6),
                     (30,30,29,29,5), (27,29,26,29,5), (29,29,29,29,0),
                     (29,33,27,32,9), (32,33,30,30,3),
                 )))


def oracle(rows):
    out, running, prior = [], Fraction(0), None
    for r in rows:
        o,h,l,c,v = map(lambda f: Fraction(str(f)), (r.open,r.high,r.low,r.close,r.volume))
        if prior is not None:
            if c > prior:
                running += c - min(prior,l)
            elif c < prior:
                running -= max(prior,h) - c
        out.append((float(running), float((c-o)*v/(h-l)) if h != l else None))
        prior=c
    return out


def script(version, body):
    return f'//@version={version}\nindicator("Williams flow")\n'+body


def values(frame):
    return tuple(v for _,v in frame.plots)


class WilliamsFlowTests(unittest.TestCase):
    def assert_flows(self, got, expected):
        self.assertEqual(len(got),len(expected))
        for measured,want in zip(got,expected):
            if want is None:
                self.assertIsNone(measured)
            else:
                self.assertAlmostEqual(measured,want,places=12)

    def test_rolling_flow_has_confirmed_history_even_when_read_late(self):
        rows=fixture(M)
        expected=oracle(rows)
        for version in (5,6):
            with self.subTest(version=version):
                code=script(version, """
lag = ta.wvad[1]
plot(bar_index > 1 ? ta.wad : na)
plot(ta.wvad)
plot(lag)
""")
                p=PineRuntime(code)
                for i,row in enumerate(rows):
                    wad,wvad=expected[i]
                    self.assert_flows(values(p.step(row)), (wad if i>1 else None,wvad,
                                                           expected[i-1][1] if i else None))
                    self.assertEqual(p.types["lag"],"float")

    def test_rolling_wad_provisional_abandonment_and_durable_replay(self):
        rows=fixture(M)
        for version in (5,6):
            with self.subTest(version=version):
                code=script(version, "plot(ta.wad)\nplot(ta.wvad)")
                live=PineRuntime(code)
                replay=PineRuntime(code)
                fresh=PineRuntime(code)
                expected=oracle(rows)
                for i,row in enumerate(rows):
                    opening=Bar(row.time,row.time_close,row.open,row.high,row.low,row.open,0)
                    live.step(opening,mode="realtime",confirmed=False)
                    self.assert_flows(values(live.step(row,mode="realtime",confirmed=True)),expected[i])
                    replay.chart_meta["chart.right_visible_bar_time"] = row.time
                    tick=replay.step(row,mode="replay")
                    self.assert_flows(values(tick),expected[i])
                    if i==2:
                        document=capture(3,(("flow",replay),),(("flow",tick,None),))
                        restore(document,3,(("flow",fresh),),row)
                    elif i>2:
                        fresh.chart_meta["chart.right_visible_bar_time"] = row.time
                        self.assertEqual(fresh.step(row,mode="replay"),tick)

    def check_confirmed_peer(self, rows, width, frame):
        expected=oracle(rows)
        for version in (5,6):
            source=script(version,f"""
a = request.security("X:B","{frame}",(ta.wad + 0)[1],lookahead=barmerge.lookahead_on)
b = request.security("X:B","{frame}",(ta.wvad + 0)[1],lookahead=barmerge.lookahead_on)
plot(a)
plot(b)
""")
            p=PineRuntime(source,chart_symbol="X:A",chart_timeframe="1",feeds={("X:B",frame):rows})
            for i in range(4*width//M):
                t=rows[0].time+i*M
                row=Bar(t,t+M,10,10,10,10,999)
                active=(t+M)//width*width
                poisoned=Bar(active,active+width,900,999,1,999,800)
                tick=p.step(row,mode="realtime",confirmed=True,request_context=RequestContext("realtime"),
                            request_observation=RequestObservation(t+M,{FeedIdentity("X:B",width):poisoned}))
                observed=values(tick)
                right=expected[i*M//width-1] if i*M>=width else (None,None)
                for got,want in zip(observed,right):
                    if want is None:
                        self.assertIsNone(got)
                    else:
                        self.assertAlmostEqual(got,want,places=9)

    def test_confirmed_williams_remote_flows_exclude_developing_bar(self):
        self.check_confirmed_peer(fixture(2*M),2*M,"2")

    @unittest.skipUnless(os.getenv("TRADELAB_DISPERSION_REQUEST_PUBLIC_5M"),
                         "optional checksum-qualified Binance Spot receipt")
    def test_public_btc_eth_raw_bars(self):
        data = _receipt(os.environ["TRADELAB_DISPERSION_REQUEST_PUBLIC_5M"],
                        "1bca1fcd918f2b221d5d9f1123e1ec9008ab8bc547324cadb899fc5c71e9f5e9",
                        "5m")
        for version in (5,6):
            for symbol, rows in zip(("BTCUSDT","ETHUSDT"),data):
                with self.subTest(version=version,symbol=symbol):
                    p=PineRuntime(script(version,"plot(ta.wad)\nplot(ta.wvad)"),
                                  chart_symbol=f"BINANCE:{symbol}",chart_timeframe="5")
                    for row, expected in zip(rows,oracle(rows)):
                        for measured,want in zip(values(p.step(row)),expected):
                            if want is None:
                                self.assertIsNone(measured)
                            else:
                                self.assertAlmostEqual(measured,want,places=8)
