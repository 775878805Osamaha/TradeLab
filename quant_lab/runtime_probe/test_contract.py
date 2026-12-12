import copy
import json
import subprocess
import sys
import unittest

from .benchmark import environment, example
from .contract import encode, execute


class ContractTest(unittest.TestCase):
    def test_committed_history_and_determinism(self):
        req = example(4, "historical", "events")
        a, b = execute(req), execute(req)
        self.assertTrue(a["ok"])
        self.assertEqual(a["output_sha256"], b["output_sha256"])
        self.assertEqual(a["cursor"]["last_committed_open_ms"], 180000)
        self.assertEqual([event["tick"]["plots"][1][1] for event in a["events"]], [1, 2, 3, 4])

    def test_intrabar_and_replay(self):
        rt = execute(example(4, "realtime", "events"))
        replay = execute(example(4, "replay", "events"))
        self.assertTrue(rt["ok"], rt)
        self.assertTrue(replay["ok"], replay)
        self.assertEqual([event["tick"]["plots"][1][1] for event in rt["events"]], [1, 1, 2, 2, 3, 3, 4, 4])
        self.assertEqual([event for event in rt["events"] if event["tick"]["confirmed"]], replay["events"])

    def test_error_boundaries(self):
        request = example(2, "historical")
        invalid = {
            "version": 99, "script": "bad body",
            "updates": [[0, 60_000, 10, 9, 1, 9, 1, True]],
            "response": "not-a-mode", "inputs": {"Period": [1]},
        }
        for field, value in invalid.items():
            req = copy.deepcopy(request)
            req[field] = value
            self.assertFalse(execute(req)["ok"], field)
        req = example(3, "realtime")
        del req["updates"][1]
        self.assertEqual(execute(req)["error"]["phase"], "validation")
        req = example(1, "historical")
        req["script"] = '//@version=6\nindicator("x")\nplot(unknown)'
        self.assertEqual(execute(req)["error"]["phase"], "compile")

    def test_drawing_receipt_and_strategy(self):
        req = example(3, "historical", "events")
        req["inputs"] = {}
        req["script"] = ('//@version=6\nindicator("Drawing")\n'
                         'line.new(bar_index, close, bar_index + 1, close + 1)')
        out = execute(req)
        self.assertTrue(out["ok"], out)
        self.assertEqual(len(out["drawings"]["visible"]), 3)
        self.assertEqual(len(out["drawings"]["retained_trace"]), 3)
        req["script"] = ('//@version=6\nstrategy("Sim", process_orders_on_close=true)\n'
                         'if bar_index == 0\n    strategy.entry("L", strategy.long, qty=1)\n'
                         'if bar_index == 1\n    strategy.close("L")')
        out = execute(req)
        self.assertTrue(out["ok"], out)
        self.assertEqual(out["events"][1]["strategy"]["post_fill"]["closed_count"], 1)

    def test_explicit_multisymbol_higher_timeframe_wire_v2(self):
        req=example(4,"replay","events")
        req["script"]='//@version=6\nindicator("peer")\nplot(request.security("EX:B", "2", close))'
        req.update(version=2,feeds=[{"symbol":"EX:B","timeframe":"2",
                   "rows":[[0,120_000,10,11,9,11,3],[120_000,240_000,20,21,19,21,3]]}])
        result=execute(req)
        self.assertTrue(result["ok"],result)
        self.assertEqual(result["version"],2)
        self.assertEqual([e["tick"]["plots"][0][1] for e in result["events"]],[None,11,11,21])
        req["script"]=req["script"].replace('close))','close, lookahead=barmerge.lookahead_on))')
        result=execute(req)
        self.assertFalse(result["ok"])
        self.assertIn("future",result["error"]["message"])

    def test_supplemental_fails_closed_before_compilation(self):
        req=example(2,"replay","events")
        req.update(version=2,feeds=[{"symbol":"EX:B","timeframe":"2",
                   "rows":[[0,120_000,10,11,9,11,3]]}])
        for kind in ("future","duplicate","legacy","calendar","realtime","bad_ohlcv"):
            bad=copy.deepcopy(req)
            if kind=="future": bad["feeds"][0]["rows"][0][:2]=[120_000,240_000]
            if kind=="duplicate": bad["feeds"].append(copy.deepcopy(bad["feeds"][0]))
            if kind=="legacy": bad["version"]=1
            if kind=="calendar": bad["feeds"][0]["timeframe"]="D"
            if kind=="realtime": bad["context"]["mode"]="realtime"
            if kind=="bad_ohlcv": bad["feeds"][0]["rows"][0][4]=12
            self.assertEqual(execute(bad)["error"]["phase"],"validation",kind)

    def test_worker_frames_and_recovery(self):
        req = example(2, "historical")
        reply = subprocess.run([sys.executable, "-m", "runtime_probe.worker"], env=environment(),
                               capture_output=True, check=True, timeout=10,
                               input=b'{"version":1,"version":2}\n' + encode(req) + b"\n")
        bad, good = map(json.loads, reply.stdout.splitlines())
        self.assertEqual(bad["error"]["phase"], "decode")
        self.assertEqual(good["output_sha256"], execute(req)["output_sha256"])


if __name__ == "__main__":
    unittest.main()
