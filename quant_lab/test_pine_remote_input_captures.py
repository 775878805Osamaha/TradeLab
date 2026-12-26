"""Public, independently authored v5/v6 capture and causal Replay witnesses."""
from tempfile import TemporaryDirectory
import unittest

from pine_frontend import PineError, compile_pine
from pine_replay_checkpoint_store import ReplayCheckpointStore
from pine_replay_session import ReplayScript
from pine_runtime import Bar, PineRuntime
from test_pine_replay_session import bar, create

MIN = 60_000
FEED = "X:B"
CHART = "X:A"

def fixture(version=6):
    return f'''//@version={version}
indicator("Threshold replay witness")
string groupName = "Display"
minMove = input.float(4.0, "Minimum", minval=0.0, maxval=10.0, group=groupName)
methodPick = input.string("Absolute", "Mode", options=["Absolute", "Signed"], group=groupName)
absolute = methodPick == "Absolute"
captured = float(minMove)
result = request.security("X:B", "2", (absolute ? math.abs(close[1] - open[1]) : close[1] - open[1]) >= minMove ? close[1] : -1.0, lookahead=barmerge.lookahead_on)
plot(result, "signal")
'''

def remote(values=(105,94,47000)):
    return [Bar(i*2*MIN,(i+1)*2*MIN,100,max(100,n),min(100,n),n,1)
            for i,n in enumerate(values)]

class RemoteInputCaptureTests(unittest.TestCase):
    def outputs(self, version, overrides=None, rem=None, count=6):
        m=PineRuntime(fixture(version), inputs=overrides, chart_symbol=CHART, chart_timeframe="1",
                      feeds={(FEED,"2"):remote() if rem is None else rem})
        return [dict(m.step(bar(i)).plots)["signal"] for i in range(count)]

    def test_v5_v6_preserves_input_defaults_overrides_and_requested_prices(self):
        for v in (5,6):
            self.assertEqual(self.outputs(v),[None,None,105,105,94,94])
            self.assertEqual(self.outputs(v,{"Mode":"Signed"}),[None,None,105,105,-1,-1])
            self.assertEqual(self.outputs(v,{"Minimum":5.5}),[None,None,-1,-1,94,94])
            # Location override keys belong to the original input call, not
            # the reference in the request.
            declaration=next(x for x in compile_pine(fixture(v)).statements if x.name=="minMove")
            key=f"{declaration.expr.token.line}:{declaration.expr.token.column}"
            self.assertEqual(self.outputs(v,{key:5.5,"Minimum":0.0}),[None,None,-1,-1,94,94])

    def test_causality_rejects_current_prices_and_non_scalar_captures(self):
        self.assertEqual(self.outputs(6,rem=remote((105,94,-99000))),self.outputs(6))
        unsafe=fixture(6).replace("close[1] - open[1]", "close - open[1]")
        rt=PineRuntime(unsafe,chart_symbol=CHART,chart_timeframe="1",feeds={(FEED,"2"):remote()})
        with self.assertRaisesRegex(PineError,"future data"):
            rt.step(bar(0))
        head='//@version=6\nindicator("Scopes")\n'
        for code in (
            'v=close\nplot(request.security("X:B","2",close+v))',
            'v=input.source(close)\nplot(request.security("X:B","2",close+v))',
            'var v=5\nplot(request.security("X:B","2",close+v))',
            'v=input.int(5)\nv:=6\nplot(request.security("X:B","2",close+v))',
            'v=input.int(5)\nf(int v)=>request.security("X:B","2",close+v)\nplot(f(7))',
            'plot(request.security("X:B","2",close+v))\nv=input.int(5)',
        ):
            with self.subTest(code=code),self.assertRaisesRegex(PineError,"unresolved identifier"):
                compile_pine(head+code)

    def test_checkpoint_restores_captured_inputs_without_replaying_prefix(self):
        bars=tuple(bar(i) for i in range(24))
        feeds={(FEED,"2"):remote(([105,94,107,90]*3))}
        scripts=(ReplayScript("capture",fixture(),{"feeds":feeds,"inputs":{"Minimum":5.5}}),)
        with TemporaryDirectory() as root, ReplayCheckpointStore(root) as store:
            a=create(bars,scripts,checkpoint_store=store)
            pinned=a.seek(12).scripts
            self.assertGreater(a.persist_checkpoint(),0)
            expected=a.seek(23).scripts
            b=create(bars,scripts,checkpoint_store=store)
            frame=b.seek(12)
            self.assertEqual(frame.processed_bars,0)
            self.assertEqual(frame.scripts,pinned)
            self.assertEqual(b.seek(23).scripts,expected)
