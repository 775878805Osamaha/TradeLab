"""Experimental Linux offline Pine process supervisor, not a security sandbox.

Only the existing Pine wire interpreter runs in the child; no arbitrary command
or caller-selected modules. Reject incomplete/oversized responses atomically.
The application service and all graph and statement caps remain unchanged.
"""

from dataclasses import dataclass
import json
import os
from pathlib import Path
import signal
import subprocess
import sys
from tempfile import TemporaryFile
from time import monotonic, sleep

from .contract import MAX_MESSAGE, encode
from .resource_profiles import Admission, HostPressure, ProfileName, ResourceEnvelope
from .worker import unique_object


@dataclass(frozen=True)
class WorkerReceipt:
    status: str
    wall_seconds: float
    cpu_seconds: float
    observed_peak_rss_bytes: int
    process_peak_rss_bytes: int
    wait4_lifetime_peak_rss_bytes: int
    profile: str
    exit_code: int | None
    result: dict | None


def _resident_and_cpu(pid, marker=b"runtime_probe.worker"):
    # comm is parenthesized and may contain spaces or closing parentheses.
    root = Path(f"/proc/{pid}")
    # Do not charge the parent's fork image to the newly exec'd Pine worker.
    if marker not in (root / "cmdline").read_bytes().split(b"\0"):
        return 0, 0
    stat = (root / "stat").read_text()
    f = stat[stat.rindex(")") + 2:].split()
    return (
        int(f[21]) * os.sysconf("SC_PAGE_SIZE"),
        (int(f[11]) + int(f[12])) / os.sysconf("SC_CLK_TCK"),
    )


def _reap(process, flags):
    pid, code, usage = os.wait4(process.pid, flags)
    if not pid:
        return None
    process.returncode = os.waitstatus_to_exitcode(code)
    return process.returncode, usage


def _kill(process):
    try:
        os.killpg(process.pid, signal.SIGKILL)
    except ProcessLookupError:
        pass


def _pressure_rejection(observe, *, extra_bytes):
    try:
        reading = observe()
        if type(reading) is not HostPressure:
            return "pressure_unavailable"
        return reading.disallow(extra_bytes=extra_bytes)
    except (OSError, ValueError):
        return "pressure_unavailable"


def supervise(request, *, admission, profile, cancelled=None, poll_interval=.010,
              observe_pressure=None, pressure_interval=.250):
    if not sys.platform.startswith("linux") or not Path("/proc/self/stat").is_file():
        raise RuntimeError("experimental supervisor requires a Linux procfs host")
    if (type(admission) is not Admission or type(profile) is not ResourceEnvelope
            or type(poll_interval) not in (int, float) or not .002 <= poll_interval <= .1
            or cancelled is not None and not callable(cancelled)
            or observe_pressure is not None and not callable(observe_pressure)
            or type(pressure_interval) not in (float, int)
            or not .010 <= pressure_interval <= 2.0):
        raise ValueError("explicit admission and bounded polling required")
    # A larger graph envelope can only classify an existing *trusted* offline
    # diagnostic receipt. It cannot admit larger IR graphs through the wire.
    if profile.name is ProfileName.ANALYSIS:
        raise ValueError("isolated analysis graph envelope is audit-only; wire ceiling is unchanged")
    if type(request) is not dict:
        raise ValueError("expected Pine wire request")
    frame = encode(request)
    if len(frame) > MAX_MESSAGE:
        raise ValueError("wire request exceeds size limit")
    with admission.reserve(profile), TemporaryFile() as stdin, TemporaryFile() as stdout, TemporaryFile() as err:
        start = monotonic()
        if cancelled is not None and cancelled():
            return WorkerReceipt("cancelled", 0, 0, 0, 0, 0, profile.name.value, None, None)
        if observe_pressure is not None:
            # Include pending reservations of concurrent requests; on a live
            # worker the OS's available sample already reflects actual use.
            denied = _pressure_rejection(observe_pressure, extra_bytes=admission.state[1])
            if denied is not None:
                return WorkerReceipt(denied, monotonic()-start, 0, 0, 0, 0,
                                     profile.name.value, None, None)
        stdin.write(frame + b"\n")
        stdin.seek(0)
        env = {
            "PATH": os.defpath, "LC_ALL": "C.UTF-8", "PYTHONDONTWRITEBYTECODE": "1",
            "PYTHONPATH": str(Path(__file__).resolve().parents[1]), "PYTHONNOUSERSITE": "1",
            "TRADELAB_RESOURCE_PEAK": "1",
        }
        proc = subprocess.Popen(
            [sys.executable, "-m", "runtime_probe.supervised_child", str(profile.cpu_seconds),
             str(MAX_MESSAGE + 128), str(os.getpid())],
            stdin=stdin, stdout=stdout, stderr=err, env=env, start_new_session=True,
        )
        status = "ok"
        observed = 0
        ended = None
        next_pressure = monotonic() + pressure_interval
        try:
            while ended is None:
                if cancelled is not None and cancelled():
                    status = "cancelled"
                elif monotonic() - start > profile.wall_seconds:
                    status = "wall_budget"
                else:
                    try:
                        rss, cpu = _resident_and_cpu(proc.pid)
                        observed = max(observed, rss)
                        if rss > profile.worker_rss_bytes:
                            status = "rss_budget"
                        elif cpu > profile.cpu_seconds:
                            status = "cpu_budget"
                    except FileNotFoundError:
                        pass
                if status == "ok" and observe_pressure is not None and monotonic() >= next_pressure:
                    status = _pressure_rejection(observe_pressure, extra_bytes=0) or "ok"
                    next_pressure = monotonic() + pressure_interval
                if status != "ok":
                    _kill(proc)
                    ended = _reap(proc, 0)
                    break
                ended = _reap(proc, os.WNOHANG)
                if ended is None:
                    sleep(poll_interval)
        finally:
            if ended is None:
                _kill(proc)
                _reap(proc, 0)
        exit_code, usage = ended
        elapsed = monotonic() - start
        cpu = usage.ru_utime + usage.ru_stime
        inherited_peak = usage.ru_maxrss * 1024  # may include the pre-exec fork image
        peak = observed
        # A cancel observed before publication wins over a computed result.
        if status == "ok":
            if cancelled is not None and cancelled():
                status = "cancelled"
            elif elapsed > profile.wall_seconds:
                status = "wall_budget"
            elif cpu > profile.cpu_seconds:
                status = "cpu_budget"
            elif exit_code != 0:
                status = "worker_failed"
        result = None
        if status == "ok":
            stdout.seek(0)
            raw = stdout.read(MAX_MESSAGE + 129)
            try:
                if (len(raw) > MAX_MESSAGE + 128 or not raw.endswith(b"\n")
                        or raw.count(b"\n") != 1):
                    raise ValueError("invalid result frame")
                result = json.loads(raw, object_pairs_hook=unique_object)
                if type(result) is not dict or type(result.get("ok")) is not bool:
                    raise ValueError("missing result indicator")
                vm_peak = result.pop("host_vm_peak_rss_kib", None)
                if type(vm_peak) is not int or vm_peak <= 0:
                    raise ValueError("missing post-exec worker peak")
                peak = max(observed, vm_peak * 1024)
                if peak > profile.worker_rss_bytes:
                    status = "rss_budget"
                    result = None
            except (ValueError, RecursionError):
                result = None
                status = "invalid_response"
        # Recheck after decoding and immediately before publication. A full
        # result generated just as pressure or cancellation arrives is dropped.
        if status == "ok" and observe_pressure is not None:
            denied = _pressure_rejection(observe_pressure, extra_bytes=0)
            if denied is not None:
                status, result = denied, None
        if status == "ok" and cancelled is not None and cancelled():
            status, result = "cancelled", None
        elapsed = monotonic() - start
        if status == "ok" and elapsed > profile.wall_seconds:
            status, result = "wall_budget", None
        return WorkerReceipt(status, elapsed, cpu, observed, peak, inherited_peak,
                             profile.name.value, exit_code, result)
