import json
import os
from pathlib import Path
import subprocess
import sys
import unittest
from types import SimpleNamespace
from unittest.mock import Mock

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
    def test_authenticated_history_requires_an_isolated_worker(self):
        execute = Mock(return_value={"receipt": {}})
        provider = SimpleNamespace(execute=execute)
        used = ReplayProtocol(history_provider=provider)
        self.assertTrue(used.handle(open_req())["ok"])
        query = req("deep_backtest_run", scope={}, source=SCRIPT, inputs={})
        rejected = used.handle(query)
        self.assertFalse(rejected["ok"])
        self.assertNotIn("receipt", rejected)
        execute.assert_not_called()
        fresh = ReplayProtocol(history_provider=provider)
        self.assertEqual(fresh.handle(query | {"generation": 0}),
                         {"version": 1, "ok": True, "generation": 0,
                          "cursor": None, "length": None, "running": False,
                          "receipt": {}})
        execute.assert_called_once()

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

    def test_index_progress_is_counts_only_and_authorization_binds_inputs(self):
        from tempfile import TemporaryDirectory
        from pine_replay_checkpoint_store import ReplayCheckpointStore

        p = ReplayProtocol()
        self.assertTrue(p.handle(open_req())["ok"])
        route = p.session._provenance_digest(None)
        self.assertFalse(p.handle(req("prepare_index", targets=[8]))["ok"])
        with TemporaryDirectory() as directory, ReplayCheckpointStore(directory) as store:
            p = ReplayProtocol(checkpoint_store=store, index_authorization=(route, 24))
            self.assertTrue(p.handle(open_req())["ok"])
            self.assertTrue(p.handle(req("seek", cursor=4))["ok"])
            events = []
            good = p.handle(req("prepare_index", targets=[8, 16, 24]), progress=events.append)
            self.assertTrue(good["ok"], good)
            self.assertEqual((good["cursor"], good["indexed_targets"]), (4, 3))
            self.assertEqual(events, [
                {"version": 1, "event": "index_progress", "generation": 1, "completed": i, "total": 3}
                for i in (1, 2, 3)])
            self.assertFalse(p.handle(req("prepare_index", targets=[25]))["ok"])
            self.assertEqual(p.handle(req("seek", cursor=18))["frame"]["processed_bars"], 2)
            self.assertTrue(p.handle(open_req(1, "X:B"))["ok"])
            self.assertFalse(p.handle(req("prepare_index", 2, targets=[8]))["ok"])

    def test_index_cancellation_stops_at_independently_committed_anchor(self):
        from tempfile import TemporaryDirectory
        from pine_replay_checkpoint_store import ReplayCheckpointStore
        seed = ReplayProtocol()
        self.assertTrue(seed.handle(open_req())["ok"])
        route = seed.session._provenance_digest(None)
        with TemporaryDirectory() as directory, ReplayCheckpointStore(directory) as store:
            protocol = ReplayProtocol(checkpoint_store=store, index_authorization=(route, 24))
            self.assertTrue(protocol.handle(open_req())["ok"])
            events = []
            failed = protocol.handle(req("prepare_index", targets=[8, 16, 24]),
                                     progress=events.append, cancelled=lambda: bool(events))
            self.assertFalse(failed["ok"])
            self.assertEqual(failed["cursor"], 0)
            self.assertEqual(store.candidates(route, 24), (8,))
            self.assertEqual(protocol.handle(req("seek", cursor=8))["frame"]["processed_bars"], 0)

    def test_real_dart_child_transport_progress_and_reopen(self):
        from shutil import which
        from tempfile import TemporaryDirectory
        dart = os.getenv("TRADELAB_DART_TEST") or which("dart")
        if not dart:
            self.skipTest("Dart SDK not configured")
        q = Path(__file__).resolve().parents[1]
        wire = open_req()
        p = ReplayProtocol()
        self.assertTrue(p.handle(wire)["ok"])
        route = p.session._provenance_digest(None)
        for pack in ([], ["32"]):
            with self.subTest(pack=pack), TemporaryDirectory() as state, TemporaryDirectory() as tmp:
                manifest = Path(tmp) / "wire.json"
                manifest.write_text(json.dumps(wire))
                run = subprocess.run(
                    [dart, str(q / "runtime_probe/stage19_index_progress_smoke.dart"),
                     sys.executable, str(q), state, str(manifest), f"{route}:24", *pack],
                    capture_output=True, text=True, timeout=30)
                self.assertEqual(run.returncode, 0, run.stderr)
                self.assertEqual(json.loads(run.stdout),
                                 {"counts": [[1, 3], [2, 3], [3, 3]], "processed": 0, "restored": 24})
                suffix = "tlp" if pack else "tlc"
                packs = list(Path(state).glob(f"*.{suffix}"))
                self.assertEqual(len(packs), 1 if pack else 3)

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

    def test_binary_codec_is_host_only_and_survives_actual_worker_death(self):
        from tempfile import TemporaryDirectory
        from pine_replay_checkpoint_segments import _BINARY_RECORD_MAGIC

        q = Path(__file__).resolve().parents[1]

        def send(process, payload):
            process.stdin.write(json.dumps(payload).encode() + b"\n")
            process.stdin.flush()
            result = process.stdout.readline()
            self.assertTrue(result, "worker stopped before reporting result")
            return json.loads(result)

        def worker(directory, codec):
            return subprocess.Popen([sys.executable, "-m", "runtime_probe.replay_worker"],
                stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                env={**os.environ, "PYTHONPATH": str(q),
                     "TRADELAB_REPLAY_PRIVATE_CHECKPOINT_DIR": directory,
                     "TRADELAB_REPLAY_PRIVATE_PACK_SPAN": "40",
                     "TRADELAB_REPLAY_PRIVATE_PACK_CODEC": codec})

        with TemporaryDirectory() as directory:
            with worker(directory, "binary-v1") as original:
                self.assertTrue(send(original, open_req())["ok"])
                self.assertTrue(send(original, req("seek", cursor=16))["ok"])
                self.assertTrue(send(original, req("persist"))["ok"])
                reference = send(original, req("seek", cursor=32))
                self.assertTrue(send(original, req("persist"))["ok"])
                original.kill()
                self.assertLess(original.wait(timeout=5), 0)
            pack, = Path(directory).glob("*.tlp")
            self.assertIn(_BINARY_RECORD_MAGIC, pack.read_bytes())
            with worker(directory, "binary-v1") as resumed:
                self.assertTrue(send(resumed, open_req())["ok"])
                restored = send(resumed, req("seek", cursor=32))
                self.assertEqual(restored["frame"]["processed_bars"], 0)
                self.assertEqual(restored["frame"]["scripts"], reference["frame"]["scripts"])
                self.assertEqual(restored["drawings"], reference["drawings"])
                self.assertEqual(send(resumed, req("forward"))["cursor"], 33)
                resumed.stdin.close()
            with worker(directory, "json-v1") as mismatched:
                _, error = mismatched.communicate(timeout=5)
                self.assertEqual(mismatched.returncode, 2)
                self.assertNotIn(directory.encode(), error)

    def test_worker_rejoins_authenticated_index_after_killed_builder(self):
        from tempfile import TemporaryDirectory

        q = Path(__file__).resolve().parents[1]
        seed = ReplayProtocol()
        self.assertTrue(seed.handle(open_req())["ok"])
        route = seed.session._provenance_digest(None)
        args = [sys.executable, "-m", "runtime_probe.replay_worker"]
        with TemporaryDirectory() as d:
            env = {**os.environ, "PYTHONPATH": str(q),
                   "TRADELAB_REPLAY_PRIVATE_CHECKPOINT_DIR": d,
                   "TRADELAB_REPLAY_PRIVATE_PACK_SPAN": "40",
                   "TRADELAB_REPLAY_PRIVATE_PACK_CODEC": "binary-v1",
                   "TRADELAB_REPLAY_INDEX_AUTHORIZED_PREFIX": f"{route}:24"}

            def write(process, payload):
                process.stdin.write(json.dumps(payload).encode() + b"\n")
                process.stdin.flush()

            def read(process):
                return json.loads(process.stdout.readline())

            with subprocess.Popen(args, stdin=subprocess.PIPE, stdout=subprocess.PIPE, env=env) as f:
                write(f, open_req())
                self.assertTrue(read(f)["ok"])
                write(f, req("prepare_index", targets=[8, 16]))
                self.assertEqual(read(f)["completed"], 1)
                self.assertEqual(read(f)["completed"], 2)
                self.assertTrue(read(f)["ok"])
                f.kill()
                self.assertLess(f.wait(timeout=5), 0)
            path, = Path(d).glob("*.tlp")
            # First exact-resume should validate both anchors without touching
            # the pack inode. Old behavior tried to overwrite its live base.
            prior_inode = path.stat().st_ino
            with subprocess.Popen(args, stdin=subprocess.PIPE, stdout=subprocess.PIPE, env=env) as f:
                write(f, open_req())
                self.assertTrue(read(f)["ok"])
                write(f, req("prepare_index", targets=[8, 16]))
                self.assertEqual(read(f)["completed"], 1)
                self.assertEqual(read(f)["completed"], 2)
                response = read(f)
                self.assertTrue(response["ok"], response)
                self.assertEqual(response["indexed_targets"], 2)
                self.assertEqual(response["cursor"], 0)
                self.assertEqual(path.stat().st_ino, prior_inode)
                write(f, req("prepare_index", targets=[8, 16, 24]))
                for i in range(1,4):
                    self.assertEqual(read(f)["completed"], i)
                self.assertTrue(read(f)["ok"])
                write(f, req("seek", cursor=24))
                self.assertEqual(read(f)["frame"]["processed_bars"], 0)
                f.stdin.close()
