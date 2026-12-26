"""Fixed Forever-shaped process diagnostic using public synthetic state only.

The explicit Linux lab entrypoint never accepts Pine source, user fixture paths,
trades or settings. No application route, resource defaults, or quotas change.
"""
from dataclasses import replace
import json
import os
from pathlib import Path
import subprocess
import sys
from time import monotonic

from pine_collections import PineArray
from pine_graph import (DEFAULT_PERSISTENT_CELLS, MAX_PERSISTENT_CELLS,
                        PersistentGraphCellLimit, PineObject, object_ids)

from .offline_analysis import Outcome, Publication, _run_owned
from .offline_analysis_child import RESPONSE_BYTES, _arm, _peak
from .resource_profiles import (Admission, CapacityError, ProfileName,
                                experimental_profiles)
from .supervised_worker import _pressure_rejection
from .worker import unique_object

_ENTRY = b"runtime_probe.forever_synthetic_worker"
_PROFILE = experimental_profiles()[ProfileName.ANALYSIS]
_REJECTION = 33
_CASES = {
    "crossing": (100_096, 29_000, 3),
    "peak": (185_017, 53_502, 3),
    "overflow": (250_001, 60_002, 4),
}


def _graph(case):
    cells, references, base = _CASES[case]
    count = references - 2
    extra = cells - count * base - 1
    root = PineObject("Root", {})
    def members():
        for i in range(count):
            # Two slots share exactly the same root reference. A scalar field
            # varies cell density independently of reference identity.
            values = {"parent": root, "same_parent": root}
            if base == 4:
                values["retained"] = i
            if i < extra:
                values["extra"] = i
            yield PineObject("Pivot", values)
    bank = PineArray("Pivot", members(), lambda value: value.kind)
    root.fields["pivots"] = bank
    first = bank.values[0]
    assert first.fields["parent"] is first.fields["same_parent"] is root
    return root


def _compute(case):
    root = _graph(case)
    foreground_rejected = False
    try:
        object_ids([root], cell_budget=DEFAULT_PERSISTENT_CELLS)
    except PersistentGraphCellLimit:
        foreground_rejected = True
    stats = {}
    object_ids([root], cell_budget=MAX_PERSISTENT_CELLS, stats=stats)
    return dict(**stats, foreground_rejected=foreground_rejected)


def _expected(case):
    return dict(cells=_CASES[case][0], references=_CASES[case][1],
                foreground_rejected=True)


def _decode(raw, *, case, generation):
    if len(raw) > RESPONSE_BYTES or not raw.endswith(b"\n") or raw.count(b"\n") != 1:
        raise ValueError("incomplete or oversized result")
    obj = json.loads(raw, object_pairs_hook=unique_object)
    if (type(obj) is not dict or set(obj) != {"case", "generation", "result", "peak_rss_bytes"}
            or obj["case"] != case or type(obj["generation"]) is not int
            or obj["generation"] != generation or type(obj["peak_rss_bytes"]) is not int
            or not 0 < obj["peak_rss_bytes"] <= 2**63-1 or case == "overflow"):
        raise ValueError("incorrect result scope")
    result = obj["result"]
    expected = _expected(case)
    if (type(result) is not dict or result.keys() != expected.keys()
            or any(type(result[k]) is not type(v) or result[k] != v for k, v in expected.items())):
        raise ValueError("incorrect synthetic graph census")
    return dict(**result, synthetic_only=True), obj["peak_rss_bytes"]


def _launch(case, lease, stdout, stderr):
    root = Path(__file__).resolve().parents[1]
    return subprocess.Popen(
        [sys.executable, "-s", "-m", _ENTRY.decode(), "--internal-child", case, str(lease[1]),
         str(os.getpid())], start_new_session=True, cwd=root,
        env=dict(PATH=os.defpath, LC_ALL="C.UTF-8", PYTHONDONTWRITEBYTECODE="1",
                 PYTHONPATH=str(root), PYTHONNOUSERSITE="1"),
        stdin=subprocess.DEVNULL, stdout=stdout, stderr=stderr,
    )


def run(case, *, admission, publication, generation, observe_pressure, cancelled=None):
    """Run one deterministic profile witness, never a private or arbitrary job."""
    if not sys.platform.startswith("linux") or not Path("/proc/self/status").is_file():
        raise RuntimeError("Linux procfs required for the synthetic process witness")
    if (type(case) is not str or case not in _CASES or type(admission) is not Admission
            or type(publication) is not Publication or not publication.current(generation)
            or not callable(observe_pressure) or (cancelled is not None and not callable(cancelled))):
        raise ValueError("explicit synthetic admission and current generation required")
    start = monotonic()

    def control():
        if cancelled is not None and cancelled():
            return "cancelled"
        if not publication.current(generation):
            return "stale"
        if monotonic()-start > _PROFILE.wall_seconds:
            return "wall_budget"
        return None

    try:
        with admission.reserve(_PROFILE):
            denied = control() or _pressure_rejection(observe_pressure, extra_bytes=admission.state[1])
            if denied is not None:
                return Outcome(denied, monotonic()-start, 0, 0, 0)
            out = _run_owned(case, (None, generation), start, publication, observe_pressure,
                             control, launch=_launch, decode=_decode, profile=_PROFILE, entry=_ENTRY)
            if out.status == "worker_failed" and out.exit_code == _REJECTION:
                out = replace(out, status="logical_cell_budget")
            return out
    except CapacityError:
        return Outcome("admission_denied", monotonic()-start, 0, 0, 0)


def _child(case, generation, parent):
    _arm(parent, _PROFILE.cpu_seconds)
    try:
        result = _compute(case)
    except PersistentGraphCellLimit:
        return _REJECTION
    envelope = dict(case=case, generation=generation, result=result, peak_rss_bytes=_peak())
    raw = json.dumps(envelope, sort_keys=True, allow_nan=False).encode("ascii") + b"\n"
    if len(raw) > RESPONSE_BYTES:
        return 3
    sys.stdout.buffer.write(raw)
    return 0


if __name__ == "__main__":
    if len(sys.argv) == 5 and sys.argv[1] == "--internal-child" and sys.argv[2] in _CASES:
        raise SystemExit(_child(sys.argv[2], int(sys.argv[3]), int(sys.argv[4])))
    raise SystemExit("Use the explicit host-only test harness; this is not an application route.")
