import unittest
from pine_runtime import Bar,PineError,PineRuntime


class RequestReceiptTests(unittest.TestCase):
    def test_trace_marks_archived_active_remote_value_not_developing(self):
        chart=Bar(0,60_000,11,12,10,11,7)
        top=Bar(0,120_000,10,13,8,12,11)
        p=PineRuntime("""//@version=6
indicator("trace")
v = request.security("X:Y","2",close,lookahead=barmerge.lookahead_on)
plot(v)
""",chart_symbol="X:Y",chart_timeframe="1",feeds={("X:Y","2"):[top]},
              allow_future=True,audit_requests=True)
        self.assertEqual(p.step(chart).plots[0][1],12)
        [r]=p.last_request_receipts
        self.assertEqual(r.active_remote_window,(0,120000))
        self.assertTrue(r.active_final_value_is_not_developing)
        self.assertEqual(r.returned,12)
        self.assertIsNone(r.last_confirmed_raw)
        self.assertEqual(r.lookahead,"on")

    def test_disabled_trace_has_no_receipts(self):
        chart=Bar(0,60_000,10,11,9,10,1)
        p=PineRuntime("""//@version=6
indicator("trace")
plot(request.security("X:Y","1",close))
""",chart_timeframe="1",feeds={("X:Y","1"):[chart]})
        p.step(chart)
        self.assertEqual(p.last_request_receipts,())
