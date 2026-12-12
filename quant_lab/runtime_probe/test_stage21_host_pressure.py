from pathlib import Path
import sys
import tempfile
import unittest

from .contract import execute
from .resource_profiles import Admission, DeviceCapacity, HostPressure, MIB, ProfileName, experimental_profiles, linux_host_pressure
from .supervised_worker import supervise
from .test_supervised_worker_stage17 import fixture


class MemoryReadTests(unittest.TestCase):
    def test_observation_uses_available_and_keeps_headroom_distinct(self):
        with tempfile.TemporaryDirectory() as directory:
            info = Path(directory) / "meminfo"
            info.write_text("MemFree: 4096 kB\nMemAvailable: 40960 kB\n")
            reading = linux_host_pressure(foreground_headroom_bytes=16*MIB, proc_meminfo=info)
            self.assertEqual(reading.disallow(extra_bytes=24*MIB), None)
            self.assertEqual(reading.disallow(extra_bytes=24*MIB+1), "memory_pressure")
            info.write_text("MemAvailable: 40960 MB\n")
            with self.assertRaises(ValueError):
                linux_host_pressure(foreground_headroom_bytes=1, proc_meminfo=info)


@unittest.skipUnless(sys.platform.startswith("linux") and Path("/proc/self/meminfo").parent.is_dir(),
                     "Linux process supervisor required")
class ResourcePressureTests(unittest.TestCase):
    def setUp(self):
        self.profile = experimental_profiles()[ProfileName.STANDARD]
        self.admission = Admission(DeviceCapacity(512*MIB, 2))

    def run_work(self, observations, count=16):
        states = iter(observations)
        def read():
            return next(states, HostPressure(512*MIB, 64*MIB))
        return supervise(fixture(count), admission=self.admission, profile=self.profile,
                         observe_pressure=read, pressure_interval=.010)

    def test_low_admission_never_spawns_and_releases_reservation(self):
        denied = self.run_work([HostPressure(200*MIB, 64*MIB)])
        self.assertEqual(denied.status, "memory_pressure")
        self.assertIsNone(denied.exit_code)
        self.assertIsNone(denied.result)
        self.assertEqual(self.admission.state, (0, 0))

    def test_thermal_interrupt_kills_actual_worker_then_service_recovers(self):
        receipt = self.run_work([HostPressure(512*MIB, 64*MIB),
                                 HostPressure(512*MIB, 64*MIB, thermal_blocked=True)], count=20_000)
        self.assertEqual(receipt.status, "thermal_pressure")
        self.assertIsNotNone(receipt.exit_code)
        self.assertIsNone(receipt.result)
        self.assertEqual(self.admission.state, (0, 0))
        after = self.run_work([])
        self.assertEqual(after.result["output_sha256"], execute(fixture(16))["output_sha256"])

    def test_missing_sensors_fail_closed_only_when_explicitly_configured(self):
        denied = self.run_work([None])
        self.assertEqual(denied.status, "pressure_unavailable")
        self.assertIsNone(denied.result)
        self.assertEqual(supervise(fixture(), admission=self.admission, profile=self.profile).status, "ok")
