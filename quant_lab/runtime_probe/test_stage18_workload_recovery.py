from dataclasses import replace
from pathlib import Path
import signal
import subprocess
import sys
from threading import Barrier
from concurrent.futures import ThreadPoolExecutor
import unittest
from unittest.mock import patch

from .contract import execute
from .resource_profiles import (
    Admission, DeviceCapacity, MIB, ProfileName, assess_workload, experimental_profiles,
)
from .supervised_worker import supervise
from .test_supervised_worker_stage17 import fixture


class WorkloadAuditTests(unittest.TestCase):
    def test_diagnostic_forever_receipt_does_not_exempt_normal_profiles(self):
        profiles = experimental_profiles()
        capacity = DeviceCapacity(640 * MIB, 2)
        observation = dict(logical_cells=185017, references=53502, checkpoint_bytes=0,
                           peak_rss_bytes=228520 * 1024, cpu_seconds=750, wall_seconds=1060.459)
        self.assertEqual(assess_workload(profiles[ProfileName.STANDARD], capacity, **observation),
                         ("logical_cells", "worker_rss", "cpu_time", "wall_time"))
        self.assertEqual(assess_workload(profiles[ProfileName.HEAVY], capacity, **observation),
                         ("logical_cells", "cpu_time", "wall_time"))
        self.assertEqual(assess_workload(profiles[ProfileName.ANALYSIS], capacity, **observation), ())
        with self.assertRaisesRegex(ValueError, "application ceiling"):
            replace(profiles[ProfileName.HEAVY], logical_cells=100001)

    def test_device_and_concurrent_limits_are_reported_independently(self):
        capacity = DeviceCapacity(256 * MIB, 1)
        profile = experimental_profiles()[ProfileName.STANDARD]
        self.assertEqual(assess_workload(profile, capacity, logical_cells=100000,
                         references=40, peak_rss_bytes=32*MIB, checkpoint_bytes=2*MIB,
                         cpu_seconds=2, wall_seconds=4, active_slots=1,
                         active_reserved_bytes=160*MIB), ("device_workers", "device_reservation"))


@unittest.skipUnless(sys.platform.startswith("linux") and Path("/proc/self/stat").is_file(),
                     "Linux worker supervisor required")
class WorkloadRecoveryTests(unittest.TestCase):
    def test_real_process_crash_drops_partial_output_and_releases_reservation(self):
        profile = experimental_profiles()[ProfileName.STANDARD]
        capacity = Admission(DeviceCapacity(profile.reserved_bytes, 1))
        spawn = subprocess.Popen

        def crashed(_original, **kwargs):
            code = ('import os, signal; os.write(1, b\'{"ok":true\'); '
                    'os.kill(os.getpid(), signal.SIGKILL)')
            return spawn([sys.executable, "-c", code], **kwargs)

        with patch("runtime_probe.supervised_worker.subprocess.Popen", side_effect=crashed):
            failed = supervise(fixture(32), admission=capacity, profile=profile)
        self.assertEqual(failed.status, "worker_failed")
        self.assertEqual(failed.exit_code, -signal.SIGKILL)
        self.assertIsNone(failed.result)
        self.assertEqual(capacity.state, (0, 0))
        after = supervise(fixture(32), admission=capacity, profile=profile)
        self.assertEqual(after.status, "ok")
        self.assertEqual(after.result["output_sha256"], execute(fixture(32))["output_sha256"])

    def test_standard_and_heavy_workers_both_complete_under_shared_capacity(self):
        profiles = experimental_profiles()
        out = [profiles[ProfileName.STANDARD], profiles[ProfileName.HEAVY]]
        capacity = Admission(DeviceCapacity(sum(p.reserved_bytes for p in out), 2))
        barrier = Barrier(2)
        req = fixture(1024)
        seen = []

        def task(profile):
            # The first cancellation callback runs while the reservation is held.
            observed = False
            def cancelled():
                nonlocal observed
                if not observed:
                    observed = True
                    barrier.wait(timeout=15)
                    seen.append(capacity.state)
                return False
            return supervise(req, admission=capacity, profile=profile, cancelled=cancelled)

        with ThreadPoolExecutor(max_workers=2) as workers:
            receipts = tuple(workers.map(task, out))
        self.assertEqual(seen, [(2, sum(p.reserved_bytes for p in out))] * 2)
        self.assertEqual({r.status for r in receipts}, {"ok"})
        self.assertEqual({r.result["output_sha256"] for r in receipts},
                         {execute(req)["output_sha256"]})
        self.assertEqual(capacity.state, (0, 0))
