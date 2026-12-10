import json
import os
from pathlib import Path
import subprocess
import sys
import unittest

from runtime_probe.replay_worker import ReplayProtocol


SCRIPT = "//@version=6\nindicator('Causal session')\nplot(ta.ema(close, 2))"
SCRIPT2 = "//@version=6\nindicator('Second')\nplot(volume)"


def open_req(generation=0, symbol="X:A"):
    return {"version": 1, "command": "open", "generation": generation,
            "series": {"symbol": symbol, "timeframe": "1",
                       "rows": [[i*60000, (i+1)*60000, i+1, i+1, i+1, i+1, 10, True]
                                for i in range(40)]},
            "scripts": [{"key": key,"source": source,"inputs":{},"statement_budget":10000}
                        for key,source in (("a",SCRIPT),("b",SCRIPT2))],
            "stride": 8,"checkpoints": 4}


def req(command, generation=1, **kwargs):
    return {"version": 1,"command": command,"generation": generation, **kwargs}


class ReplayWorkerTests(unittest.TestCase):
    def test_actual_process_maintains_state_until_reset(self):
        q = Path(__file__).resolve().parents[1]
        with subprocess.Popen([sys.executable, "-m", "runtime_probe.replay_worker"],
              stdin=subprocess.PIPE, stdout=subprocess.PIPE, env={**os.environ, "PYTHONPATH": str(q)}) as pipe:
            def send(payload):
                pipe.stdin.write(json.dumps(payload).encode()+b"\n")
                pipe.stdin.flush()
                return json.loads(pipe.stdout.readline())
            self.assertEqual(send(open_req())["generation"], 1)
            self.assertEqual(send(req("seek", cursor=32))["frame"]["processed_bars"], 32)
            back = send(req("seek", cursor=25))
            self.assertEqual(back["frame"]["checkpoint_cursor"], 24)
            self.assertEqual(back["frame"]["processed_bars"], 1)
            self.assertEqual([row[0] for row in back["frame"]["scripts"]], ["a","b"])
            self.assertEqual(send(req("forward"))["frame"]["processed_bars"], 1)
            self.assertEqual(send(open_req(1, "X:B"))["cursor"], 0)
            self.assertFalse(send(req("forward", 1))["ok"])
            self.assertTrue(send(req("forward", 2))["ok"])
            self.assertEqual(send(req("close", 2))["generation"], 3)
            pipe.stdin.close()

    def test_failed_reopen_and_cancel_leave_published_state(self):
        p = ReplayProtocol()
        self.assertTrue(p.handle(open_req())["ok"])
        self.assertTrue(p.handle(req("seek",cursor=19))["ok"])
        invalid = open_req(1)
        invalid["series"]["rows"][0][-1] = False
        self.assertFalse(p.handle(invalid)["ok"])
        self.assertFalse(p.handle(req("forward"),cancelled=lambda: True)["ok"])
        self.assertEqual(p.handle(req("backward"))["cursor"], 18)

    def test_malformed_and_future_supplied_bars_rejected(self):
        p = ReplayProtocol()
        invalid = open_req()
        invalid["series"]["feeds"] = [{"symbol":"X:B","timeframe":"1","rows":[[2400000,2460000,1,1,1,1,1]]}]
        self.assertFalse(p.handle(invalid)["ok"])
        self.assertFalse(p.handle(req("open", 0))["ok"])
        self.assertFalse(p.handle({"version":True,"command":"close","generation":0})["ok"])

    def test_unpublishable_wire_projection_does_not_advance_server(self):
        from unittest.mock import patch
        p = ReplayProtocol()
        self.assertTrue(p.handle(open_req())["ok"])
        self.assertEqual(p.handle(req("seek", cursor=10))["cursor"], 10)
        with patch("runtime_probe.replay_worker.MAX_MESSAGE", 128):
            failed = p.handle(req("seek", cursor=27))
        self.assertFalse(failed["ok"])
        self.assertIn("wire limit", failed["error"]["message"])
        self.assertEqual(failed["cursor"], 10)
        self.assertEqual(p.handle(req("forward"))["cursor"], 11)

    def test_child_crash_then_reopen_rebuilds_same_causal_outputs(self):
        q = Path(__file__).resolve().parents[1]

        def worker():
            return subprocess.Popen([sys.executable, "-m", "runtime_probe.replay_worker"],
                stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                env={**os.environ, "PYTHONPATH": str(q)})

        def send(process, payload):
            process.stdin.write(json.dumps(payload).encode() + b"\n")
            process.stdin.flush()
            return json.loads(process.stdout.readline())

        def outputs(result):
            self.assertTrue(result["ok"])
            return (result["frame"]["scripts"], result["drawings"])

        with worker() as original:
            self.assertTrue(send(original, open_req())["ok"])
            expected = outputs(send(original, req("seek", cursor=31)))
            original.kill()
            self.assertNotEqual(original.wait(timeout=5), 0)

        # Recovery uses fresh execution from privately retained validated inputs,
        # not a disk/process memory restore and not an automatic supervisor.
        with worker() as replacement:
            self.assertTrue(send(replacement, open_req())["ok"])
            recovered = send(replacement, req("seek", cursor=31))
            self.assertEqual(recovered["frame"]["processed_bars"], 31)
            self.assertEqual(outputs(recovered), expected)
            self.assertEqual(send(replacement, req("forward"))["cursor"], 32)
            replacement.stdin.close()

    def test_only_host_configuration_enables_persistent_replay_across_worker_death(self):
        from tempfile import TemporaryDirectory
        p = ReplayProtocol()
        self.assertTrue(p.handle(open_req())["ok"])
        self.assertTrue(p.handle(req("seek", cursor=12))["ok"])
        self.assertFalse(p.handle(req("persist"))["ok"])
        bad = open_req(1)
        bad["checkpoint_directory"] = "wire cannot supply paths"
        self.assertFalse(p.handle(bad)["ok"])

        q = Path(__file__).resolve().parents[1]

        def send(process, payload):
            process.stdin.write(json.dumps(payload).encode() + b"\n")
            process.stdin.flush()
            return json.loads(process.stdout.readline())

        with TemporaryDirectory() as directory:
            def worker():
                return subprocess.Popen([sys.executable, "-m", "runtime_probe.replay_worker"],
                    stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                    env={**os.environ, "PYTHONPATH": str(q),
                         "TRADELAB_REPLAY_PRIVATE_CHECKPOINT_DIR": directory})

            with worker() as original:
                self.assertTrue(send(original, open_req())["ok"])
                frame = send(original, req("seek", cursor=32))
                persisted = send(original, req("persist"))
                self.assertGreater(persisted["checkpoint_bytes"], 0)
                original.kill()
                self.assertNotEqual(original.wait(timeout=5), 0)
            with worker() as resumed:
                self.assertTrue(send(resumed, open_req())["ok"])
                recovered = send(resumed, req("seek", cursor=32))
                self.assertEqual(recovered["frame"]["processed_bars"], 0)
                self.assertEqual(recovered["frame"]["checkpoint_cursor"], 32)
                self.assertEqual(recovered["frame"]["scripts"], frame["frame"]["scripts"])
                self.assertEqual(recovered["drawings"], frame["drawings"])
                self.assertEqual(send(resumed, req("forward"))["cursor"], 33)
                resumed.stdin.close()
