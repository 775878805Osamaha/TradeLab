"""Scoped fixed-feed nested request reference (local fixtures, not native capture)."""
import unittest

from pine_feed_context import RequestContext, RequestObservation
from pine_frontend import PineError,compile_pine
from pine_runtime import Bar,PineRuntime


MIN=60_000
B='EX:SECOND'
C='EX:THIRD'
A='EX:BASE'
HEAD='//@version=6\nindicator("nested fixture")\n'


def bar(index,price,minutes=1):
    return Bar(index*minutes*MIN,(index+1)*minutes*MIN,price,price,price,price,1)


def evaluate(source,feeds,candles,*,mode="historical"):
    runtime=PineRuntime(source,chart_symbol=A,chart_timeframe="1",feeds=feeds)
    return [dict(runtime.step(item,mode=mode).plots) for item in candles]


class FixedNestedRequestTests(unittest.TestCase):
    def test_empty_and_metadata_selectors_both_inherit_outer_scope_in_v5_and_v6(self):
        body='''
float x=request.security("EX:SECOND","2",request.security("","",close))
string y=request.security("EX:SECOND","2",request.security(syminfo.tickerid,timeframe.period,syminfo.tickerid+"_"+timeframe.period))
plot(x,"price")
plot(y=="EX:SECOND_2" ? 1 : 0,"identity")
'''
        inputs={(B,"2"):[bar(0,20,2),bar(1,40,2)],(A,"1"):[bar(i,900) for i in range(4)]}
        history=[bar(i,90) for i in range(4)]
        results=[{"price":None,"identity":0},{"price":20,"identity":1},
                 {"price":20,"identity":1},{"price":40,"identity":1}]
        for source in (HEAD,HEAD.replace("version=6","version=5").replace('fixture")','fixture",dynamic_requests=true)')):
            self.assertEqual(evaluate(source+body,inputs,history),results)

    def test_explicit_inner_symbol_and_higher_frame_never_use_future_closed_rows(self):
        source=HEAD+'''plot(request.security("EX:SECOND","2",
    request.security(symbol="EX:THIRD",timeframe="4",expression=close,
        gaps=barmerge.gaps_off,lookahead=barmerge.lookahead_off)), "value")'''
        inner=[bar(0,20,4),bar(1,75,4),bar(2,98765,4)]
        outer=[bar(i,10,2) for i in range(6)]
        history=[bar(i,90) for i in range(8)]
        full=evaluate(source,{(B,"2"):outer,(C,"4"):inner},history,mode="replay")
        self.assertEqual([r["value"] for r in full],[None,None,None,20,20,20,20,75])
        for chart_end in range(1,len(history)+1):
            only={(B,"2"):[b for b in outer if b.time_close<=chart_end*MIN] or [outer[0]],
                  (C,"4"):[b for b in inner if b.time_close<=chart_end*MIN] or [inner[0]]}
            # Fixed feed constructor requires a nonempty sequence; in the
            # initial unclosed prefix a deliberately poisoned sentinel must
            # not be selected before its close.
            if chart_end<2:
                only[B,"2"]=[bar(0,123456,2)]
            if chart_end<4:
                only[C,"4"]=[bar(0,234567,4)]
            self.assertEqual(evaluate(source,only,history[:chart_end],mode="replay"),full[:chart_end])

    def test_double_gaps_and_unavailable_explicit_symbol_fail_closed(self):
        source=HEAD+'''plot(request.security("EX:SECOND","2",
    request.security("EX:THIRD","2",close, gaps=barmerge.gaps_on),
    gaps=barmerge.gaps_on),"value")'''
        feeds={(B,"2"):[bar(i,1,2) for i in range(3)],
               (C,"2"):[bar(0,20,2),bar(2,37,2)]}
        rows=evaluate(source,feeds,[bar(i,50) for i in range(6)])
        self.assertEqual([r["value"] for r in rows],[None,20,None,None,None,37])
        with self.assertRaisesRegex(PineError,"requested feed unavailable"):
            evaluate(source,{(B,"2"):feeds[B,"2"]},[bar(0,50),bar(1,50)])
        source=source.replace("close, gaps=","close, ignore_invalid_symbol=true, gaps=")
        rows=evaluate(source,{(B,"2"):feeds[B,"2"]},[bar(i,50) for i in range(6)])
        self.assertEqual([r["value"] for r in rows],[None]*6)

    def test_dynamic_outer_switches_identity_without_reusing_prior_symbol_series(self):
        source=HEAD+'''string sel=bar_index%2==0 ? "EX:SECOND" : "EX:THIRD"
plot(request.security(sel,"1",request.security("","",close)),"value")'''
        grid=[bar(i,7) for i in range(4)]
        feeds={(B,"1"):[bar(i,100+i) for i in range(4)],
               (C,"1"):[bar(i,900+i) for i in range(4)]}
        self.assertEqual([r["value"] for r in evaluate(source,feeds,grid)],[100,901,102,903])

    def test_rejects_nested_lookahead_even_in_diagnostic_mode_and_other_unverified_forms(self):
        body='plot(request.security("EX:SECOND","2",request.security("","",close)))'
        for bad in (
            HEAD.replace("version=6","version=5")+body,
            HEAD.replace('fixture")','fixture",dynamic_requests=false)')+body,
            HEAD+body.replace('close)))','close,lookahead=barmerge.lookahead_on)))'),
            HEAD+body.replace('close)))','close),lookahead=barmerge.lookahead_on))'),
            HEAD+body.replace('close)))','ta.sma(close,2))))'),
            HEAD+body.replace('close)))','request.security("","",close))))'),
            HEAD+body.replace('request.security("","",close)','request.security_lower_tf("","",close)'),
            HEAD+body.replace('request.security("","",close)','[request.security("","",close),close]'),
            HEAD+'f()=>request.security("EX:SECOND","2",request.security("","",close))\nplot(f())',
        ):
            with self.subTest(bad=bad), self.assertRaises(PineError):
                compile_pine(bad)

    def test_rejects_live_external_route_and_transformed_legs_before_outputs(self):
        body='plot(request.security("EX:SECOND","2",request.security("","",close)))'
        bars=[bar(0,20,2)]
        inputs={(B,"2"):bars}
        engine=PineRuntime(HEAD+body,feeds=inputs,chart_symbol=A,chart_timeframe="1")
        with self.assertRaisesRegex(PineError,"closed fixed feeds"):
            engine.step(bar(0,90),mode="realtime",request_context=RequestContext("realtime"),
                        request_observation=RequestObservation(MIN))
        self.assertEqual(engine.count,0)
        with self.assertRaisesRegex(PineError,"closed fixed feeds"):
            engine.step(bar(0,90),mode="replay",request_context=RequestContext("replay","native","p1"))
        self.assertEqual(engine.count,0)
        source=HEAD+body.replace('"EX:SECOND"', 'ticker.heikinashi("EX:SECOND")',1)
        with self.assertRaisesRegex(PineError,"transformed"):
            evaluate(source,inputs,[bar(0,90)])
        observed=PineRuntime(HEAD+body,observed_feeds=inputs,chart_symbol=A,chart_timeframe="1")
        with self.assertRaisesRegex(PineError,"observed"):
            observed.step(bar(0,90))
