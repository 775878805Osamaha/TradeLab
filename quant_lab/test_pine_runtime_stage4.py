import unittest

from pine_frontend import PineError, compile_pine
from pine_runtime import PineRuntime
from test_pine_runtime import script, bar
from test_pine_runtime_stage3 import fixed


class Stage4Tests(unittest.TestCase):
    def test_alert_frequency_history_and_transaction(self):
        code=script('''alert("first "+str.tostring(bar_index),alert.freq_once_per_bar)
alert("blocked",alert.freq_once_per_bar)
alert("tick",alert.freq_all)
alert("close",alert.freq_once_per_bar_close)
alertcondition(close>open,title="Ready",message="internal only")
plot(close==9 ? "invalid" : 1)
''')
        a=PineRuntime(code)
        self.assertEqual(a.step(bar()).alerts,())
        rt=lambda price,vol,done=False:a.step(bar(1,close=price,volume=vol),mode="realtime",confirmed=done)
        with self.assertRaises(PineError):
            rt(9,20)
        self.assertEqual([e.message for e in rt(10,20).alerts],["first 1","tick"])
        self.assertEqual([e.message for e in rt(11,21).alerts],["tick","internal only"])
        self.assertEqual([e.message for e in rt(11,22,True).alerts],["tick","close","internal only"])
        with self.assertRaisesRegex(PineError,"top-level"):
            compile_pine(script('if true\n    alertcondition(true)'))
        with self.assertRaisesRegex(PineError,"literal"):
            compile_pine(script('alertcondition(true, str.tostring(close))'))

    def test_function_scope_shadows_global_without_mutating_caller(self):
        e=PineRuntime(script('''float x=100
callee(float y) =>
    float x=y+1
    [x,x[1]]
caller(float v) =>
    int x=7
    [a,b]=callee(v)
    [a,b,x]
[x1,p1,c1]=caller(close)
[x2,p2,c2]=caller(close+10)
plot(x)
plot(x1)
plot(p1)
plot(x2)
plot(p2)
plot(c1)
'''))
        self.assertEqual([v for _,v in e.step(bar()).plots],[100,11,None,21,None,7])
        self.assertEqual([v for _,v in e.step(bar(1,close=11)).plots],[100,12,11,22,21,7])

    def test_local_ta_and_alias_through_pure_then_request_context(self):
        source=script('''remote(float x) =>
    ta.sma(x,2)
[avg,hour]=request.security("X:Y","60",[remote(close),time])
plot(avg)
plot(hour)
''')
        a=PineRuntime(source,feeds={("X:Y","60"):[fixed(i,3600000,10+2*i) for i in range(3)]})
        out=[[v for _,v in a.step(fixed(i,300000,200)).plots] for i in range(25)]
        self.assertEqual(out[10],[None,None])
        self.assertEqual(out[11],[None,0])
        self.assertEqual(out[22],[None,0])
        self.assertEqual(out[23],[11,3600000])
        self.assertEqual(out[24],[11,3600000])

    def test_dynamic_extrema_and_macd(self):
        e=PineRuntime(script("""n=bar_index%2==0 ? 2 : 1
[macd,signal,hist]=ta.macd(close,2,3,2)
plot(ta.highest(close,n))
plot(macd)
plot(hist)
"""))
        outputs=[[v for _,v in e.step(bar(i,close=x)).plots] for i,x in enumerate((10,12,9,12))]
        self.assertEqual([x[0] for x in outputs],[None,12,12,12])
        self.assertEqual([x[1:] for x in outputs[:2]], [[None,None],[None,None]])
        # Mean seeds: fast=11 at i=1, slow=31/3 at i=2. Signal needs
        # two actual differences, so the first histogram is at i=3.
        self.assertAlmostEqual(outputs[2][1], -2/3)
        self.assertIsNone(outputs[2][2])
        self.assertAlmostEqual(outputs[3][1], 1/18)
        self.assertAlmostEqual(outputs[3][2], 13/36)

    def test_loop_callsite_commits_final_evaluation_without_advancing_bar(self):
        e=PineRuntime(script('''two(float v) =>
    ta.sma(v,2)
float x=na
for j=0 to 1
    x := two(close+j)
plot(x)
'''))
        self.assertIsNone(e.step(bar()).plots[0][1])
        self.assertEqual(e.step(bar(1,close=11)).plots[0][1],11.5)

    def test_headless_table_and_mutable_point_are_rolled_back(self):
        p=PineRuntime(script('''var chart.point p=chart.point.now(na)
var label badge=label.new(p,"X")
var table t=table.new(position.top_left,1,1)
p.index := bar_index
p.price := close
label.set_point(badge,p)
table.cell(t,0,0,str.tostring(close))
plot(label.get_y(badge))
'''))
        a=p.step(bar(close=11),mode="realtime",confirmed=False)
        b=p.step(bar(close=10,volume=21),mode="realtime",confirmed=True)
        self.assertEqual((a.plots[0][1],b.plots[0][1]),(11,10))
        self.assertEqual(p.tables.visible()[0]["cells"][0]["text"],"10")

    def test_calendars_not_guessed_and_explicit_utc_time(self):
        e=PineRuntime(script('''plot(time("60"))
plot(time_close("60"))
log.info(str.format_time(time, "dd MMM yyyy",syminfo.timezone))
'''),exchange_timezone="UTC")
        r=e.step(fixed(13,300000,100))
        self.assertEqual([n for _,n in r.plots],[3600000,7200000])
        self.assertEqual(r.logs,("01 Jan 1970",))
        with self.assertRaisesRegex(PineError,"calendar"):
            PineRuntime(script('plot(time("1W"))')).step(fixed(1,300000,100))

    def test_strategy_market_only_and_receipts(self):
        code='''//@version=6
strategy("Sandbox",process_orders_on_close=false,initial_capital=1000,default_qty_value=2,commission_type=strategy.commission.percent,commission_value=0.1,slippage=1)
if bar_index==0
    strategy.entry("L",strategy.long)
if bar_index==1
    strategy.close("L")
plot(strategy.position_size)
'''
        r=PineRuntime(code,symbol_mintick=.25)
        self.assertEqual(r.step(fixed(0,300000,100)).plots[0][1],0)
        self.assertEqual(r.step(fixed(1,300000,101)).plots[0][1],2)
        self.assertEqual(r.step(fixed(2,300000,102)).plots[0][1],0)
        self.assertEqual(len(r.broker.fills),2)
        with self.assertRaisesRegex(PineError,"slippage"):
            PineRuntime(code)
        with self.assertRaisesRegex(PineError,"outside strategy"):
            compile_pine(script('strategy.entry("X",strategy.long)'))

    def test_color_receipts_do_not_require_renderer(self):
        e=PineRuntime(script('''plotshape(close>open,title="Up",style=shape.triangleup)
plotchar(close==open,char="=")
bgcolor(color.red)
barcolor(color.lime)
'''))
        self.assertEqual([x[0] for x in e.step(bar()).visuals],["plotshape","plotchar","bgcolor","barcolor"])

    def test_recorded_na_is_false_without_permitting_literal_comparisons(self):
        e=PineRuntime(script("plot(close[1] != close ? 1 : 0)"))
        self.assertEqual(e.step(bar()).plots[0][1],0)
        with self.assertRaisesRegex(PineError,"na literal"):
            compile_pine(script("plot(close == na ? 1 : 0)"))

if __name__=="__main__":
    unittest.main()
