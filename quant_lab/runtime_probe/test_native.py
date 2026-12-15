"""Build and exercise the offline FFI shared library on the Linux host."""
import ctypes as c
import json
import os
from pathlib import Path
import shutil
import socket
import subprocess
import sys
import sysconfig
import tempfile
import threading
import time
import unittest
from unittest.mock import patch

from .benchmark import example
from .contract import encode, execute
from . import native_wire


HERE = Path(__file__).resolve().parent


class NativeRuntimeTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        include = sysconfig.get_path("include")
        libdir = sysconfig.get_config_var("LIBDIR")
        linked_python = sysconfig.get_config_var("LDLIBRARY")
        if linked_python and (Path(sys.base_prefix) / "lib" / linked_python).is_file():
            libdir = str(Path(sys.base_prefix) / "lib")
        if not (sys.platform.startswith("linux") and shutil.which("cc") and
                include and (Path(include) / "Python.h").exists() and
                libdir and linked_python and linked_python.endswith(".so") and
                (Path(libdir) / linked_python).exists()):
            raise unittest.SkipTest("Linux C compiler and matching shared CPython headers required")
        folder = Path(cls.enterClassContext(tempfile.TemporaryDirectory(prefix="tradelab-native-")))
        cls.library = folder / "libtradelab_pine.so"
        subprocess.run(["cc", "-std=c11", "-shared", "-fPIC", "-fvisibility=hidden",
                        "-Wall", "-Wextra", "-Werror", "-pthread", "-O2",
                        "-DTL_ENABLE_EMBEDDED_REPLAY=1",
                        "-I" + include, str(HERE / "native.c"),
                        "-Wl,-rpath," + libdir, str(Path(libdir) / linked_python),
                        "-o", str(cls.library)], check=True, timeout=30)
        cls.abi = c.CDLL(str(cls.library))  # CDLL releases the caller's GIL during native execution.
        p = c.c_void_p
        signatures = {
            "tl_runtime_abi": (c.c_uint32, []),
            "tl_runtime_init": (c.c_int, [c.c_char_p, c.c_char_p]),
            "tl_job_new": (p, []),
            "tl_job_is_running": (c.c_int, [p]),
            "tl_job_processed": (c.c_uint32, [p]),
            "tl_job_cancel": (c.c_int, [p]),
            "tl_job_run": (c.c_int, [p, c.c_char_p, c.c_size_t, c.POINTER(p), c.POINTER(c.c_size_t)]),
            "tl_job_free": (None, [p]),
            "tl_replay_new": (p, []),
            "tl_replay_run": (c.c_int, [p, p, c.c_char_p, c.c_size_t,
                                       c.POINTER(p), c.POINTER(c.c_size_t)]),
            "tl_replay_free": (None, [p]),
        }
        for name, (out, args) in signatures.items():
            fn = getattr(cls.abi, name)
            fn.restype, fn.argtypes = out, args
        if cls.abi.tl_runtime_init(None, None) != 0:
            raise RuntimeError("failed to initialize native boundary")

    def job(self):
        j = self.abi.tl_job_new()
        self.assertTrue(j)
        self.addCleanup(self.abi.tl_job_free, j)
        return j

    def run_job(self, j, payload):
        output, size = c.c_void_p(), c.c_size_t()
        code = self.abi.tl_job_run(j, payload, len(payload), c.byref(output), c.byref(size))
        if code:
            if output.value is not None or size.value != 0:
                raise AssertionError("failure exposed a response buffer")
            return code, None
        return code, json.loads(c.string_at(output, size.value))

    def test_abi_scope_and_offline_native_parity(self):
        self.assertEqual(self.abi.tl_runtime_abi(), 1)
        with patch.object(socket, "socket", side_effect=AssertionError("network not allowed")):
            for mode in ("historical", "realtime", "replay"):
                req = example(8, mode, "events")
                j = self.job()
                code, native = self.run_job(j, encode(req))
                direct = execute(req)
                self.assertEqual(code, 0)
                for field in ("output_sha256", "events", "drawings", "cursor"):
                    self.assertEqual(native[field], direct[field])
                self.assertEqual(self.run_job(j, encode(req)), (1, None))

    def test_cancel_before_run_and_recover(self):
        req = encode(example(2, "historical"))
        j = self.job()
        self.assertEqual(self.abi.tl_job_cancel(j), 0)
        self.assertEqual(self.run_job(j, req), (2, None))
        self.assertTrue(self.run_job(self.job(), req)[1]["ok"])

    def test_independent_in_flight_cancellation(self):
        req = encode(example(6_000, "realtime"))
        j = self.job()
        outcome = []
        thread = threading.Thread(target=lambda: outcome.append(self.run_job(j, req)))
        thread.start()
        try:
            deadline = time.monotonic() + 3
            while not self.abi.tl_job_is_running(j) and thread.is_alive() and time.monotonic() < deadline:
                time.sleep(0.0001)
            self.assertTrue(self.abi.tl_job_is_running(j))
            self.assertEqual(self.abi.tl_job_cancel(j), 0)
        finally:
            thread.join(timeout=5)
        self.assertFalse(thread.is_alive())
        self.assertEqual(outcome, [(2, None)])
        self.assertTrue(self.run_job(self.job(), encode(example(2, "realtime")))[1]["ok"])

    def test_malformed_compile_and_runtime_errors_are_isolated(self):
        code, payload = self.run_job(self.job(), b'{"version":1,"version":2}')
        self.assertEqual(code, 0)
        self.assertEqual(payload["error"]["phase"], "decode")
        req = example(2, "historical")
        req["script"] = '//@version=6\nindicator("invalid")\nplot(not_a_variable)'
        code, payload = self.run_job(self.job(), encode(req))
        self.assertEqual(code, 0)
        self.assertEqual(payload["error"]["phase"], "compile")
        req["script"] = ('//@version=6\nindicator("runtime error")\n'
                         'var a = array.new<float>()\nplot(array.get(a, 0))')
        code, payload = self.run_job(self.job(), encode(req))
        self.assertEqual(code, 0)
        self.assertEqual((payload["error"]["phase"], payload["error"]["update_index"],
                          payload["error"]["line"]), ("execution", 0, 4))
        with patch.object(native_wire, "handle", side_effect=RuntimeError("fake transport failure")):
            self.assertEqual(self.run_job(self.job(), encode(req)), (3, None))
        self.assertTrue(self.run_job(self.job(), encode(example(2, "historical")))[1]["ok"])

    def test_abi_one_routes_authenticated_preflight_and_rejects_legacy_or_stale(self):
        from history_engine.preview import PreviewHistory
        from history_engine.schema import SeriesKey
        from history_engine.sealed import seal_rows
        from .replay_worker import ReplayProtocol

        class LegacyProtocol(ReplayProtocol):
            _HISTORY_FIELDS = {
                key: value for key, value in ReplayProtocol._HISTORY_FIELDS.items()
                if key != "deep_backtest_preflight"
            }

        with tempfile.TemporaryDirectory() as folder:
            path = Path(folder) / "history.tlh"
            frame = 60_000
            key = SeriesKey("binance", "BTCUSDT", frame)
            secret = b"p" * 32
            verified = seal_rows(path, secret=secret, series=key, source_receipt_sha256="a"*64,
                rows=((i*frame, (i+1)*frame, "10", "11", "9", "10", "1") for i in range(620)))
            provision = PreviewHistory.from_sealed(
                path, secret=secret, series=key, manifest_sha256=verified.manifest_sha256,
                closed_at_ms=620*frame, symbol_mintick="0.01")
            scope = dict(provider="binance", venue="spot", symbol="BTCUSDT", timeframe_ms=frame)
            packet = dict(version=1, generation=0, command="deep_backtest_preflight", scope=scope,
                          selection={"horizon": "custom", "start_ms": 20*frame, "end_ms": 600*frame})

            def request(protocol, body, *, cancelled=False):
                job = self.abi.tl_job_new()
                replay = self.abi.tl_replay_new()
                self.assertTrue(job and replay)
                try:
                    if cancelled:
                        self.assertEqual(self.abi.tl_job_cancel(job), 0)
                    wire = encode(body)
                    out, size = c.c_void_p(), c.c_size_t()
                    with patch.object(native_wire, "new_replay_checked", return_value=(protocol, 0)):
                        status = self.abi.tl_replay_run(replay, job, wire, len(wire),
                                                         c.byref(out), c.byref(size))
                    self.assertEqual(self.abi.tl_job_processed(job), 0)
                    if cancelled:
                        self.assertEqual((status, out.value, size.value), (2, None, 0))
                        return None
                    self.assertEqual(status, 0)
                    return json.loads(c.string_at(out, size.value))
                finally:
                    self.abi.tl_replay_free(replay)
                    self.abi.tl_job_free(job)

            self.assertEqual(self.abi.tl_runtime_abi(), 1)
            active = ReplayProtocol(history_provider=provision)
            report = request(active, packet)
            self.assertEqual(report, active.handle(packet))
            self.assertTrue(report["ok"], report)
            preflight = report["preflight"]
            self.assertEqual((preflight["bars"], preflight["covered_bars"],
                              preflight["blocked_by"], preflight["max_run_bars"]),
                             (580, 580, [], 100_000))
            self.assertEqual(preflight["archive_sha256"], verified.manifest_sha256)
            self.assertNotIn("receipt", report)
            for protocol, body, failure in (
                (LegacyProtocol(history_provider=provision), packet, "unknown Replay command"),
                (ReplayProtocol(), packet, "trusted Android history is not mounted"),
                (active, packet | {"generation": 1}, "stale Replay generation"),
            ):
                with self.subTest(failure=failure):
                    denied = request(protocol, body)
                    self.assertFalse(denied["ok"])
                    self.assertEqual(denied["error"]["message"], failure)
                    self.assertNotIn("preflight", denied)
            self.assertIsNone(request(active, packet, cancelled=True))

    def test_authenticated_backtest_count_is_visible_before_cancel_without_receipt(self):
        from contextlib import contextmanager
        from types import SimpleNamespace
        from history_engine.preview import PreviewHistory
        from .replay_worker import ReplayProtocol

        seen_next_page = threading.Event()
        release = threading.Event()
        frame = 60_000
        total = 620

        @contextmanager
        def opening(check):
            def rows(start, end):
                for n in range(total):
                    if n == 256:
                        seen_next_page.set()
                        if not release.wait(5):
                            raise AssertionError("test controller timeout")
                        check()
                    yield (n*frame, (n+1)*frame, "10", "10", "10", "10", "1")
            yield SimpleNamespace(first_open_ms=0, end_ms=total*frame, iter_rows=rows)

        provision = PreviewHistory("BTCUSDT", frame, total*frame, "1"*64, opening, "0.01")
        protocol = ReplayProtocol(history_provider=provision)
        request = encode(dict(version=1, command="deep_backtest_run", generation=0,
                              scope=dict(provider="binance", venue="spot", symbol="BTCUSDT",
                                         timeframe_ms=frame, start_ms=0, end_ms=total*frame),
                              source='//@version=6\nstrategy("Count")\nplot(close)', inputs={}))
        replay = self.abi.tl_replay_new()
        self.addCleanup(self.abi.tl_replay_free, replay)
        job = self.job()
        out, size, status = c.c_void_p(), c.c_size_t(), []
        with patch.object(native_wire, "new_replay_checked", return_value=(protocol, 0)):
            thread = threading.Thread(target=lambda: status.append(self.abi.tl_replay_run(
                replay, job, request, len(request), c.byref(out), c.byref(size))))
            thread.start()
            try:
                self.assertTrue(seen_next_page.wait(5))
                self.assertEqual(self.abi.tl_job_processed(job), 256)
                self.assertEqual(self.abi.tl_job_cancel(job), 0)
                self.assertEqual(self.abi.tl_job_processed(job), 0)
            finally:
                release.set()
                thread.join(5)
            self.assertFalse(thread.is_alive())
        self.assertEqual(status, [2])
        self.assertIsNone(out.value)
        self.assertEqual(size.value, 0)

    def test_embedded_replay_bootstrap_codes_do_not_expose_a_buffer(self):
        def run(replay, job):
            payload = b'{"version":1,"command":"seek","generation":0,"cursor":0}'
            out, size = c.c_void_p(1), c.c_size_t(1)
            code = self.abi.tl_replay_run(replay, job, payload, len(payload),
                                          c.byref(out), c.byref(size))
            self.assertFalse(out.value)
            self.assertEqual(size.value, 0)
            return code

        replay = self.abi.tl_replay_new()
        self.assertTrue(replay)
        self.addCleanup(self.abi.tl_replay_free, replay)
        for simulated, expected in ((5, 5), (6, 6), (7, 7), (999, 5),
                                    (True, 5), (0, 5)):
            with self.subTest(simulated), patch.object(
                    native_wire, "new_replay_checked", return_value=(None, simulated)):
                self.assertEqual(run(replay, self.job()), expected)
        with patch.object(native_wire, "handle_replay",
                          side_effect=RuntimeError("/private/DO_NOT_EXPORT")):
            self.assertEqual(run(replay, self.job()), 8)
        job = self.job()
        self.assertEqual(self.abi.tl_job_cancel(job), 0)
        self.assertEqual(run(replay, job), 2)

    def test_releasing_embedded_replay_retires_verified_store(self):
        from .test_android_preview_replay_stage33 import scope
        from .android_preview_replay import PreviewReplayProtocol
        with tempfile.TemporaryDirectory() as folder:
            bootstrap = PreviewReplayProtocol(Path(folder))
            directory_fd = bootstrap._preview_store._fd
            reply = encode(dict(version=1, command="open", generation=0, **scope()))
            replay = self.abi.tl_replay_new()
            self.assertTrue(replay)
            try:
                out, size = c.c_void_p(), c.c_size_t()
                with patch.object(native_wire, "new_replay_checked",
                                  new=lambda: (bootstrap, 0)):
                    result = self.abi.tl_replay_run(replay, self.job(), reply, len(reply),
                                                   c.byref(out), c.byref(size))
                    self.assertEqual(result, 0)
                    self.assertTrue(json.loads(c.string_at(out, size.value))["ok"])
                del bootstrap
                self.assertTrue(os.fstat(directory_fd))
            finally:
                self.abi.tl_replay_free(replay)
            with self.assertRaises(OSError):
                os.fstat(directory_fd)

    def test_standalone_interpreter_initialization(self):
        # An OS process with no ambient Python runtime checks the embedding branch.
        with tempfile.TemporaryDirectory() as folder:
            folder = Path(folder)
            source, launcher = folder / "launcher.c", folder / "launcher"
            source.write_text(r'''
#include <stdio.h>
#include "native.h"
int main(int argc, char **argv) {
    if (argc != 3 || tl_runtime_init(argv[1], argv[2])) return 1;
    uint8_t input[16384];
    size_t n = fread(input, 1, sizeof(input), stdin);
    struct tl_job *job = tl_job_new();
    const uint8_t *out = NULL;
    size_t bytes = 0;
    int rc = tl_job_run(job, input, n, &out, &bytes);
    if (rc == TL_OK && fwrite(out, 1, bytes, stdout) != bytes) rc = TL_RUNTIME;
    tl_job_free(job);
    return rc;
}
''')
            subprocess.run(["cc", "-std=c11", "-Wall", "-Wextra", "-Werror",
                            "-I" + str(HERE), str(source), str(self.library),
                            "-Wl,-rpath," + str(self.library.parent), "-o", str(launcher)],
                           check=True, timeout=30)
            req = example(8, "realtime")
            output = subprocess.run([str(launcher), sys.base_prefix, str(HERE.parent)],
                                    env={"PATH": os.defpath}, input=encode(req), capture_output=True,
                                    check=True, timeout=15)
            self.assertEqual(json.loads(output.stdout)["output_sha256"], execute(req)["output_sha256"])


if __name__ == "__main__":
    unittest.main()
