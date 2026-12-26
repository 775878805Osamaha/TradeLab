"""Local v5/v6 historical/causal checks for immutable request dependencies."""
import unittest

from pine_frontend import PineError,compile_pine
from pine_runtime import PineRuntime
from test_pine_dynamic_requests_stage19 import header
from test_pine_nested_requests_stage18 import A,B,C,bar,evaluate


class ImmutableRequestAliasTests(unittest.TestCase):
    def test_closed_nested_name_uses_remote_identity_not_chart_value(self):
        body = """
string base=request.security("","",syminfo.tickerid+"@"+timeframe.period)
string alias=base
string bId=request.security("EX:SECOND","2",alias)
string cId=request.security(symbol="EX:THIRD",timeframe="4",expression=base)
plot(base=="EX:BASE@1" ? 1 : 0,"base")
plot(bId=="EX:SECOND@2" ? 1 : 0,"second")
plot(cId=="EX:THIRD@4" ? 1 : 0,"third")
"""
        candles=[bar(i,5) for i in range(8)]
        b=[bar(i,9,2) for i in range(4)]
        c=[bar(i,11,4) for i in range(2)]
        want=[
            {"base":1,"second":i>=1,"third":i>=3}
            for i in range(8)
        ]
        for version in (5,6):
            for mode in ("historical","replay"):
                with self.subTest(version=version,mode=mode):
                    self.assertEqual(evaluate(header(version)+body,
                        {(A,"1"):candles,(B,"2"):b,(C,"4"):c},candles,mode=mode),want)

    def test_causal_nested_alias_of_alias_keeps_chart_and_remote_warmups_separate(self):
        source=header(6)+"""
float closing=request.security("","",close)
float second=request.security("EX:SECOND","2",closing)
float third=request.security("EX:THIRD","4",second)
select() => request.security("EX:FOURTH","8",third)
plot(closing,"base")
plot(second,"second")
plot(select(),"fourth")
"""
        candles=[bar(i,10+i) for i in range(15)]
        b=[bar(i,100+i*2,2) for i in range(8)]
        c=[bar(i,200+i*4,4) for i in range(4)]
        d=[bar(i,300+i*8,8) for i in range(2)]
        groups={(A,"1"):candles,(B,"2"):b,(C,"4"):c,("EX:FOURTH","8"):d}
        out=evaluate(source,groups,candles,mode="replay")
        want0=list(range(10,25))
        want1=[None]+[100+2*((i+1)//2-1) for i in range(1,15)]
        want2=[None]*7+[106]*8
        self.assertEqual([x["base"] for x in out],want0)
        self.assertEqual([x["second"] for x in out],want1)
        self.assertEqual([x["fourth"] for x in out],want2)
        for cursor in (1,2,6,8,11,14):
            finite={k:[r for r in values if r.time_close<=cursor*60000]
                          or [bar(0,333333,int(k[1]))] for k,values in groups.items()}
            self.assertEqual(evaluate(source,finite,candles[:cursor],mode="replay"),out[:cursor])

    def test_depth_lookahead_routed_variable_types_and_non_dynamics_are_rejected(self):
        for code, reason in (
            ('''a=request.security("","",close)
b=request.security("EX:SECOND","2",a)
c=request.security("EX:THIRD","4",b)
d=request.security("EX:FOURTH","8",c)
plot(request.security("EX:FIFTH","16",d))''', "four-leg"),
            ('''a=request.security("","",close,lookahead=barmerge.lookahead_on)
plot(request.security("EX:SECOND","2",a))''', "lookahead_off"),
            ('''s="EX:SECOND"
a=request.security(s,"2",close)
plot(request.security("EX:THIRD","4",a))''', "identity"),
            ('''a=request.security("","",close)
a:=2
plot(request.security("EX:THIRD","4",a))''', "unresolved identifier"),
            ('''a=request.security("","",close)
f(float a)=>request.security("EX:THIRD","4",a)
plot(f(2))''', "unshadowed dynamic context"),
            ('''a=request.security("","",close)
plot(request.security("EX:THIRD","4",a+1))''', "unresolved identifier"),
        ):
            with self.subTest(code=code), self.assertRaisesRegex(PineError,reason):
                compile_pine(header(6)+code)

        for version in (5,6):
            with self.assertRaisesRegex(PineError,"unshadowed dynamic context"):
                compile_pine(f'//@version={version}\nindicator("x",dynamic_requests=false)\n'
                             'a=request.security("","",close)\n'
                             'plot(request.security("EX:SECOND","2",a))')

    def test_failed_nested_expression_never_commits_chart_output(self):
        engine=PineRuntime(header(6)+"""
x=request.security("","",close)
plot(request.security("EX:SECOND","2",x))
""",chart_symbol=A,chart_timeframe="1",feeds={(A,"1"):[bar(0,4)]})
        with self.assertRaisesRegex(PineError,"no fallback"):
            engine.step(bar(0,4))
        self.assertEqual(engine.count,0)
