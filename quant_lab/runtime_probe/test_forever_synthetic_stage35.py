"""Linux lifecycle acceptance for the public synthetic Forever-shaped graph."""
import json
import os
from pathlib import Path
import signal
import subprocess
import sys
from threading import Event, Thread
import unittest
from unittest.mock import patch

from . import forever_synthetic_worker as worker
from .offline_analysis import Publication
from .resource_profiles import Admission, DeviceCapacity, HostPressure, MIB


@unittest.skipUnless(sys.platform.startswith("linux") and Path("/proc/self/stat").exists(),
                     "Linux process diagnostics only")
class SyntheticWorker(unittest.TestCase):
    def setUp(self):
        self.admission = Admission(DeviceCapacity(512 * MIB, 2))
        self.publication = Publication()
        self.generation = self.publication.begin()

    @staticmethod
    def pressure():
        return HostPressure(768*MIB, 128*MIB)

    def run_case(self, case="peak", observe=None, cancelled=None):
        return worker.run(case, admission=self.admission, publication=self.publication,
                          generation=self.generation, observe_pressure=observe or self.pressure,
                          cancelled=cancelled)

    def renew(self):
        self.generation = self.publication.begin()

    def test_real_worker_proves_unchanged_limits_and_recovers(self):
        self.assertEqual(self.run_case("crossing").status, "verified")
        self.assertEqual(self.publication.receipt["cells"], 100096)
        self.assertTrue(self.publication.receipt["foreground_rejected"])
        self.renew()
        self.assertEqual(self.run_case("overflow").status, "logical_cell_budget")
        self.assertIsNone(self.publication.receipt)
        self.assertEqual(self.admission.state, (0, 0))
        self.renew()
        self.assertEqual(self.run_case().status, "verified")
        receipt = self.publication.receipt
        self.assertEqual((receipt["cells"], receipt["references"]), (185017, 53502))
        self.assertTrue(receipt["foreground_rejected"] and receipt["synthetic_only"])
        self.assertEqual(self.admission.state, (0, 0))

    def test_real_child_cancel_reaped_and_other_job_refused(self):
        before = Event()
        after = Event()
        procs, results = [], []
        original = worker._launch

        def launch(*args):
            proc = original(*args)
            os.kill(proc.pid, signal.SIGSTOP)
            procs.append(proc)
            before.set()
            return proc

        with patch.object(worker, "_launch", launch):
            task = Thread(target=lambda: results.append(self.run_case(cancelled=after.is_set)))
            task.start()
            try:
                self.assertTrue(before.wait(5))
                self.assertEqual(self.run_case().status, "admission_denied")
                self.assertEqual(self.admission.state[0], 1)
                after.set()
                task.join(5)
                self.assertFalse(task.is_alive())
                self.assertEqual(results[0].status, "cancelled")
                self.assertEqual(results[0].exit_code, -signal.SIGKILL)
                with self.assertRaises(ChildProcessError):
                    os.waitpid(procs[0].pid, os.WNOHANG)
            finally:
                after.set()
                task.join(5)
        self.assertIsNone(self.publication.receipt)
        self.assertEqual(self.admission.state, (0, 0))
        self.renew()
        self.assertEqual(self.run_case("crossing").status, "verified")

    def test_completed_real_worker_cannot_publish_to_replaced_generation(self):
        decode = worker._decode

        def replace_after_decode(*args, **kwargs):
            value = decode(*args, **kwargs)
            self.renew()
            return value

        with patch.object(worker, "_decode", replace_after_decode):
            self.assertEqual(self.run_case().status, "stale")
        self.assertIsNone(self.publication.receipt)
        self.assertEqual(self.admission.state, (0, 0))

    def test_partial_or_failed_output_never_publishes(self):
        for code, expected in (("print('{}',end='')", "invalid_response"),
                               ("print('{}'); raise SystemExit(2)", "worker_failed")):
            def launch(case, lease, stdout, stderr):
                return subprocess.Popen([sys.executable, "-c", code, worker._ENTRY.decode()],
                                        start_new_session=True, stdout=stdout, stderr=stderr)

            with self.subTest(code=code), patch.object(worker, "_launch", launch):
                self.assertEqual(self.run_case().status, expected)
                self.assertIsNone(self.publication.receipt)
                self.assertEqual(self.admission.state, (0, 0))

    def test_pressure_denials_and_nonfixed_request(self):
        for observe, verdict in (
            (lambda: None, "pressure_unavailable"),
            (lambda: HostPressure(1, 1), "memory_pressure"),
            (lambda: HostPressure(768*MIB, 128*MIB, True), "thermal_pressure"),
        ):
            with self.subTest(verdict=verdict), patch.object(worker, "_launch") as launch:
                self.assertEqual(self.run_case(observe=observe).status, verdict)
                self.assertEqual(self.admission.state, (0, 0))
                launch.assert_not_called()
        with self.assertRaises(ValueError):
            self.run_case("private_path")

    def test_numeric_types_and_case_rules(self):
        base = dict(case="peak", generation=1, result=worker._expected("peak"),
                    peak_rss_bytes=123456)
        for changed in (dict(generation=True), dict(peak_rss_bytes=True), dict(case="crossing"),
                        dict(result=dict(cells=185017.0, references=53502, foreground_rejected=True))):
            with self.subTest(changed=changed):
                raw = json.dumps({**base, **changed}).encode("ascii")+b"\n"
                with self.assertRaises(ValueError):
                    worker._decode(raw, case="peak", generation=1)
