"""Explicit Linux PROCESS_BOUNDARY probe for owner-pinned historical fixtures.

This is not exposed on any Dart, FFI, Pine, or worker request surface. It is an
offline resource experiment, not an OS security sandbox or Android admission.
"""
from dataclasses import dataclass
import json
import os
from pathlib import Path
import signal
import subprocess
import sys
from tempfile import TemporaryFile
from threading import Lock
from time import monotonic, sleep

from .offline_analysis_child import ARCHIVED_DIGEST, HISTORICAL_DIGEST, RESPONSE_BYTES
from .resource_profiles import (Admission, CapacityError, ProfileName, evaluate_graph,
                                experimental_profiles)
from .supervised_worker import _kill, _pressure_rejection, _reap, _resident_and_cpu
from .worker import unique_object

_EXPECTED = {
    "historical": dict(executed=10944, matched=180, digest=HISTORICAL_DIGEST,
                       cells=185017, references=53502),
    "archived": dict(executed=4608, matched=157, digest=ARCHIVED_DIGEST),
}
_PROFILE = experimental_profiles()[ProfileName.ANALYSIS]
_ENTRY = b"runtime_probe.offline_analysis_child"


@dataclass(frozen=True)
class Outcome:
    status: str
    wall_seconds: float
    cpu_seconds: float
    peak_rss_bytes: int
    observed_peak_rss_bytes: int
    exit_code: int | None = None


class Publication:
    """Latest-generation retirement and verify-before-publish in one lock."""

    def __init__(self):
        self._lock = Lock()
        self._generation = 0
        self._receipt = None

    def begin(self):
        with self._lock:
            self._generation += 1
            self._receipt = None
            return self._generation

    def current(self, generation):
        with self._lock:
            return type(generation) is int and 0 < generation == self._generation

    def publish(self, generation, receipt):
        with self._lock:
            if (type(generation) is not int or not 0 < generation == self._generation
                    or self._receipt is not None):
                return False
            self._receipt = dict(receipt)
            return True

    @property
    def receipt(self):
        with self._lock:
            return None if self._receipt is None else dict(self._receipt)


def _decode(raw, *, case, generation):
    if len(raw) > RESPONSE_BYTES or not raw.endswith(b"\n") or raw.count(b"\n") != 1:
        raise ValueError("incomplete or oversized envelope")
    envelope = json.loads(raw, object_pairs_hook=unique_object)
    if (type(envelope) is not dict or set(envelope) != {"case", "generation", "result", "peak_rss_bytes"}
            or envelope["case"] != case or type(envelope["generation"]) is not int
            or envelope["generation"] != generation or type(envelope["peak_rss_bytes"]) is not int
            or not 0 < envelope["peak_rss_bytes"] <= 2**63 - 1):
        raise ValueError("invalid response scope")
    result = envelope["result"]
    expected = _EXPECTED[case]
    if (type(result) is not dict or result.keys() != expected.keys()
            or any(type(result[k]) is not type(v) or result[k] != v for k, v in expected.items())
            or evaluate_graph(_PROFILE, logical_cells=result.get("cells", 0),
                              references=result.get("references", 0))):
        raise ValueError("incomplete or unverifiable result")
    return result, envelope["peak_rss_bytes"]


def _launch(case, directory, stdout, stderr):
    env = dict(PATH=os.defpath, LC_ALL="C.UTF-8", PYTHONDONTWRITEBYTECODE="1",
               PYTHONPATH=str(Path(__file__).resolve().parents[1]),
               PYTHONNOUSERSITE="1", OPENBLAS_NUM_THREADS="1")
    return subprocess.Popen(
        [sys.executable, "-s", "-m", _ENTRY.decode(), case,
         str(directory[0]), str(os.getpid()), str(_PROFILE.cpu_seconds), str(directory[1])],
        pass_fds=(directory[0],), cwd=Path(__file__).resolve().parents[1], env=env,
        stdin=subprocess.DEVNULL, stdout=stdout, stderr=stderr, start_new_session=True,
    )


def run(case, fixture_dir, *, admission, publication, generation, observe_pressure,
        cancelled=None):
    if not sys.platform.startswith("linux") or not Path("/proc/self/status").is_file():
        raise RuntimeError("Linux process accounting is required")
    if (type(case) is not str or case not in _EXPECTED or type(admission) is not Admission
            or type(publication) is not Publication or type(generation) is not int
            or generation <= 0 or not callable(observe_pressure)
            or (cancelled is not None and not callable(cancelled))):
        raise ValueError("explicit offline diagnostic admission and pressure observer required")

    start = monotonic()
    def control():
        if cancelled is not None and cancelled():
            return "cancelled"
        if not publication.current(generation):
            return "stale"
        if monotonic() - start > _PROFILE.wall_seconds:
            return "wall_budget"
        return None

    try:
        with admission.reserve(_PROFILE):
            denied = control() or _pressure_rejection(observe_pressure, extra_bytes=admission.state[1])
            if denied:
                return Outcome(denied, monotonic() - start, 0, 0, 0)
            try:
                directory = os.open(fixture_dir, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW)
            except OSError:
                return Outcome("fixture_unavailable", monotonic() - start, 0, 0, 0)
            try:
                return _run_owned(case, (directory, generation), start, publication,
                                  observe_pressure, control)
            finally:
                os.close(directory)
    except CapacityError:
        return Outcome("admission_denied", monotonic() - start, 0, 0, 0)


def _run_owned(case, lease, start, publication, observe_pressure, control, *,
               launch=None, decode=None, profile=None, entry=None):
    """Common transport for fixed host-only diagnostics, not a worker wire API."""
    launch = _launch if launch is None else launch
    decode = _decode if decode is None else decode
    profile = _PROFILE if profile is None else profile
    entry = _ENTRY if entry is None else entry
    with TemporaryFile() as stdout, TemporaryFile() as stderr:
        try:
            proc = launch(case, lease, stdout, stderr)
        except OSError:
            return Outcome("worker_unavailable", monotonic() - start, 0, 0, 0)
        ended = None
        observed_peak = 0
        next_pressure = monotonic() + .250
        try:
            while True:
                status = control()
                if status is None:
                    try:
                        rss, cpu = _resident_and_cpu(proc.pid, entry)
                        observed_peak = max(observed_peak, rss)
                        if rss > profile.worker_rss_bytes:
                            status = "rss_budget"
                        elif cpu >= profile.cpu_seconds:
                            status = "cpu_budget"
                    except (FileNotFoundError, ProcessLookupError):
                        pass
                    except (PermissionError, ValueError, IndexError):
                        status = "accounting_unavailable"
                if status is None and monotonic() >= next_pressure:
                    status = _pressure_rejection(observe_pressure, extra_bytes=0)
                    next_pressure = monotonic() + .250
                if status is not None:
                    break
                ended = _reap(proc, os.WNOHANG)
                if ended is not None:
                    break
                sleep(.020)
        finally:
            if ended is None:
                _kill(proc)
                ended = _reap(proc, 0)
        exit_code, usage = ended
        cpu = usage.ru_utime + usage.ru_stime
        peak = observed_peak
        status = status or control()
        if status is None:
            if cpu >= profile.cpu_seconds or exit_code == -signal.SIGXCPU:
                status = "cpu_budget"
            elif exit_code != 0:
                status = "worker_failed"
            else:
                stdout.seek(0)
                try:
                    result, child_peak = decode(stdout.read(RESPONSE_BYTES + 1),
                                                 case=case, generation=lease[1])
                    peak = max(observed_peak, child_peak)
                    if peak > profile.worker_rss_bytes:
                        status = "rss_budget"
                except (ValueError, RecursionError):
                    status = "invalid_response"
        if status is None:
            status = _pressure_rejection(observe_pressure, extra_bytes=0) or control()
        elapsed = monotonic() - start
        if status is None:
            verified = dict(**result, case=case, generation=lease[1], wall_seconds=elapsed,
                            cpu_seconds=cpu, peak_rss_bytes=peak, diagnostic_only=True)
            status = "verified" if publication.publish(lease[1], verified) else "stale"
        return Outcome(status, elapsed, cpu, peak, observed_peak, exit_code)


def _operator_cli():
    import argparse
    from dataclasses import asdict
    from .resource_profiles import DeviceCapacity, MIB, linux_host_pressure

    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument("case", choices=tuple(_EXPECTED))
    cli.add_argument("fixture_dir", type=Path)
    cli.add_argument("--available-mib", required=True, type=int,
                     help="operator's explicit reservation capacity, not the public app budget")
    cli.add_argument("--foreground-headroom-mib", required=True, type=int)
    cli.add_argument("--cgroup", action="append", type=Path, default=[],
                     help="optional configured cgroup v2 directory; repeat for visible ancestors")
    cli.add_argument("--thermal-sensor", action="append", nargs=2, default=[],
                     metavar=("PATH", "MAX_MILLICELSIUS"))
    args = cli.parse_args()
    if args.foreground_headroom_mib <= 0:
        cli.error("foreground headroom must be positive")
    try:
        temperature = tuple((Path(path), int(limit)) for path, limit in args.thermal_sensor)
        capacity = DeviceCapacity(args.available_mib * MIB, _PROFILE.max_concurrent)
    except ValueError:
        cli.error("invalid operator capacity or temperature threshold")

    # This is a cooperative, single supervisor experiment. See the topology
    # restrictions in the supervisor document before starting another CLI.
    pub = Publication()
    try:
        outcome = run(args.case, args.fixture_dir, admission=Admission(capacity),
                      publication=pub, generation=pub.begin(),
                      observe_pressure=lambda: linux_host_pressure(
                          foreground_headroom_bytes=args.foreground_headroom_mib * MIB,
                          cgroup_hierarchy=tuple(args.cgroup), thermal_thresholds=temperature,
                      ))
    except KeyboardInterrupt:
        return 130
    print(json.dumps({"outcome": asdict(outcome), "verified_receipt": pub.receipt},
                     allow_nan=False, sort_keys=True))
    return 0 if outcome.status == "verified" else 1


if __name__ == "__main__":
    raise SystemExit(_operator_cli())
