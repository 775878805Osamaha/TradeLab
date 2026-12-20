"""Application-wire tests using a marked synthetic authenticated archive."""
from hashlib import sha256
from io import BytesIO
import json
from pathlib import Path
from tempfile import TemporaryDirectory
from threading import Event
from unittest import TestCase, mock
import subprocess
import sys
from time import monotonic, sleep

import desk_agent_bridge as bridge
from history_engine.backtest import BacktestCancelled
from history_engine.schema import SeriesKey
from history_engine.sealed import seal_rows
from test_intent_backtest import STRATEGY


def provision(folder, *, count=400):
    start = 1735689600000
    end = start + count * 60_000
    symbol = "BTCUSDT"
    archive = folder / "test.tlh"
    secret = bytes.fromhex("7f" * 32)
    series = SeriesKey("binance", symbol, 60_000)
    rows = []
    for i in range(count):
        opened = start + i * 60_000
        price = 100 + ((i % 40) if (i // 40) % 2 == 0 else 40 - i % 40)
        rows.append((opened, opened + 60_000, str(price), str(price + 2), str(price - 2),
                     str(price + 1), "1"))
    stamped = seal_rows(archive, secret=secret, series=series, rows=rows, source_receipt_sha256="a" * 64)
    config = folder / "provision.json"
    config.write_text(json.dumps({"path": str(archive), "secret": secret.hex(), "symbol": symbol,
        "timeframe_ms": 60_000, "archive_sha256": stamped.manifest_sha256, "closed_at_ms": end,
        "tick_size": "0.01", "data_classification": "synthetic_test"}))
    config.chmod(0o600)
    args = {"scope": {"provider": "binance", "venue": "spot", "symbol": symbol, "timeframe_ms": 60_000,
                      "start_ms": start, "end_ms": end}, "archive_sha256": stamped.manifest_sha256,
            "source": STRATEGY, "inputs": {}}
    return config, args


def wait(run, job):
    end = monotonic() + 25
    while monotonic() < end:
        snapshot = run.submit("read", {"intent": job})
        if snapshot["state"] not in ("running", "queued"):
            return snapshot
        sleep(.05)
    raise AssertionError("research worker deadline")


class DeskAgentBridgeTest(TestCase):
    def setUp(self):
        self.folder = Path(self.enterContext(TemporaryDirectory()))
        self.config, self.args = provision(self.folder)
        self.provider, self.kind = bridge._load_config(self.config)

    def test_saved_wire_journey_verifies_reopens_and_never_authorizes_execution(self):
        cmd = [sys.executable, "-B", "-E", "-s", "-m", "desk_agent_bridge",
               "--root", str(self.folder / "sqlite"), "--archive-config", str(self.config)]
        def run():
            return subprocess.Popen(cmd, stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                    stderr=subprocess.PIPE, cwd=Path(bridge.__file__).parent)
        def rpc(proc, id, op, args):
            proc.stdin.write(json.dumps({"id": id, "op": op, **args}).encode() + b"\n")
            proc.stdin.flush()
            response = json.loads(proc.stdout.readline())
            self.assertEqual(response["id"], id)
            self.assertNotIn("error", response)
            return response["result"]
        with run() as process:
            catalog = rpc(process, 1, "catalog", {})["archive"]
            self.assertEqual(catalog["rows"], 400)
            self.assertEqual(catalog["data_classification"], "synthetic_test")
            job = rpc(process, 2, "start", self.args)["intent"]
            end = monotonic() + 25
            while monotonic() < end:
                status = rpc(process, 3, "read", {"intent": job})
                if status["state"] not in ("running", "queued"):
                    break
                sleep(.05)
            self.assertEqual(status["state"], "complete")
            self.assertEqual(status["source_sha256"], sha256(STRATEGY.encode()).hexdigest())
            self.assertEqual(status["pine_report"]["status"], "BACKTESTED")
            self.assertEqual(len(status["journey"]["session"]["opinions"]), 10)
            self.assertEqual(status["analytics"]["engine_status"]["pine"], "executed")
            self.assertFalse(any(status[k] for k in bridge._AUTHORITY))
            self.assertEqual(rpc(process, 4, "start", self.args), status)
            process.stdin.close()
        with run() as process:
            self.assertEqual(rpc(process, 5, "read", {"intent": job}), status)
            self.assertEqual(len(rpc(process, 6, "list", {})["jobs"]), 1)
            process.stdin.close()

    def test_cash_poll_observes_state_before_a_concurrent_publication(self):
        with bridge.prepared(self.folder / "sqlite", self.provider, self.kind) as run:
            job = run.submit("start", self.args)["intent"]
            self.assertEqual(wait(run, job)["state"], "complete")
            run.worker.join(5)
            run._cash_state(job, "running")
            def during_read(*_):
                # Completion lands after the report read's absence snapshot.
                run._cash_state(job, "complete")
                return None
            with mock.patch("desk_cash_comparison.read", side_effect=during_read):
                self.assertEqual(run.submit("cash_read", {"intent": job})["state"], "running")
            with mock.patch("desk_cash_comparison.read", return_value=None):
                with self.assertRaisesRegex(bridge.BridgeError, "corrupt_state"):
                    run.submit("cash_read", {"intent": job})
            report = {"scope": "owner_local_development_comparison_only"}
            with mock.patch("desk_cash_comparison.read", return_value=report):
                result = run.submit("cash_read", {"intent": job})
                self.assertEqual(result["state"], "complete")
                self.assertEqual(result["cash_comparison"], report)

    def test_missing_mismatched_or_beyond_archive_never_starts_analytics(self):
        with bridge.prepared(self.folder / "sqlite", self.provider) as run:
            with self.assertRaisesRegex(bridge.BridgeError, "invalid_request"):
                run.submit("start", {**self.args, "path": str(self.config)})
            with self.assertRaisesRegex(bridge.BridgeError, "range_not_supported"):
                run.submit("start", {**self.args, "scope": {**self.args["scope"],
                    "end_ms": self.args["scope"]["start_ms"] + 60_000}})
            job = run.submit("start", {**self.args, "archive_sha256": "c" * 64})["intent"]
            status = wait(run, job)
            self.assertEqual((status["state"], status["error"]), ("blocked", "archive_not_admitted"))
            self.assertIsNone(status["journey"])

    def test_pause_resume_during_snapshot(self):
        with bridge.prepared(self.folder / "sqlite", self.provider) as run:
            entered, released = Event(), Event()
            original = bridge._encode_rows
            def wrapped(provider, args, stopped):
                entered.set()
                self.assertTrue(released.wait(5))
                return original(provider, args, stopped)
            with mock.patch.object(bridge, "_encode_rows", side_effect=wrapped):
                job = run.submit("start", self.args)["intent"]
                self.assertTrue(entered.wait(5))
                self.assertEqual(run.submit("read", {"intent": job})["stage"], "snapshot")
                modified = {**self.args, "source": STRATEGY + "\n// different research"}
                with self.assertRaisesRegex(bridge.BridgeError, "worker_busy"):
                    run.submit("start", modified)
                run.submit("pause", {"intent": job})
                released.set()
                self.assertEqual(wait(run, job)["state"], "paused")
                run.worker.join(5)
            run.submit("resume", {"intent": job})
            self.assertEqual(wait(run, job)["state"], "complete")
            run.worker.join(5)

    def test_resume_preserves_agent_artifacts_and_rejects_swapped_experiment(self):
        target = self.folder / "sqlite"
        with bridge.prepared(target, self.provider, self.kind) as run:
            with mock.patch.object(bridge.desk_agent_journey.desk_agent_ablation, "compare_development",
                                   side_effect=BacktestCancelled):
                job = run.submit("start", self.args)["intent"]
                paused = wait(run, job)
                run.worker.join(5)
            self.assertEqual((paused["stage"], paused["state"]), ("comparison", "paused"))
            self.assertEqual(len(paused["journey"]["session"]["opinions"]), 10)
        with bridge.prepared(target, self.provider, self.kind) as run:
            run.submit("resume", {"intent": job})
            complete = wait(run, job)
            run.worker.join(5)
            self.assertEqual(complete["state"], "complete")
            self.assertEqual(complete["journey"]["session"], paused["journey"]["session"])
            other = run.submit("start", {**self.args, "source": STRATEGY + "\n// scope 2"})["intent"]
            self.assertEqual(wait(run, other)["state"], "complete")
            run.worker.join(5)
            with run.lab.queue._transaction() as db:
                bad = db.execute("SELECT experiment,session FROM app_desk_jobs_v1 WHERE job=?", (other,)).fetchone()
                db.execute("UPDATE app_desk_jobs_v1 SET experiment=?,session=? WHERE job=?", (*bad, job))
            with self.assertRaisesRegex(bridge.BridgeError, "corrupt_state"):
                run.submit("read", {"intent": job})

    def test_wire_does_not_parse_oversized_suffix_or_duplicate_fields(self):
        with bridge.prepared(self.folder / "sqlite", self.provider) as run:
            outgoing = BytesIO()
            run.serve(BytesIO(b'{"id":1,"id":2,"op":"list"}\n' +
                              b"X" * bridge._MAX_LINE + b'{"id":2,"op":"list"}\n'), outgoing)
            self.assertEqual(json.loads(outgoing.getvalue())["error"], "invalid_or_corrupt_evidence")

    def test_unsafe_config_and_competing_hosts_are_rejected(self):
        self.config.chmod(0o644)
        with self.assertRaisesRegex(ValueError, "private"):
            bridge._load_config(self.config)
        with bridge.prepared(self.folder / "sqlite", self.provider):
            with self.assertRaises(BlockingIOError):
                with bridge.prepared(self.folder / "sqlite", self.provider):
                    self.fail("competing process acquired lock")
