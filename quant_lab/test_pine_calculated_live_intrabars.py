"""Qualified observed and fixed intrabar test data; no provider access."""
import unittest

from pine_feed_context import FeedIdentity, RequestContext, RequestObservation
from pine_replay_checkpoint import capture, restore
from pine_replay_session import PineReplaySession, ReplayCancelled, ReplayScript
from pine_runtime import Bar, PineError, PineRuntime

MIN=60_000
PEER=FeedIdentity("X:B", MIN)
BODY='''
indicator("Closed intrabar calculation")
mean() =>
    ta.sma(close, 2)
[smooth, lag, raw] = request.security_lower_tf("X:B", "1", [mean(), (time + 1)[1], close])
plot(array.size(smooth))
plot(array.size(lag))
plot(array.size(raw))
plot(array.size(smooth) > 0 ? array.get(smooth, array.size(smooth) - 1) : na)
plot(array.size(lag) > 0 ? array.get(lag, array.size(lag) - 1) : na)
plot(array.size(raw) > 0 ? array.get(raw, array.size(raw) - 1) : na)
'''

def bar(start,end,price=1):
    return Bar(start,end,price,price,price,price,1)

def fixture(observed):
    shift=10*MIN if observed else 0
    provider=tuple(bar(shift+i*MIN,shift+i*MIN+(20_000 if observed and i in (1,4) else MIN),
                       10+20*i) for i in range(5 if observed else 6))
    chart=(bar(shift,shift+3*MIN),bar(shift+3*MIN,shift+3*MIN+(90_000 if observed else 3*MIN)))
    options={("observed_feeds" if observed else "feeds"):{("X:B","1"):provider},
             "observed_chart":observed}
    return chart,provider,options

def values(output):
    return tuple(value for _,value in output.plots)

def expected(provider,candle,asof):
    eligible=[i for i,row in enumerate(provider) if row.time>=candle.time and row.time_close<=asof]
    n=len(eligible)
    if not n:
        return 0,0,0,None,None,None
    end=eligible[-1]
    last=provider[end].close
    return (n,n,n,(last+provider[end-1].close)/2 if end else None,
            provider[end-1].time+1 if end else None,last)


class LiveClosedIntrabarTests(unittest.TestCase):
    def test_tuples_remain_aligned_and_only_sealed_provider_rows_execute(self):
        for version in (5,6):
            for observed in (False,True):
                chart,provider,options=fixture(observed)
                source=f"//@version={version}\n"+BODY
                live=PineRuntime(source,chart_symbol="X:A",chart_timeframe="3",**options)
                historical=PineRuntime(source,chart_symbol="X:A",chart_timeframe="3",**options)
                for candle in chart:
                    self.assertEqual(values(historical.step(candle)),expected(provider,candle,candle.time_close))
                    for asof in (candle.time,candle.time+70_000,candle.time+85_000,candle.time_close):
                        with self.subTest(version=version,observed=observed,asof=asof):
                            active={PEER:bar(row.time,row.time_close,999)
                                    for row in provider if row.time<=asof<row.time_close}
                            output=live.step(candle,mode="realtime",confirmed=asof==candle.time_close,
                                request_context=RequestContext("realtime"),
                                request_observation=RequestObservation(asof,active))
                            self.assertEqual(values(output),expected(provider,candle,asof))
                            self.assertEqual(len(live.remote_contexts),2)
                            for child,_ in live.remote_contexts.values():
                                self.assertEqual(child.count,sum(row.time_close<=asof for row in provider))

    def test_checkpoint_and_cancel_preserve_published_replay_state(self):
        for version in (5,6):
            for observed in (False,True):
                chart,provider,options=fixture(observed)
                source=f"//@version={version}\n"+BODY
                def make():
                    return PineRuntime(source,chart_symbol="X:A",chart_timeframe="3",**options)
                def advance(runtime,candle):
                    runtime.chart_meta["chart.right_visible_bar_time"]=candle.time
                    return runtime.step(candle,mode="replay")
                original=make()
                first=advance(original,chart[0])
                packed=capture(1,(("sealed",original),),(("sealed",first,None),))
                resumed=make()
                restore(packed,1,(("sealed",resumed),),chart[0])
                self.assertEqual(advance(resumed,chart[1]),advance(original,chart[1]))
                replay=PineReplaySession(chart,[ReplayScript("sealed",source,options)],
                                         symbol="X:A",timeframe="3")
                receipt=replay.seek(1).scripts
                checks=iter((False,False,True))
                with self.assertRaises(ReplayCancelled):
                    replay.seek(2,cancelled=lambda:next(checks))
                self.assertEqual(replay.cursor,1)
                self.assertEqual(replay.seek(1).scripts,receipt)
                self.assertEqual(values(replay.seek(2).scripts[0][1]),
                                 expected(provider,chart[1],chart[1].time_close))

    def test_fixed_chart_requires_aligned_edges(self):
        _,_,options=fixture(False)
        runtime=PineRuntime("//@version=6\n"+BODY,chart_symbol="X:A",chart_timeframe="3",**options)
        with self.assertRaisesRegex(PineError,"aligned fixed chart edges"):
            runtime.step(bar(1000,181000),mode="realtime",confirmed=False,
                         request_context=RequestContext("realtime"),
                         request_observation=RequestObservation(1000))
