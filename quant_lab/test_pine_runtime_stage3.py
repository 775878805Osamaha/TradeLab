import unittest

from pine_frontend import PineError, compile_pine
from pine_runtime import Bar, PineRuntime
from pine_primitives import PineColor, call_string
from test_pine_runtime import bar, script


def fixed(n,width,price):
    return Bar(n*width,(n+1)*width,price,price+1,price-1,price,2)


class PrimitiveTests(unittest.TestCase):
    def test_hex_constant_named_color_and_transparency(self):
        self.assertEqual(PineColor.hex("#80800099"), PineColor(128,128,0,153))
        run=PineRuntime(script("""color chosen = input.color(#80800099, "Accent")
color also = color.new(color.olive, transp=40)
plot(chosen == also ? 1 : 0)
plot(color.r(color.rgb(red=54, green=58, blue=69)))
"""))
        self.assertEqual([n for _,n in run.step(bar()).plots],[1,54])
        for text in ("#12FF1","#000000XY","color.rgb(256,0,0)"):
            with self.subTest(text=text), self.assertRaises(PineError):
                PineRuntime(script(f"color a = {text}")).step(bar())

    def test_inputs_type_and_bounds_and_no_look_ahead(self):
        e=PineRuntime(script("""int n = input.int(defval=2,title="period",options=[2,4])
float f = input.float(0.5,"scale",minval=0,maxval=1,step=0.25)
bool b = input.bool(true)
string s = input.symbol("BINANCE:BTCUSDT")
string frame = input.timeframe("60")
string session = input.session("0900-1700:23456")
int since = input.time(1000)
plot(b and str.contains(s,"BTC") ? n*f : 0)
plot(timeframe.in_seconds(frame))
plot(str.length(session))
plot(since)
"""),inputs={"period":4,"scale":0.75})
        self.assertEqual([v for _,v in e.step(bar()).plots],[3,3600,15,1000])
        for code in ("input.int(close)","input.int(1,options=[2,3])","input.bool(1)","input.session('2560-1400')"):
            with self.subTest(code=code), self.assertRaises(PineError):
                PineRuntime(script("x = "+code)).step(bar())
        with self.assertRaisesRegex(PineError,"outside"):
            PineRuntime(script('n=input.int(2,"period",minval=1,maxval=3)'),inputs={"period":4}).step(bar())

    def test_strings_and_wrapped_expression(self):
        e=PineRuntime(script("""s = str.trim("  a|b  ")
parts = str.split(str.replace_all(s, "b", "4.2"), "|")
float n = str.tonumber(parts.get(1)) +
   0.8
log.info(str.format("{0}:{1,number,0.00}",parts.get(0),n))
log.info(str.tostring(n,"00.0"))
plot(str.length(s))
"""))
        tick=e.step(bar())
        self.assertEqual(tick.logs,("a:5.00","05.0"))
        self.assertEqual(tick.plots[0][1],3)
        self.assertIsNone(call_string("tonumber",("invalid",),{}))
        with self.assertRaises(ValueError):
            call_string("format",("{0,date}",1),{})

    def test_functions_tuple_methods_named_default_and_overload(self):
        e=PineRuntime(script("""select(int x) => x + 1
select(float x) => x + 0.5
pair(float x, int n = 2) => [x*n, n]
method doubled(array<float> a, int slot=0) => a.get(slot)*2
float outer = 10
a = array.from(3.0, 6.0)
[mult, skipped] = pair(n=3,x=a.doubled(slot=1))
[_, only] = [mult, select(1)]
plot(mult)
plot(only)
plot(select(1.5))
plot(outer)
"""))
        self.assertEqual([v for _,v in e.step(bar()).plots],[36,2,2,10])
        scoped=PineRuntime(script("f(float x) => x[1]\nplot(f(close))"))
        self.assertEqual(scoped.step(bar()).plots[0][1],None)
        self.assertEqual(scoped.step(bar(1,close=11)).plots[0][1],10)
    def test_multiline_user_scope_switch_expression_elseif_and_casts(self):
        e=PineRuntime(script("""n = 12
select(int x) =>
    int y = x+1
    if x < 0
        0
    else if x < 2
        y
    else
        switch x
            2 => y*2
            =>
                int local = y+1
                local
int value = switch
    n > 0 => select(2)
    => select(-1)
plot(value)
plot(select(3))
plot(select(1))
plot(bool(na) ? 0 : int(3.9))
"""))
        self.assertEqual([v for _,v in e.step(bar()).plots],[6,5,2,3])
        with self.assertRaises(PineError):
            compile_pine(script("n=1\nf() =>\n    n := 2\n    n\nplot(f())"))

    def test_per_callsite_local_var_and_varip_rollback(self):
        e=PineRuntime(script("""counter(int first) =>
    var int n=first
    varip int m=0
    n+=1
    m+=1
    [n,m]
[a,t]=counter(0)
[b,u]=counter(100)
plot(a)
plot(b)
plot(t)
plot(u)
"""))
        def values(x):
            return [v for _,v in x.plots]
        self.assertEqual(values(e.step(bar(),mode="realtime",confirmed=False)),[1,101,1,1])
        self.assertEqual(values(e.step(bar(volume=21),mode="realtime",confirmed=False)),[1,101,2,2])
        self.assertEqual(values(e.step(bar(volume=22),mode="realtime")),[1,101,3,3])
        self.assertEqual(values(e.step(bar(1))),[2,102,4,4])

    def test_comma_assignments_keep_sequential_values(self):
        e=PineRuntime(script("a=1, b=2\na := b, b := a+3\nplot(a)\nplot(b)"))
        self.assertEqual([v for _,v in e.step(bar()).plots],[2,5])

    def test_if_value_blocks_qualifiers_and_legacy_array(self):
        e=PineRuntime(script("""groupName="Setup"
simple int lv=input.int(2,group=groupName)
series float v=close
float[] a=array.new<float>(1,v)
float n = if lv==2
    float local=a.get(0)+lv
    local
else
    0
plot(n)
"""))
        self.assertEqual(e.step(bar()).plots[0][1],12)
        for source in ("simple float x=close","const float x=close","n = 1\ninput.int(close)"):
            with self.assertRaises(PineError):
                compile_pine(script(source))

    def test_postfix_field_and_continuous_function_history(self):
        e=PineRuntime(script("""type X
    float value
f(float x) => x*2
objects = array.new<X>(1,X.new(close))
plot(objects.get(0).value)
plot(f(close)[1])
plot((close-open)[1])
"""))
        self.assertEqual([v for _,v in e.step(bar(close=10)).plots],[10,None,None])
        self.assertEqual([v for _,v in e.step(bar(1,close=11)).plots],[11,20,0])
        scoped=PineRuntime(script("plot(true ? (close-open)[1] : 0)"))
        self.assertEqual(scoped.step(bar(close=11)).plots[0][1],None)
        self.assertEqual(scoped.step(bar(1)).plots[0][1],1)


class MTFTests(unittest.TestCase):
    def setUp(self):
        self.feeds={("BINANCE:ETHUSDT","60"):[fixed(i,3600000,100+10*i) for i in range(3)],
                    ("BINANCE:BTCUSDT","5"):[fixed(i,300000,400+i) for i in range(9)]}

    def test_htf_alignment_tuple_confirmed_and_gaps(self):
        e=PineRuntime(script("""[h, l] = request.security("BINANCE:ETHUSDT","60",[high,low],gaps=barmerge.gaps_on)
float safe = request.security("BINANCE:ETHUSDT","60",close[1],lookahead=barmerge.lookahead_on)
plot(h)
plot(l)
plot(safe)
plot(timeframe.change("60") ? 1 : 0)
"""), feeds=self.feeds,chart_symbol="BINANCE:BTCUSDT",chart_timeframe="5")
        out=[[v for _,v in e.step(fixed(i,300000,300)).plots] for i in range(13)]
        self.assertEqual(out[10],[None,None,None,0])
        self.assertEqual(out[11],[101,99,None,0])
        self.assertEqual(out[12],[None,None,100,1])

    def test_lower_tuple_returns_intrabar_arrays_and_closed_history(self):
        e=PineRuntime(script("""[cs,ts] = request.security_lower_tf(syminfo.tickerid,"5",[close,time])
plot(cs.get(-1))
plot(ts.size())
"""),feeds=self.feeds,chart_symbol="BINANCE:BTCUSDT",chart_timeframe="15")
        vals=[[v for _,v in e.step(fixed(i,900000,0)).plots] for i in range(2)]
        self.assertEqual(vals,[[402,3],[405,3]])

    def test_neither_future_leakage_nor_realtime_fabrication_by_default(self):
        code=script('float x=request.security("BINANCE:ETHUSDT","60",high,lookahead=barmerge.lookahead_on)\nplot(x)')
        with self.assertRaisesRegex(PineError,"future data"):
            PineRuntime(code,feeds=self.feeds).step(fixed(0,300000,200))
        e=PineRuntime(code,feeds=self.feeds,allow_future=True)
        with self.assertRaisesRegex(PineError,"realtime"):
            e.step(fixed(0,300000,200),mode="realtime",confirmed=False)
        self.assertEqual(e.step(fixed(0,300000,200)).plots[0][1],101)


class TabularAndDrawingTests(unittest.TestCase):
    def test_map_matrix_types_methods_and_rollback(self):
        e=PineRuntime(script("""var map<string,int> m = map.new<string,int>()
var matrix<int> q = matrix.new<int>(2,2,0)
m.put("key",nz(m.get("key"))+1)
matrix.set(q,0,1,q.get(0,1)+2)
plot(map.get(m,"key"))
plot(q.get(0,1))
"""))
        for i,new in enumerate((False,False,True)):
            self.assertEqual([v for _,v in e.step(bar(volume=20+i),mode="realtime",confirmed=new).plots],[1,2])
        self.assertEqual([v for _,v in e.step(bar(1)).plots],[2,4])

    def test_map_matrix_for_in(self):
        e=PineRuntime(script("""m=map.new<string,int>()
m.put("a",3)
m.put("bb",4)
mat=matrix.new<int>(2,2,5)
int total=0
for [k,v] in m
    total += str.length(k)*v
for [i,row] in mat
    total += row.get(0)*i
plot(total)
"""))
        self.assertEqual(e.step(bar()).plots[0][1],16)

    def test_drawing_tentative_id_rolls_back_and_color_stable(self):
        e=PineRuntime(script("""var line path=na
if close >= open
    path := line.new(bar_index,open,bar_index+1,close,color=#112233,xloc=xloc.bar_index)
    path.set_y2(close+1)
"""))
        e.step(bar(close=11),mode="realtime",confirmed=False)
        previous=e.drawings.visible()[0]
        e.step(bar(close=9,volume=21),mode="realtime",confirmed=False)
        self.assertEqual(e.drawings.visible(),[])
        e.step(bar(close=11,volume=22),mode="realtime",confirmed=True)
        committed=e.drawings.visible()[0]
        self.assertGreater(committed["id"],previous["id"])
        self.assertEqual((committed["color"],committed["y2"]),("#112233FF",12))
        self.assertEqual([m["action"] for m in e.drawings.events],["new","set"])

    def test_drawing_runtime_error_does_not_leave_a_new_object(self):
        e=PineRuntime(script("""line x=line.new(0,1,1,2)
plot(close<10 ? "fail" : 1)
"""))
        with self.assertRaises(PineError):
            e.step(bar(close=9))
        self.assertEqual(e.drawings.visible(),[])
        self.assertEqual(e.count,0)


if __name__=="__main__":
    unittest.main()
