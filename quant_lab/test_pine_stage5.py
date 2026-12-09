"""Small local Pine execution fixtures; not native TradingView comparisons."""
from dataclasses import asdict
from decimal import Decimal
from pathlib import Path
import unittest

from pine_runtime import PineRuntime, PineError, Bar
from pine_strategy import PineBroker, PineBrokerError, StrategyConfig
from test_pine_runtime import script,bar


class RuntimeStage5(unittest.TestCase):
    def test_dmi_compiled_ordinary_and_series_helpers(self):
        p=PineRuntime(script('''[positive,negative,strength] = ta.dmi(2,2)
float count=math.sum(close>open ? 1.0 : 0.0,2)[1]
plot(ta.barssince(close>open))
plot(ta.valuewhen(close>open,close,0))
plot(count)
plot(positive)
plot(negative)
plot(strength)
'''))
        rows=[]
        for i,close in enumerate((10,11,10,11,10)):
            rows.append([x[1] for x in p.step(bar(i,close=close)).plots])
        self.assertEqual([r[:3] for r in rows],[[None,None,None],[0,11,None],[1,11,1.0],
                                                [0,11,1.0],[1,11,1.0]])
        self.assertEqual(rows[-1][3:],[0,0,0])

    def test_causal_lagged_compound_request_and_unchanged_gate(self):
        good=script('''float x=request.security("Q:TEST","60",close[1]-open[1],lookahead=barmerge.lookahead_on)
plot(x)
''')
        hours=[Bar(i*3600000,(i+1)*3600000,10,16,5,10+i,2) for i in range(3)]
        feed={("Q:TEST","60"):hours}
        a=PineRuntime(good,feeds=feed)
        short=PineRuntime(good,feeds={("Q:TEST","60"):hours[:2]})
        for i in range(24):
            c=Bar(i*300000,(i+1)*300000,10,10,10,10,1)
            x=a.step(c)
            self.assertEqual(x,short.step(c))
            self.assertEqual(x.plots[0][1],None if i<12 else 0)
        bad=script('float x=request.security("Q:TEST","60",close[1]-open,lookahead=barmerge.lookahead_on)\nplot(x)')
        with self.assertRaisesRegex(PineError,"future"):
            PineRuntime(bad,feeds=feed).step(Bar(0,300000,10,10,10,10,1))

    def test_plot_references_emit_headless_fill(self):
        e=PineRuntime(script('''a=plot(close)
b=plot(open)
fill(a,b,color=color.lime,title="zone")
'''))
        out=e.step(bar(close=11))
        self.assertEqual([v for _,v in out.plots],[11,10])
        kind,raw=out.visuals[-1]
        values=dict(raw)
        self.assertEqual(kind,"fill")
        self.assertNotEqual(values["plot1"],values["plot2"])

    def test_ast_optimizer_preserves_reference_sections(self):
        e=PineRuntime(script('''a = close[bar_index > 2 ? 2 : 0]
plot(a)
plot((close+2)*(close-1))
'''))
        for i,last in enumerate([10,11,12,9,10]):
            result=e.step(bar(i,close=last))
            self.assertEqual(result.plots[1][1],(last+2)*(last-1))
        self.assertEqual(result.plots[0][1],12)
        self.assertIn("2",e._numeric_literals)

    def test_exchange_session_uses_dst_without_utc_fallback(self):
        from datetime import datetime
        e=PineRuntime(script('plot(time(timeframe.period, "0900-1000"))'),
                      chart_timeframe="60",exchange_timezone="America/New_York")
        times=[int(datetime.fromisoformat(t).timestamp()*1000) for t in
               ("2026-03-06T13:00:00+00:00","2026-03-06T14:00:00+00:00",
                "2026-03-09T13:00:00+00:00","2026-03-09T14:00:00+00:00")]
        results=[e.step(Bar(t,t+3600000,10,11,9,10,1)).plots[0][1] for t in times]
        self.assertEqual(results,[None,times[1],times[2],None])

    def test_initial_missing_derivatives_keep_known_types(self):
        e=PineRuntime(script("""x = ta.sma(close,2)[1]
y = math.abs(x - close)
z = math.max(y,1.0)
plot(z)
"""))
        self.assertEqual([e.step(bar(i,close=v)).plots[0][1] for i,v in
                          enumerate((10,11,12))],[None,None,1.5])


class PaperBracket(unittest.TestCase):
    def test_entry_on_close_and_partial_gap_exit(self):
        b=PineBroker(StrategyConfig(process_orders_on_close=True,initial_capital=10000))
        b.on_bar_open(0,100)
        b.entry("buy","long",4)
        b.exit("bracket","buy",qty=2,stop=95,limit=108)
        b.on_bar_close(0,100)
        self.assertEqual(b.position_size,4)
        result=b.on_bar_open(1,110,high=112,low=97,close=100)
        self.assertEqual((result.action,result.price,result.quantity),("exit_limit",110,2))
        self.assertEqual(b.position_size,2)
        self.assertEqual(b.pending_orders,())
        self.assertEqual(b.netprofit,20)

    def test_tie_refuses_and_does_not_consume_order(self):
        b=PineBroker(StrategyConfig(process_orders_on_close=True,slippage_ticks=1))
        b.on_bar_open(0,100)
        b.entry("buy","long",2)
        b.exit("exit","buy",stop=95,limit=105)
        b.on_bar_close(0,100)
        with self.assertRaisesRegex(PineBrokerError,"equidistant"):
            b.on_bar_open(1,100,high=105,low=95,close=100)
        self.assertEqual(b.position_size,2)
        self.assertEqual(len(b.pending_orders),1)
        out=b.on_bar_open(1,101,high=106,low=94,close=100)
        self.assertEqual((out.action,out.price),("exit_limit",Decimal("105")))

    def test_stop_gap_uses_open_then_adverse_slippage(self):
        c=StrategyConfig(process_orders_on_close=True,tick_size=Decimal("0.25"),slippage_ticks=2)
        b=PineBroker(c);b.on_bar_open(0,100);b.entry("I","long");b.exit("B","I",stop=95,limit=110);b.on_bar_close(0,100)
        out=b.on_bar_open(1,90,high=95,low=85,close=93)
        self.assertEqual(out.price,Decimal("89.50"))
        self.assertEqual(out.phase,"open")

    def test_pine_strategy_exit_syntax_runs_closed_bars_only(self):
        p=PineRuntime('''//@version=6
strategy("bounded",pyramiding=0,process_orders_on_close=true)
if bar_index==0
    strategy.entry("L",strategy.long,qty=2)
    strategy.exit("x",from_entry="L",stop=90,limit=110)
plot(strategy.position_size)
''')
        self.assertEqual(p.step(Bar(0,60,100,105,95,100,1)).plots[0][1],0)
        self.assertEqual(p.step(Bar(60,120,108,110,105,109,1)).plots[0][1],0)
        self.assertEqual(p.broker.closed_trades[0].exit_price,110)

if __name__=="__main__":
    unittest.main()
