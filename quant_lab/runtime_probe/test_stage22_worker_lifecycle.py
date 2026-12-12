"""Process lifecycle checks; no device, private data, or live trading."""
from dataclasses import replace
import os
from pathlib import Path
import signal
import subprocess
import sys
import time
import unittest
from unittest.mock import patch

from .contract import encode, execute
from .resource_profiles import Admission, DeviceCapacity, MIB, ProfileName, experimental_profiles
from .supervised_worker import supervise
from .test_supervised_worker_stage17 import fixture


_QUANT_ROOT = Path(__file__).resolve().parents[1]


@unittest.skipUnless(sys.platform.startswith("linux") and Path("/proc/self/stat").exists(),
                     "actual Linux worker required")
class SupervisorLifecycleTests(unittest.TestCase):
    def test_supervisor_sigkill_does_not_leave_computation_running(self):
        # Observe the actual exec'd interpreter before killing its supervisor.
        # Its test request is large enough to remain in flight while observed.
        body = """
from runtime_probe.resource_profiles import Admission, DeviceCapacity, MIB, ProfileName, experimental_profiles
from runtime_probe.supervised_worker import supervise
from runtime_probe.test_supervised_worker_stage17 import fixture

profile = experimental_profiles()[ProfileName.STANDARD]
print('ready', flush=True)
print(supervise(fixture(100_000), admission=Admission(DeviceCapacity(512*MIB, 2)),
                profile=profile).status, flush=True)
"""
        proc = subprocess.Popen([sys.executable, "-c", body], cwd=_QUANT_ROOT,
                                stdout=subprocess.PIPE, text=True)
        worker_pid = None
        try:
            deadline = time.monotonic() + 10
            while time.monotonic() < deadline and proc.poll() is None:
                for candidate in Path("/proc").iterdir():
                    if not candidate.name.isdecimal():
                        continue
                    try:
                        stat = (candidate / "stat").read_text()
                        ppid = int(stat.rsplit(")", 1)[1].split()[1])
                        if ppid != proc.pid:
                            continue
                        cmdline = (candidate / "cmdline").read_bytes().split(b"\0")
                        if b"runtime_probe.worker" in cmdline:
                            worker_pid = int(candidate.name)
                            break
                    except (FileNotFoundError, ProcessLookupError, PermissionError):
                        pass
                if worker_pid is not None:
                    break
                time.sleep(.003)
            self.assertIsNotNone(worker_pid, "did not observe actual Pine worker exec")
            # Hold the owned worker in a nonterminal state. Otherwise a
            # quick result or input-limit rejection could make an unfenced
            # baseline worker disappear during the observation window.
            os.kill(worker_pid, signal.SIGSTOP)
            armed = time.monotonic()
            while time.monotonic()-armed < 2:
                raw_stat = Path(f"/proc/{worker_pid}/stat").read_text()
                if raw_stat.rsplit(")", 1)[1].split()[0] == "T":
                    break
                time.sleep(.005)
            else:
                self.fail("could not observe stopped worker before killing supervisor")
            proc.kill()
            out, _ = proc.communicate(timeout=3)
            self.assertEqual(proc.returncode, -signal.SIGKILL)
            self.assertEqual(out, "ready\n")
            while time.monotonic()-armed < 2:
                try:
                    raw_stat = Path(f"/proc/{worker_pid}/stat").read_text()
                    state = raw_stat.rsplit(")", 1)[1].split()[0]
                except FileNotFoundError:
                    break
                if state in {"Z", "X"}:
                    break
                time.sleep(.005)
            else:
                self.fail("Pine worker computation survived its supervisor's death")
        finally:
            if proc.poll() is None:
                proc.kill()
            proc.communicate(timeout=3)
            if worker_pid is not None:
                try:
                    raw_stat = Path(f"/proc/{worker_pid}/stat").read_text()
                    if raw_stat.rsplit(")", 1)[1].split()[0] not in {"Z", "X"}:
                        # Cleanup only the exact worker launched by this test.
                        cmdline = Path(f"/proc/{worker_pid}/cmdline").read_bytes().split(b"\0")
                        if b"runtime_probe.worker" in cmdline:
                            os.kill(worker_pid, signal.SIGKILL)
                except (FileNotFoundError, ProcessLookupError):
                    pass
        admission = Admission(DeviceCapacity(512*MIB, 2))
        profile = experimental_profiles()[ProfileName.STANDARD]
        self.assertEqual(supervise(fixture(32), admission=admission, profile=profile).status, "ok")
        self.assertEqual(admission.state, (0, 0))

    def test_trampoline_arms_parent_death_signal_before_real_engine_exec(self):
        # Linux sandbox supervisors can independently reap or kill orphans.
        # Observe the actual kernel setting in this controlled child, not
        # merely the fact that a worker eventually disappeared.
        code = """
import ctypes, os, signal, sys
from runtime_probe.supervised_child import main

execv = os.execv
def observe(path, argv):
    libc = ctypes.CDLL(None, use_errno=True)
    armed = ctypes.c_int()
    if libc.prctl(2, ctypes.byref(armed), 0, 0, 0) or armed.value != signal.SIGKILL:
        raise RuntimeError("parent death signal is not armed")
    os.write(2, b"parent-death=SIGKILL\\n")
    execv(path, argv)

os.execv = observe
sys.argv = ["supervised_child", "5", "10000000", str(os.getppid())]
main()
"""
        request = fixture(16)
        proc = subprocess.run([sys.executable, "-c", code], input=encode(request)+b"\n",
                              capture_output=True, timeout=5, cwd=_QUANT_ROOT)
        self.assertEqual(proc.returncode, 0, proc.stderr[-1024:])
        self.assertEqual(proc.stderr, b"parent-death=SIGKILL\n")
        import json
        self.assertEqual(json.loads(proc.stdout)["output_sha256"], execute(request)["output_sha256"])

    def test_host_work_counts_until_publication_after_decoding(self):
        profile = experimental_profiles()[ProfileName.STANDARD]
        profile = replace(profile, cpu_seconds=1, wall_seconds=1)
        admission = Admission(DeviceCapacity(512*MIB, 2))
        import json

        decode = json.loads
        def slow_decode(*args, **kwargs):
            result = decode(*args, **kwargs)
            time.sleep(1)
            return result

        with patch("runtime_probe.supervised_worker.json.loads", side_effect=slow_decode):
            receipt = supervise(fixture(16), admission=admission, profile=profile)
        self.assertEqual(receipt.status, "wall_budget")
        self.assertGreaterEqual(receipt.wall_seconds, 1)
        self.assertIsNone(receipt.result)
        self.assertEqual(admission.state, (0, 0))


class ConfiguredPressureTests(unittest.TestCase):
    def test_tightest_cgroup_ancestor_and_thermal_threshold_limit_os_headroom(self):
        from tempfile import TemporaryDirectory
        from .resource_profiles import linux_host_pressure

        with TemporaryDirectory() as directory:
            root = Path(directory)
            info = root / "meminfo"
            info.write_text("MemAvailable: 8388608 kB\n")
            parent = root / "parent"
            parent.mkdir()
            local = parent / "local"
            local.mkdir()
            for container, current, high, maximum in (
                (parent, 400*MIB, 640*MIB, 700*MIB),
                (local, 300*MIB, "max", 900*MIB),
            ):
                for field, value in (("current", current), ("high", high), ("max", maximum)):
                    (container / ("memory." + field)).write_text(f"{value}\n")
            sensor = root / "thermal"
            sensor.write_text("69000\n")
            args = dict(foreground_headroom_bytes=64*MIB, proc_meminfo=info,
                        cgroup_hierarchy=[local, parent], thermal_thresholds=[(sensor, 70000)])
            pressure = linux_host_pressure(**args)
            self.assertEqual(pressure.available_bytes, 240*MIB)
            self.assertIsNone(pressure.disallow(extra_bytes=176*MIB))
            self.assertEqual(pressure.disallow(extra_bytes=177*MIB), "memory_pressure")
            sensor.write_text("70000\n")
            self.assertEqual(linux_host_pressure(**args).disallow(extra_bytes=0), "thermal_pressure")
            (parent / "memory.high").unlink()
            with self.assertRaises(FileNotFoundError):
                linux_host_pressure(**args)

    def test_different_envelopes_cannot_weaken_active_same_profile_concurrency(self):
        from .resource_profiles import CapacityError

        standard = experimental_profiles()[ProfileName.STANDARD]
        strict = replace(standard, max_concurrent=1)
        admission = Admission(DeviceCapacity(512*MIB, 2))
        for active, pending in ((strict, standard), (standard, strict)):
            with admission.reserve(active):
                with self.assertRaises(CapacityError):
                    with admission.reserve(pending):
                        self.fail("looser envelope weakened an active profile")
        with admission.reserve(standard), admission.reserve(standard):
            self.assertEqual(admission.state, (2, 2 * standard.reserved_bytes))
        self.assertEqual(admission.state, (0, 0))
