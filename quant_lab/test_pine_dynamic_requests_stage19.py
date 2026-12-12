"""Local historical and causal fixtures; synthetic values are not Pine Logs."""
import unittest

from pine_feed_context import RequestContext, RequestObservation
from pine_frontend import PineError, compile_pine
from pine_runtime import PineRuntime
from test_pine_nested_requests_stage18 import A, B, C, HEAD, bar, evaluate


def header(version):
    if version == 5:
        return '//@version=5\nindicator("dynamic fixture",dynamic_requests=true)\n'
    return HEAD


class DynamicRequestProfileTests(unittest.TestCase):
    def test_block_function_changes_both_identity_components_and_resumes_contexts(self):
        body = """
fetch(string sym,string frame) =>
    r=request.security(sym,frame,close[1] + bar_index)
    r
string symbol=bar_index%4<2 ? "EX:SECOND" : "EX:THIRD"
string frame=bar_index%2==0 ? "1" : "2"
plot(fetch(symbol,frame),"switched")
plot(fetch("EX:SECOND","2"),"fixed")
"""
        feeds={(B,"1"):[bar(i,100+i*10) for i in range(8)],
               (B,"2"):[bar(i,200+i*10,2) for i in range(4)],
               (C,"1"):[bar(i,900+i*10) for i in range(8)],
               (C,"2"):[bar(i,990+i*10,2) for i in range(4)]}
        candles=[bar(i,7) for i in range(8)]
        expected=[None,None,912,991,134,212,956,1013]
        fixed=[None,None,None,201,201,212,212,223]
        for version in (5,6):
            for mode in ("historical","replay"):
                with self.subTest(version=version,mode=mode):
                    out=evaluate(header(version)+body,feeds,candles,mode=mode)
                    self.assertEqual([x["switched"] for x in out],expected)
                    self.assertEqual([x["fixed"] for x in out],fixed)

    def test_four_leg_chain_evaluates_in_order_on_distinct_causal_cursors(self):
        d="EX:FOURTH"
        body = """
fetch(string sym,string tf) =>
    request.security(sym,tf,
        request.security("EX:THIRD","4",
            request.security("EX:FOURTH","8",
                request.security(syminfo.tickerid,timeframe.period,high + bar_index))))
plot(fetch("EX:SECOND","2"),"deep")
"""
        candles=[bar(i,5) for i in range(23)]
        feeds={(B,"2"):[bar(i,100+i,2) for i in range(12)],
               (C,"4"):[bar(i,900+i,4) for i in range(6)],
               (d,"8"):[bar(0,20,8),bar(1,75,8),bar(2,999999,8)]}
        for version in (5,6):
            with self.subTest(version=version):
                full=evaluate(header(version)+body,feeds,candles,mode="replay")
                self.assertEqual([x["deep"] for x in full],[None]*7+[20]*8+[76]*8)
                for cursor in (1,7,8,10,15,16,23):
                    # Never accept the poisoned start rows until they are sealed.
                    prefix={k:[v for v in items if v.time_close<=cursor*60000]
                                  or [bar(0,777777,int(k[1]))] for k,items in feeds.items()}
                    self.assertEqual(full[:cursor],
                        evaluate(header(version)+body,prefix,candles[:cursor],mode="replay"))

    def test_loop_local_function_uses_readonly_chart_params_for_route_only(self):
        body = """
fetch(string sym,string frame) => request.security(sym,frame,close)
float acc=0
for i=0 to 1
    string sym=i==0 ? "EX:SECOND" : "EX:THIRD"
    acc+=fetch(sym,"1")
plot(acc)
"""
        out=evaluate(HEAD+body,{(B,"1"):[bar(0,10)],(C,"1"):[bar(0,12)]},[bar(0,7)])
        self.assertEqual(out,[{"Plot":22}])

    def test_five_legs_indirect_nested_and_captured_parameters_reject(self):
        deep='close'
        for _ in range(5):
            deep=f'request.security("EX:SECOND","2",{deep})'
        for body, diagnostic in (
            (f'plot({deep})','four-leg'),
            ('fetch(string s)=>request.security(s,"1",close)\nplot(request.security("EX:SECOND","2",fetch("EX:THIRD")))',
             'direct nested'),
            ('fetch(string s)=>request.security(s,"1",close)\nrelay()=>fetch("EX:THIRD")\nplot(request.security("EX:SECOND","2",relay()))',
             'direct nested'),
            ('fetch(string s,float p)=>request.security(s,"1",close * p)\nplot(fetch("EX:THIRD",2))',
             'unresolved identifier: p'),
        ):
            with self.subTest(body=body), self.assertRaisesRegex(PineError,diagnostic):
                compile_pine(HEAD+body)
        for version in (5,6):
            with self.assertRaisesRegex(PineError,"non-dynamic function-local"):
                compile_pine(f'//@version={version}\nindicator("x",dynamic_requests=false)\n'
                             'fetch(string s)=>request.security(s,"1",close)\nplot(fetch("EX:THIRD"))')

    def test_local_realtime_and_non_string_routes_fail_closed(self):
        body='fetch(string s)=>request.security(s,"1",close)\nplot(fetch("EX:SECOND"))'
        engine=PineRuntime(HEAD+body,feeds={(B,"1"):[bar(0,20),bar(1,4)]},
                           chart_symbol=A,chart_timeframe="1")
        engine.step(bar(0,5))
        with self.assertRaisesRegex(PineError,"chart-level closed"):
            engine.step(bar(1,5),mode="realtime",request_context=RequestContext("realtime"),
                        request_observation=RequestObservation(120000))
        self.assertEqual(engine.count,1)
        for sym,tf in (('false','"1"'),('"EX:SECOND"','0'),('na','"1"')):
            with self.subTest(sym=sym,tf=tf), self.assertRaisesRegex(PineError,"must be strings"):
                evaluate(HEAD+f'plot(request.security({sym},{tf},close))',
                         {(A,"1"):[bar(0,1)],(B,"1"):[bar(0,20)]},[bar(0,7)])
