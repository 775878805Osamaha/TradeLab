"""Real Linux lifecycle plus deterministic envelope and pressure faults."""
from dataclasses import replace
import json
import os
from pathlib import Path
import signal
import subprocess
import sys
from tempfile import TemporaryDirectory
from threading import Event, Thread
from time import monotonic
import unittest
from unittest.mock import patch

from . import offline_analysis as analysis
from .offline_analysis_child import _pin
from .resource_profiles import Admission, DeviceCapacity, HostPressure, MIB
from .supervised_worker import supervise


def _fake_launch(code, *, exit_code=0):
    # Tests substitute an external process to inject transaction-level failure.
    # The actual production-absent entrypoint never takes a command or payload.
    def launch(case, lease, stdout, stderr):
        print_envelope = dict(generation=lease[1], case=case,
                              result=analysis._EXPECTED[case], peak_rss_bytes=1024)
        return subprocess.Popen(
            [sys.executable, "-c", code, json.dumps(print_envelope), str(exit_code),
             analysis._ENTRY.decode()], stdout=stdout, stderr=stderr,
            start_new_session=True,
        )
    return launch


GOOD = ("import sys; print(sys.argv[1], flush=True); sys.exit(int(sys.argv[2]))")
SLEEP = ("import sys,time; print(sys.argv[1][:32], flush=True); time.sleep(20)")


@unittest.skipUnless(sys.platform.startswith("linux") and Path("/proc/self/stat").exists(),
                     "Linux worker and resource accounting required")
class OfflineLifecycle(unittest.TestCase):
    def setUp(self):
        self.admission = Admission(DeviceCapacity(512 * MIB, 2))
        self.pub = analysis.Publication()
        self.generation = self.pub.begin()
        fixture = TemporaryDirectory()
        self.addCleanup(fixture.cleanup)
        self.fixture_dir = fixture.name

    @staticmethod
    def pressure():
        return HostPressure(768 * MIB, 128 * MIB)

    def run_case(self, observe_pressure=None, cancelled=None):
        return analysis.run("historical", self.fixture_dir, admission=self.admission,
                            publication=self.pub, generation=self.generation,
                            cancelled=cancelled,
                            observe_pressure=observe_pressure or self.pressure)

    def test_diagnostic_never_accepted_by_wire(self):
        with self.assertRaisesRegex(ValueError, "audit-only"):
            supervise({}, admission=self.admission, profile=analysis._PROFILE)
        with self.assertRaisesRegex(ValueError, "explicit offline"):
            analysis.run("user-script", self.fixture_dir, admission=self.admission,
                         publication=self.pub, generation=self.generation,
                         observe_pressure=self.pressure)

    def test_pressure_unavailable_thermal_and_memory_denial_do_not_spawn(self):
        with patch.object(analysis, "_launch") as launch:
            for observer, expected in (
                (lambda: None, "pressure_unavailable"),
                (lambda: HostPressure(1024 * MIB, 128 * MIB, True), "thermal_pressure"),
                (lambda: HostPressure(300 * MIB, 128 * MIB), "memory_pressure"),
            ):
                self.assertEqual(self.run_case(observer).status, expected)
                self.assertIsNone(self.pub.receipt)
                self.assertEqual(self.admission.state, (0, 0))
            launch.assert_not_called()

    def test_pinned_file_refuses_symlinks_nonregular_and_mismatch(self):
        root = Path(self.fixture_dir)
        (root / "other").write_bytes(b"data")
        (root / "link").symlink_to("other")
        os.mkfifo(root / "fifo")
        fd = os.open(root, os.O_RDONLY | os.O_DIRECTORY)
        try:
            for path, bound, error in (("link", 16, OSError), ("fifo", 16, ValueError),
                                       ("other", 2, ValueError), ("other", 16, ValueError)):
                with self.assertRaises(error):
                    _pin(fd, name=path, bound=bound, expected="00" * 32)
        finally:
            os.close(fd)

    def test_real_worker_rejects_unpinned_input_without_receipt(self):
        (Path(self.fixture_dir) / "ict-market.csv").write_bytes(b"not a fixture")
        self.assertEqual(self.run_case().status, "worker_failed")
        self.assertIsNone(self.pub.receipt)
        self.assertEqual(self.admission.state, (0, 0))

    def test_status_denial_never_releases_work_slot_before_child_reaped(self):
        launched = Event()
        change = Event()
        found = []
        recv = []
        starter = _fake_launch(SLEEP)

        def track(*args):
            proc = starter(*args)
            found.append(proc)
            launched.set()
            return proc

        def execute():
            recv.append(self.run_case(cancelled=change.is_set))

        with patch.object(analysis, "_launch", track):
            thread = Thread(target=execute)
            thread.start()
            try:
                self.assertTrue(launched.wait(3))
                self.assertEqual(self.run_case().status, "admission_denied")
                self.assertEqual(self.admission.state[0], 1)
                observed_at = monotonic()
                change.set()
                thread.join(3)
                self.assertFalse(thread.is_alive())
                self.assertEqual(recv[0].status, "cancelled")
                self.assertEqual(recv[0].exit_code, -signal.SIGKILL)
                self.assertLess(monotonic() - observed_at, 3)
                with self.assertRaises(ChildProcessError):
                    os.waitpid(found[0].pid, os.WNOHANG)
                self.assertIsNone(self.pub.receipt)
                self.assertEqual(self.admission.state, (0, 0))
            finally:
                change.set()
                thread.join(3)

    def test_live_thermal_pressure_terminates_incomplete_process(self):
        samples = [0]
        def pressure():
            samples[0] += 1
            return HostPressure(768 * MIB, 128 * MIB, samples[0] > 1)

        with patch.object(analysis, "_launch", _fake_launch(SLEEP)):
            result = self.run_case(pressure)
        self.assertEqual(result.status, "thermal_pressure")
        self.assertEqual(result.exit_code, -signal.SIGKILL)
        self.assertIsNone(self.pub.receipt)
        self.assertEqual(self.admission.state, (0, 0))

    def test_unobserved_vm_highwater_cannot_publish(self):
        oversized = 'import json,sys; item=json.loads(sys.argv[1]); '
        oversized += "item['peak_rss_bytes']=1000000000; print(json.dumps(item))"
        with patch.object(analysis, "_launch", _fake_launch(oversized)):
            result = self.run_case()
        self.assertEqual(result.status, "rss_budget")
        self.assertEqual(result.peak_rss_bytes, 1000000000)
        self.assertIsNone(self.pub.receipt)

    def test_kernel_cpu_and_parent_death_guards_set_before_fixtures(self):
        code = (
            "import ctypes,os,signal,resource; "
            "from runtime_probe.offline_analysis_child import _arm; "
            "_arm(os.getppid(),2); value=ctypes.c_int(); "
            "rc=ctypes.CDLL(None).prctl(2,ctypes.byref(value),0,0,0); "
            "print(rc,value.value,resource.getrlimit(resource.RLIMIT_CPU))"
        )
        # unittest discovery adjusts only the parent interpreter's sys.path.
        # The actual child needs an explicit module root in every runner.
        proc = subprocess.run([sys.executable, "-c", code], capture_output=True,
                              cwd=Path(__file__).resolve().parents[1],
                              text=True, timeout=3)
        self.assertEqual(proc.returncode, 0, proc.stderr)
        self.assertEqual(proc.stdout.strip(), f"0 {signal.SIGKILL.value} (2, 3)")

    def test_superseding_after_verified_decode_never_publishes(self):
        decode_real = analysis._decode
        def decode(*args, **kwargs):
            found = decode_real(*args, **kwargs)
            self.pub.begin()
            return found

        with (patch.object(analysis, "_launch", _fake_launch(GOOD)),
              patch.object(analysis, "_decode", decode)):
            self.assertEqual(self.run_case().status, "stale")
        self.assertIsNone(self.pub.receipt)
        self.assertEqual(self.admission.state, (0, 0))

    def test_pressure_at_publication_can_discard_completed_output(self):
        states = iter((self.pressure(), HostPressure(0, 128 * MIB)))
        with patch.object(analysis, "_launch", _fake_launch(GOOD)):
            self.assertEqual(self.run_case(lambda: next(states)).status, "memory_pressure")
        self.assertIsNone(self.pub.receipt)

    def test_process_failure_after_output_discards_result_can_retry(self):
        with patch.object(analysis, "_launch", _fake_launch(GOOD, exit_code=42)):
            self.assertEqual(self.run_case().status, "worker_failed")
            self.assertIsNone(self.pub.receipt)
            self.assertEqual(self.admission.state, (0, 0))
        with patch.object(analysis, "_launch", _fake_launch(GOOD)):
            self.assertEqual(self.run_case().status, "verified")
            self.assertTrue(self.pub.receipt["diagnostic_only"])
            self.assertEqual(self.pub.receipt["matched"], 180)
            self.pub.begin()
            self.assertIsNone(self.pub.receipt)

    def test_cpu_rss_and_wall_limits(self):
        for changes, payload, expected in (
            (dict(cpu_seconds=1), "while True: pass", "cpu_budget"),
            (dict(cpu_seconds=1, wall_seconds=1), SLEEP, "wall_budget"),
            (dict(worker_rss_bytes=1), SLEEP, "rss_budget"),
        ):
            with self.subTest(expected=expected), (
                patch.object(analysis, "_PROFILE", replace(analysis._PROFILE, **changes))
            ), patch.object(analysis, "_launch", _fake_launch(payload)):
                self.assertEqual(self.run_case().status, expected)
                self.assertIsNone(self.pub.receipt)
                self.assertEqual(self.admission.state, (0, 0))

    def test_partial_multiple_digest_and_boolean_number_are_rejected(self):
        for payload in (
            "print('{}', end='')",
            "print('{}'); print('{}')",
            "print('x' * 4096)",
            "import sys; print(sys.argv[1].replace('c67afa2', 'fffffff'))",
            "import sys; print(sys.argv[1].replace('10944', 'true'))",
            "import sys; print(sys.argv[1].replace('\"case\":', '\"case\": 1, \"case\":'))",
        ):
            with self.subTest(payload=payload), patch.object(analysis, "_launch", _fake_launch(payload)):
                self.assertEqual(self.run_case().status, "invalid_response")
                self.assertIsNone(self.pub.receipt)


if __name__ == "__main__":
    unittest.main()
