import unittest

from ict_forever_acceptance_stage12 import assert_parity
from pine_feed_context import FeedAvailability, FeedIdentity, RequestContext, RequestObservation
from pine_frontend import PineError
from pine_runtime import Bar, PineRuntime

BASE = '//@version=6\nindicator("request-context test")\n'
MIN = 60_000
PEER = FeedIdentity('EX:B', MIN)
FAST = FeedIdentity('EX:B', MIN)
MAIN = FeedIdentity('EX:A', MIN)


def bar(i, value, size=MIN):
    return Bar(i * size, (i + 1) * size, value, value, value, value, 1)


class FeedContextTests(unittest.TestCase):
    def test_replay_availability_is_not_a_symbol_blacklist(self):
        src = BASE + '''
pe = request.security("EX:B", "1", close)
own = request.security(syminfo.tickerid, "1", close)
pick = bar_index == 1 ? "EX:B" : "EX:A"
dynamicValue = request.security(pick, "1", close)
var seen = array.new<float>()
if not na(pe)
    array.push(seen, pe)
plot(pe, "peer")
plot(pe[1], "history")
plot(own, "self")
plot(dynamicValue, "dynamic")
plot(array.size(seen), "available")
'''
        feeds = {('EX:A','1'): [bar(i, 10+i) for i in range(3)],
                 ('EX:B','1'): [bar(i, 20+i) for i in range(3)]}
        route = RequestContext('replay','case-1','pane-B',
                 {PEER: (FeedAvailability(0, MIN, 'available'),
                         FeedAvailability(MIN, 2*MIN, 'unavailable'),
                         FeedAvailability(2*MIN, 3*MIN, 'available'))},
                 chart_ticker_id='qualified-A')
        e = PineRuntime(src, feeds=feeds, chart_symbol='EX:A', chart_timeframe='1')
        rows = [dict(e.step(bar(i,10+i), mode='replay', request_context=route).plots) for i in range(3)]
        self.assertEqual([[x[k] for x in rows] for k in ('peer','history','self','dynamic','available')],
                         [[20,None,22],[None,20,None],[10,11,12],[10,None,12],[1,1,2]])
        historical = PineRuntime(src, feeds=feeds, chart_symbol='EX:A', chart_timeframe='1')
        self.assertEqual([dict(historical.step(bar(i,10+i)).plots)['peer'] for i in range(3)], [20,21,22])

    def test_absent_lower_arrays_and_scope_validation(self):
        src = BASE + 'v = request.security_lower_tf("EX:B", "1", close)\nplot(array.size(v))'
        e = PineRuntime(src, feeds={('EX:B','1'): [bar(i,20+i) for i in range(4)]},
                        chart_symbol='EX:A', chart_timeframe='2', audit_requests=True)
        ctx = RequestContext('replay','a','p',{FAST:(FeedAvailability(0,2*MIN,'unavailable'),)})
        self.assertEqual(e.step(bar(0,10,2*MIN),mode='replay',request_context=ctx).plots,(('Plot',0),))
        self.assertEqual([x[2:] for x in e.last_unavailable_requests],[('EX:B','1','unavailable')])
        with self.assertRaisesRegex(PineError,'new Replay route'):
            e.step(bar(1,11,2*MIN),mode='replay',request_context=RequestContext('replay','a','other'))
        self.assertEqual(e.step(bar(1,11,2*MIN),mode='replay',request_context=ctx).plots,(('Plot',2),))
        self.assertEqual(e.last_unavailable_requests,())

    def test_missing_feed_flag_and_no_historical_leak(self):
        src=BASE+'plot(request.security("EX:MISSING", "1", close, ignore_invalid_symbol=true))'
        self.assertEqual(PineRuntime(src).step(bar(0,1)).plots,(('Plot',None),))
        bad=BASE+'plot(request.security("EX:B", "2", close, lookahead=barmerge.lookahead_on))'
        ctx=RequestContext('replay','a',availability={FeedIdentity('EX:B',2*MIN):(FeedAvailability(0,MIN,'unavailable'),)})
        with self.assertRaisesRegex(PineError,'future|lookahead'):
            PineRuntime(bad).step(bar(0,1),mode='replay',request_context=ctx)

    def test_live_observation_uses_explicit_preview_and_never_future_seals(self):
        src=BASE+'''plot(request.security("EX:B", "2", high), "active")
plot(request.security("EX:B", "2", close[1]), "previous")
plot(request.security("EX:B", "2", high, gaps=barmerge.gaps_on), "confirm")
'''
        context=RequestContext('realtime')
        peer=FeedIdentity('EX:B',2*MIN)
        e=PineRuntime(src, chart_symbol='EX:A', chart_timeframe='1',
                      feeds={('EX:B','2'):[bar(0,20,2*MIN),bar(1,999,2*MIN)]})
        c=bar(2,10)
        updates = [(2*MIN+100,{peer:bar(1,23,2*MIN)},False,{'active':23,'previous':20,'confirm':None}),
                   (3*MIN,{},True,{'active':20,'previous':None,'confirm':None})]
        for t,preview,done,expected in updates:
            self.assertEqual(dict(e.step(c,mode='realtime',confirmed=done,request_context=context,
                           request_observation=RequestObservation(t,preview)).plots),expected)
        self.assertEqual(dict(e.step(bar(3,10),mode='realtime',request_context=context,
                         request_observation=RequestObservation(4*MIN)).plots),
                         {'active':999,'previous':20,'confirm':999})

    def test_confirmed_htf_offset_matches_realtime_without_developing_bars(self):
        body = """plot(request.security("EX:B","2",close[1],lookahead=barmerge.lookahead_on),"carry")
plot(request.security("EX:B","2",close[1],gaps=barmerge.gaps_on,lookahead=barmerge.lookahead_on),"pulse")
plot(request.security("EX:B","2",time_close[2],lookahead=barmerge.lookahead_on),"older")
"""
        contiguous = [bar(i, v, 2*MIN) for i,v in enumerate((20,30,40,999))]
        sparse = [contiguous[i] for i in (0,2,3)]
        for version in (5,6):
            for data in (contiguous,sparse):
                with self.subTest(version=version,sparse=len(data)==3):
                    args=dict(chart_symbol='EX:A',chart_timeframe='1',feeds={('EX:B','2'):data})
                    source=f'//@version={version}\nindicator("confirmed HTF")\n{body}'
                    historical,live = PineRuntime(source,**args),PineRuntime(source,**args)
                    ctx=RequestContext('realtime')
                    expected=[historical.step(bar(i,10)).plots for i in range(6)]
                    actual=[live.step(bar(i,10),mode='realtime',request_context=ctx,
                                 request_observation=RequestObservation((i+1)*MIN)).plots
                            for i in range(6)]
                    self.assertEqual(actual,expected)
                    self.assertEqual(dict(actual[2]),{'carry':20,'pulse':20,'older':None})
                    self.assertEqual(dict(actual[4]),{'carry':20 if len(data)==3 else 30,
                        'pulse':None if len(data)==3 else 30,
                        'older':None if len(data)==3 else 2*MIN})
                    self.assertNotIn(999,[pair[1] for row in actual for pair in row])

    def test_archived_gate_rejects_swapped_events_and_missing_bars(self):
        expected={(i, i+1):() for i in range(576)}
        expected[(1,2)]=(('FVG',),)*17+(('LIQUIDITY_SWEEP',),)*140
        self.assertEqual(assert_parity(expected, expected.copy(), 4608)['matched_events'],157)
        broken=expected.copy()
        broken[(1,2)]=tuple(reversed(broken[(1,2)]))
        with self.assertRaisesRegex(ValueError,'ordered tuple'):
            assert_parity(expected,broken,4608)
        del broken[(0,1)]
        with self.assertRaisesRegex(ValueError,'grid'):
            assert_parity(expected,broken,4608)


if __name__ == '__main__':
    unittest.main()
