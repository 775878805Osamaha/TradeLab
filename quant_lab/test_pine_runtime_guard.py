"""Script-defined guards fail closed without publishing a rejected bar."""
import unittest

from pine_frontend import PineError, compile_pine
from pine_runtime import Bar, PineRuntime

M=60_000


def bar(i, price, minutes=1):
    t=i*minutes*M
    return Bar(t,t+minutes*M,15,100,1,price,1)


class PineRuntimeGuardTests(unittest.TestCase):
    def test_official_style_higher_timeframe_guard(self):
        for version in (5,6):
            with self.subTest(version=version):
                body=f"""//@version={version}
indicator("Guarded peer lookup")
if timeframe.in_seconds() >= timeframe.in_seconds("2")
    runtime.error(message="Choose a chart frame below 2 minutes")
value = request.security("X:B","2",close[1],lookahead=barmerge.lookahead_on)
plot(value)
"""
                ok=PineRuntime(body,chart_symbol="X:A",chart_timeframe="1",
                               feeds={("X:B","2"):[bar(0,21,2),bar(1,91,2)]})
                self.assertEqual([ok.step(bar(i,17)).plots[0][1] for i in range(4)],
                                 [None,None,21,21])
                bad=PineRuntime(body,chart_symbol="X:A",chart_timeframe="2")
                with self.assertRaisesRegex(PineError,r"4:\d+: runtime.error: Choose a chart frame below 2 minutes"):
                    bad.step(bar(0,17,2))
                self.assertEqual(bad.count,0)
                self.assertFalse(bad.remote_contexts)

    def test_rejected_confirmed_update_does_not_commit_broker_or_array(self):
        body="""
strategy("Transactional guard",process_orders_on_close=true)
var book = array.new_float()
book.push(close)
if bar_index == 1
    strategy.entry("L", strategy.long, qty=1)
if close > 40
    runtime.error("Rejected " + str.tostring(close))
plot(book.size())
"""
        for version in (5,6):
            for journal in (False,True):
                with self.subTest(version=version,journal=journal):
                    src=f"//@version={version}"+body
                    p=PineRuntime(src,object_mutation_journal=journal,audit_strategy=True)
                    clean=PineRuntime(src,object_mutation_journal=journal,audit_strategy=True)
                    p.step(bar(0,10))
                    clean.step(bar(0,10))
                    with self.assertRaisesRegex(PineError,"runtime.error: Rejected 90"):
                        p.step(bar(1,90))
                    self.assertEqual(p.count,1)
                    self.assertEqual(p.persistent["book"].values,(10.0,))
                    self.assertIsNone(p.pending)
                    self.assertEqual(p.step(bar(1,20)),
                                     clean.step(bar(1,20)))
                    self.assertEqual(p.last_strategy_receipt,clean.last_strategy_receipt)

    def test_provisional_failure_keeps_prior_confirmed_state(self):
        for version in (5,6):
            src=f"""//@version={version}
indicator("Provisional guard")
s = ta.cum(close)
if close > 40
    runtime.error("Provisional close outside the accepted scope")
plot(s)
"""
            p=PineRuntime(src)
            self.assertEqual(p.step(bar(0,10),mode="realtime").plots[0][1],10)
            with self.assertRaisesRegex(PineError,"Provisional close outside"):
                p.step(bar(1,90),mode="realtime",confirmed=False)
            self.assertIsNone(p.pending)
            self.assertEqual(p.step(bar(1,20),mode="realtime").plots[0][1],30)

    def test_failed_wire_request_has_position_but_no_partial_events(self):
        from runtime_probe.contract import execute
        src="""//@version=6
indicator("Guard wire result")
plot(close)
if close > 40
    runtime.error("Request stopped")
"""
        result=execute({
            "version":1,"script":src,"inputs":{},
            "context":{"symbol":"X:A","timeframe":"1","mode":"historical",
                       "statement_budget":10000},
            "updates":[[r.time,r.time_close,r.open,r.high,r.low,r.close,r.volume,True]
                       for r in (bar(0,10),bar(1,90),bar(2,20))],
            "response":"events",
        })
        self.assertFalse(result["ok"],result)
        error=result["error"]
        self.assertEqual((error["phase"],error["update_index"],error["line"],error["column"]),
                         ("execution",1,5,5))
        self.assertIn("Request stopped",error["message"])
        self.assertNotIn("events",result)
        self.assertNotIn("output_sha256",result)

    def test_invalid_arity_named_arg_and_value_context(self):
        for expression,pattern in (
            ('runtime.error()', 'unsupported arity'),
            ('runtime.error("x","y")', 'unsupported arity'),
            ('runtime.error(text="x")', 'message argument'),
            ('x=runtime.error("x")', 'standalone statement'),
            ('plot(runtime.error("x"))', 'standalone statement'),
        ):
            with self.subTest(expression=expression),self.assertRaisesRegex(PineError,pattern):
                compile_pine('//@version=6\nindicator("Invalid")\n'+expression)

    def test_no_nonstring_or_control_in_diagnostic(self):
        header='//@version=6\nindicator("Diagnostics")\n'
        with self.assertRaisesRegex(PineError,'requires a string'):
            PineRuntime(header + 'runtime.error(close)').step(bar(0,10))
        with self.assertRaises(PineError) as error:
            PineRuntime(header + 'runtime.error("bad\\nrow" + "' + 'x'*600 + '")').step(bar(0,10))
        self.assertRegex(str(error.exception),r'^3:\d+: runtime.error: bad row')
        self.assertNotIn('\n',str(error.exception))
        self.assertLessEqual(len(str(error.exception)),512)
