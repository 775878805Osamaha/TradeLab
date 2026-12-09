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
