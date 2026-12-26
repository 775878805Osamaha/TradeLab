"""Real local process, zero private/network inputs."""
import json
import os
from pathlib import Path
from math import ceil
from queue import Queue
from random import Random
from subprocess import PIPE, Popen, TimeoutExpired
import sys
from tempfile import TemporaryDirectory
from threading import Thread
from time import perf_counter_ns
import unittest

_CWD = Path(__file__).resolve().parent.parent


class Child:
    def __init__(self, home):
        self.process = Popen([sys.executable, "-B", "-E", "-s", "-m",
                             "replay_lab.full_context_ipc", "--state-dir", str(home)],
                            cwd=_CWD, stdin=PIPE, stdout=PIPE, stderr=PIPE)
        self.lines = Queue()
        self.reader = Thread(target=self._read, daemon=True)
        self.reader.start()
        self.seq = 0

    def _read(self):
        for line in self.process.stdout:
            self.lines.put(line)
        self.lines.put(None)

    def recv(self):
        line = self.lines.get(timeout=90)
        if line is None:
            raise AssertionError("unexpected IPC EOF")
        return json.loads(line)

    def write(self, wire):
        self.process.stdin.write(wire)
        self.process.stdin.flush()

    def send(self, op, **fields):
        self.seq += 1
        self.write(json.dumps({"id": self.seq, "op": op, **fields}).encode() + b"\n")
        return self.seq

    def call(self, op, **fields):
        request = self.send(op, **fields)
        while True:
            message = self.recv()
            if message["id"] != request:
                raise AssertionError("wrong operation")
            if "event" not in message:
                return message

    def stop(self):
        self.process.stdin.close()
        try:
            self.process.wait(timeout=5)
        except TimeoutExpired:
            self.process.kill()
            self.process.wait(timeout=5)
        self.reader.join(timeout=5)
        self.process.stdout.close()
        self.process.stderr.close()


class ProgressCadenceTests(unittest.TestCase):
    def test_dense_build_sends_first_stride_and_final_only(self):
        from .full_context_ipc import _ProgressCadence
        witness = _ProgressCadence(lambda: 1.0)
        counts = [saved for saved in range(1, 639)
                  if witness.due({"saved": saved, "requested": 638})]
        self.assertEqual(len(counts), 41)
        self.assertEqual((counts[0], counts[-1]), (1, 638))
        self.assertFalse(witness.due({"saved": 638, "requested": 638}))

    def test_sparse_build_refreshes_by_time_and_resume_is_independent(self):
        from .full_context_ipc import _ProgressCadence
        now = [0.0]
        first = _ProgressCadence(lambda: now[0])
        self.assertTrue(first.due({"saved": 123, "requested": 638}))
        self.assertFalse(first.due({"saved": 124, "requested": 638}))
        now[0] = .151
        self.assertTrue(first.due({"saved": 125, "requested": 638}))
        self.assertFalse(first.due({"saved": 124, "requested": 638}))
        resumed = _ProgressCadence(lambda: now[0])
        self.assertTrue(resumed.due({"saved": 126, "requested": 638}))


class FullContextIpcTests(unittest.TestCase):
    def setUp(self):
        self.home = Path(self.enterContext(TemporaryDirectory())).resolve()

    def child(self):
        child = Child(self.home)
        self.addCleanup(child.stop)
        return child

    def okay(self, message):
        self.assertTrue(message["ok"], message)
        return message["result"]

    def opened(self, child):
        reply = self.okay(child.call("open"))
        self.assertEqual(set(reply), {"session", "rows", "anchors", "bookmark"})
        self.assertEqual((reply["rows"], reply["anchors"]), (11481, 638))
        return reply["session"]

    def frame(self, frame, cursor):
        self.assertEqual(set(frame), {"cursor", "rows", "synthetic_plot",
                                      "restore_tier", "rejected_anchors"})
        self.assertEqual(frame["cursor"], cursor)
        self.assertEqual(frame["rows"],
            [[i * 60000, 100 + i % 29, 101 + i % 29, 99 + i % 29, 100 + i % 29, 1.0]
             for i in range(max(0, cursor - 128), cursor)])
        self.assertEqual(frame["synthetic_plot"],
                         500 + 2 * ((cursor - 1) % 29) if cursor else None)

    def test_prepared_scope_holds_lock_before_run_and_releases_on_abort(self):
        from .full_context_android import prepare_fixed
        incoming, write = os.pipe()
        read, outgoing = os.pipe()
        try:
            with prepare_fixed(str(self.home), incoming, outgoing) as run:
                self.assertTrue(callable(run))
                contender = self.child()
                self.assertEqual(contender.process.wait(timeout=10), 2)
            # A rejected Binder ACK does not run the prepared entry. A new
            # owner can take the released lease without replacing the key.
            self.opened(self.child())
        finally:
            for fd in (incoming, write, read, outgoing):
                os.close(fd)

    def test_wire_and_stale_lease(self):
        child = self.child()
        child.write(b'{"id":1,"op":"open","id":2}\n')
        self.assertEqual(child.recv()["error"], "invalid_request")
        self.assertEqual(child.call("open", path="ignored")["error"], "invalid_request")
        old = self.opened(child)
        self.assertEqual(child.call("open")["error"], "session_active")
        for cursor in (-1, True, 11482):
            self.assertEqual(child.call("seek", session=old, cursor=cursor)["error"],
                             "invalid_request")
        for cursor in (0, 132, 13):
            self.frame(self.okay(child.call("seek", session=old, cursor=cursor)), cursor)
        self.okay(child.call("close", session=old))
        self.assertNotEqual(self.opened(child), old)
        self.assertEqual(child.call("seek", session=old, cursor=18)["error"], "stale_session")
        child.write(b" " * 1024 + b"\n")
        self.assertEqual(child.recv()["error"], "invalid_request")
        self.assertEqual(child.process.wait(timeout=5), 0)

    def test_cancel_lock_restart(self):
        child = self.child()
        token = self.opened(child)
        contender = self.child()
        self.assertEqual(contender.process.wait(timeout=10), 2)
        self.assertEqual(contender.process.stderr.read(), b"synthetic replay worker stopped\n")
        job = child.send("prepare", session=token)
        self.assertEqual(child.recv(), {"id": job, "event": "progress", "saved": 1,
                                       "requested": 638})
        conflict = child.send("seek", session=token, cursor=19)
        cancel = child.send("cancel", session=token, target=job)
        outcomes = {}
        while len(outcomes) < 3:
            msg = child.recv()
            if "event" not in msg:
                outcomes[msg["id"]] = msg
        self.assertEqual(outcomes[conflict]["error"], "busy")
        self.assertEqual(outcomes[job]["error"], "cancelled")
        self.assertEqual(self.okay(outcomes[cancel]), {"target": job})
        audit = self.okay(child.call("audit", session=token))
        self.assertGreaterEqual(audit["checked"], 1)
        self.assertEqual(audit["rejected"], 0)
        self.assertFalse(audit["complete"])
        child.process.kill()
        child.process.wait(timeout=5)
        restarted = self.child()
        fresh = self.opened(restarted)
        self.assertNotEqual(token, fresh)
        self.assertEqual(restarted.call("audit", session=token)["error"], "stale_session")
        self.assertEqual(self.okay(restarted.call("audit", session=fresh)), audit)
        recovered = self.okay(restarted.call("seek", session=fresh, cursor=18))
        self.assertEqual(recovered["restore_tier"], "disk")
        self.frame(recovered, 18)

    def test_eof_cancels_active_prepare_reaps_worker_and_preserves_index(self):
        child = Child(self.home)
        try:
            token = self.opened(child)
            job = child.send("prepare", session=token)
            self.assertEqual(child.recv(), {"id": job, "event": "progress",
                                           "saved": 1, "requested": 638})
            child.process.stdin.close()
            # Unlike the normal test cleanup, success below may not rely
            # on SIGKILL. The worker must finish before the next lease.
            self.assertEqual(child.process.wait(timeout=5), 0)
            while True:
                message = child.recv()
                if "event" not in message:
                    break
            self.assertEqual(message, {"id": job, "ok": False, "error": "cancelled"})
            replacement = self.child()
            fresh = self.opened(replacement)
            audit = self.okay(replacement.call("audit", session=fresh))
            self.assertGreaterEqual(audit["checked"], 1)
            self.assertEqual(audit["rejected"], 0)
            self.assertFalse(audit["complete"])
            frame = self.okay(replacement.call("seek", session=fresh, cursor=18))
            self.assertEqual(frame["restore_tier"], "disk")
            self.frame(frame, 18)
        finally:
            child.stop()

    def test_authenticated_bookmark_survives_kill_without_auto_reveal(self):
        child = self.child()
        token = self.opened(child)
        self.assertEqual(child.call("remember", session=token, cursor=8000)["error"],
                         "unpublished_cursor")
        frame = self.okay(child.call("seek", session=token, cursor=206))
        self.frame(frame, 206)
        self.assertEqual(child.call("remember", session=token, cursor=207)["error"],
                         "unpublished_cursor")
        self.frame(self.okay(child.call("seek", session=token, cursor=206)), 206)
        self.assertEqual(self.okay(child.call("remember", session=token, cursor=206)),
                         {"cursor": 206})
        path = self.home / ".synthetic-bookmark-v1"
        clean = path.read_bytes()
        self.assertEqual(len(clean), 36)
        child.process.kill()
        child.process.wait(timeout=5)
        restarted = self.child()
        fresh = self.okay(restarted.call("open"))
        self.assertEqual(fresh["bookmark"], {"status": "available", "cursor": 206})
        self.assertNotIn("rows", fresh["bookmark"])
        self.assertEqual(restarted.call("seek", session=token, cursor=8000)["error"], "stale_session")
        self.assertEqual(restarted.call("remember", session=fresh["session"], cursor=206)["error"],
                         "unpublished_cursor")
        recovered = self.okay(restarted.call("seek", session=fresh["session"], cursor=206))
        self.frame(recovered, 206)
        restarted.process.kill()
        restarted.process.wait(timeout=5)
        path.write_bytes((207).to_bytes(4, "big") + clean[4:])
        corrupt = self.child()
        self.assertEqual(self.okay(corrupt.call("open"))["bookmark"],
                         {"status": "rejected", "cursor": None})
        self.assertEqual(path.read_bytes()[4:], clean[4:])

    def test_identical_bookmark_bytes_cannot_cross_storage_keys(self):
        worker = self.child()
        token = self.opened(worker)
        self.frame(self.okay(worker.call("seek", session=token, cursor=1)), 1)
        self.okay(worker.call("remember", session=token, cursor=1))
        other = Path(self.enterContext(TemporaryDirectory())).resolve()
        path = other / ".synthetic-bookmark-v1"
        path.write_bytes((self.home / path.name).read_bytes())
        path.chmod(0o600)
        other_worker = Child(other)
        self.addCleanup(other_worker.stop)
        self.assertEqual(self.okay(other_worker.call("open"))["bookmark"],
                         {"status": "rejected", "cursor": None})

    def test_reject_exposed_storage(self):
        self.home.chmod(0o755)
        child = self.child()
        self.assertEqual(child.process.wait(timeout=10), 2)
        self.assertFalse((self.home / "packs").exists())

    @unittest.skipUnless(os.environ.get("TRADELAB_TEST_FULL_SYNTHETIC_IPC") == "1",
                         "opt-in full synthetic IPC workload")
    def test_full_index_4170_projections_corruption_and_repair(self):
        child = self.child()
        token = self.opened(child)
        start = perf_counter_ns()
        self.frame(self.okay(child.call("seek", session=token, cursor=6000)), 6000)
        cold_ns = perf_counter_ns() - start
        self.assertEqual(self.okay(child.call("prepare", session=token)),
                         {"saved": 638, "requested": 638})
        good = {"checked": 638, "rejected": 0, "complete": True}
        self.assertEqual(self.okay(child.call("audit", session=token)), good)
        packs = sorted((self.home / "packs").glob("*.tlp"))
        sizes = [p.stat().st_size for p in packs]
        self.assertEqual(len(sizes), 24)
        self.assertLessEqual(sum(sizes), 64 << 20)
        self.assertLessEqual(max(sizes), 8 << 20)
        timings = []
        for cursor in Random(34).sample(range(1, 11482), 4170):
            start = perf_counter_ns()
            frame = self.okay(child.call("seek", session=token, cursor=cursor))
            timings.append(perf_counter_ns() - start)
            self.frame(frame, cursor)
        timings.sort()
        # Linux high-water mark of the original child only, sampled outside
        # the timed loop and before the separate repair process is created.
        peak_kib = None
        try:
            for line in Path(f"/proc/{child.process.pid}/status").read_text().splitlines():
                if line.startswith("VmHWM:") and line.endswith(" kB"):
                    peak_kib = int(line.split()[1])
                    break
        except OSError:
            pass  # Non-procfs hosts still report timings.
        print(json.dumps({"scope": "fixed synthetic process IPC on host",
            "worker_peak_rss_kib": peak_kib,
            "p50_indexed_ipc_ms": round(timings[ceil(.50 * len(timings))-1] / 1e6, 3),
            "p95_indexed_ipc_ms": round(timings[ceil(.95 * len(timings))-1] / 1e6, 3),
            "indexed_at_least_1s": sum(t >= 1_000_000_000 for t in timings),
            "cold_unindexed_6000_ms": round(cold_ns / 1e6, 3),
            "indexed_request_count": len(timings),
            "p99_indexed_ipc_ms": round(timings[ceil(.99 * len(timings))-1] / 1e6, 3),
            "max_indexed_ipc_ms": round(timings[-1] / 1e6, 3)}), flush=True)
        child.process.kill()
        child.process.wait(timeout=5)
        path = packs[-1]
        clean = path.read_bytes()
        path.write_bytes(clean[:-1] + bytes([clean[-1] ^ 1]))
        restarted = self.child()
        token = self.opened(restarted)
        report = self.okay(restarted.call("audit", session=token))
        self.assertFalse(report["complete"])
        self.assertGreater(report["rejected"], 0)
        recovered = self.okay(restarted.call("seek", session=token, cursor=11481))
        self.assertGreater(recovered["rejected_anchors"], 0)
        self.frame(recovered, 11481)
        self.okay(restarted.call("prepare", session=token))
        self.assertEqual(path.read_bytes(), clean)
        self.assertEqual(self.okay(restarted.call("audit", session=token)), good)
        print(f"638 authenticated anchors; 4170 independent synthetic frames; "
              f"{len(sizes)} packs, {sum(sizes)} bytes, largest {max(sizes)}", flush=True)


class BridgeLifetimeTests(unittest.TestCase):
    def test_reuse_and_shutdown(self):
        from io import BytesIO
        from types import SimpleNamespace
        from threading import Event
        from unittest.mock import Mock
        from replay_lab.full_context_ipc import _Bridge

        done = Event()

        class Replies(BytesIO):
            def flush(self):
                done.set()

        host = Mock()
        host.seek.side_effect = lambda lease, cursor, **kw: {"cursor": cursor}
        bridge = _Bridge(host, SimpleNamespace(rows=100, targets=(), authorized_through=99),
                         b"", BytesIO(), Replies(), None)
        bridge._dispatch(dict(id=1, op="open"))
        try:
            for rid in range(2, 52):
                done.clear()
                bridge._dispatch(dict(id=rid, op="seek", cursor=rid, session=bridge.token))
                self.assertTrue(done.wait(5))
                if rid == 2:
                    worker = bridge.worker
                self.assertIs(bridge.worker, worker)
            self.assertEqual(host.seek.call_count, 50)
        finally:
            bridge.run()
        self.assertFalse(worker.is_alive())
        host.close.assert_called_once()
