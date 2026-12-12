"""Experimental host-only resource admission. Never changes Pine graph limits."""

from contextlib import contextmanager
from dataclasses import dataclass
from enum import Enum
from threading import Lock

from pine_graph import DEFAULT_PERSISTENT_CELLS, MAX_PERSISTENT_CELLS

MIB = 1024 ** 2
KIB = 1024


class CapacityError(RuntimeError):
    """Resource requests are rejected before work starts."""


class ProfileName(str, Enum):
    STANDARD = "standard"
    HEAVY = "heavy-indicator"
    ANALYSIS = "isolated-analysis"


@dataclass(frozen=True)
class ResourceEnvelope:
    """Host-authorized bounds, never accepted from script or wire fields."""
    name: ProfileName
    worker_rss_bytes: int
    cpu_seconds: int
    wall_seconds: int
    checkpoint_bytes: int
    logical_cells: int
    graph_references: int
    max_concurrent: int

    def __post_init__(self):
        if not isinstance(self.name, ProfileName):
            raise ValueError("expected known resource profile")
        for value in (self.worker_rss_bytes, self.cpu_seconds, self.wall_seconds,
                      self.logical_cells, self.graph_references, self.max_concurrent):
            if type(value) is not int or value <= 0:
                raise ValueError("resource bounds must be positive integers")
        if (type(self.checkpoint_bytes) is not int or self.checkpoint_bytes < 0
                or self.cpu_seconds > self.wall_seconds
                or self.logical_cells > MAX_PERSISTENT_CELLS
                or self.graph_references > self.logical_cells
                or self.max_concurrent > 16):
            raise ValueError("invalid experimental resource envelope")
        if self.name is not ProfileName.ANALYSIS and self.logical_cells > DEFAULT_PERSISTENT_CELLS:
            raise ValueError("non-analysis profiles cannot increase the application ceiling")

    @property
    def reserved_bytes(self):
        # Conservative additive reservation: owned checkpoint space may be
        # independent of worker RSS. It is not a claim of double physical use.
        return self.worker_rss_bytes + self.checkpoint_bytes


def experimental_profiles():
    """Lab calibration candidates, not production defaults or a script override.

    Only existing diagnostic hosts may use the analytical logical envelope.
    Device limits are checked separately even if a named profile exists.
    """
    cap = DEFAULT_PERSISTENT_CELLS
    return {
        ProfileName.STANDARD: ResourceEnvelope(ProfileName.STANDARD, 128*MIB, 30, 60, 32*MIB, cap, cap, 4),
        ProfileName.HEAVY: ResourceEnvelope(ProfileName.HEAVY, 256*MIB, 120, 240, 64*MIB, cap, cap, 2),
        ProfileName.ANALYSIS: ResourceEnvelope(ProfileName.ANALYSIS, 384*MIB, 1800, 3600, 64*MIB,
                                               MAX_PERSISTENT_CELLS, MAX_PERSISTENT_CELLS, 1),
    }


@dataclass(frozen=True)
class DeviceCapacity:
    available_bytes_for_pine: int
    max_workers: int

    def __post_init__(self):
        if (type(self.available_bytes_for_pine) is not int or self.available_bytes_for_pine <= 0
                or type(self.max_workers) is not int or not 1 <= self.max_workers <= 16):
            raise ValueError("explicit host capacity required")


@dataclass(frozen=True)
class HostPressure:
    """Fresh host-side observation; none of these fields come from Pine."""
    available_bytes: int
    foreground_headroom_bytes: int
    thermal_blocked: bool = False

    def __post_init__(self):
        if (type(self.available_bytes) is not int or self.available_bytes < 0
                or type(self.foreground_headroom_bytes) is not int
                or self.foreground_headroom_bytes < 0
                or type(self.thermal_blocked) is not bool):
            raise ValueError("invalid host pressure reading")

    def disallow(self, *, extra_bytes):
        if self.thermal_blocked:
            return "thermal_pressure"
        if self.available_bytes < self.foreground_headroom_bytes + extra_bytes:
            return "memory_pressure"
        return None


def linux_host_pressure(*, foreground_headroom_bytes, thermal_blocked=False,
                        proc_meminfo="/proc/meminfo", cgroup_hierarchy=(),
                        thermal_thresholds=()):
    """Read Linux MemAvailable, not MemFree and not a provisioned capacity.

    Owners may additionally pin the cgroup-v2 worker hierarchy (including
    visible ancestors) and readable thermal sensors plus thresholds. A tight
    cgroup may have far less headroom than the overall host. Missing requested
    readings are errors, never silently treated as available capacity.
    No hierarchy/thermal limits are inferred; Android must supply its own
    platform observation and safe foreground budget.
    """
    from pathlib import Path

    rows = [row.split() for row in Path(proc_meminfo).read_text().splitlines()
            if row.startswith("MemAvailable:")]
    if (len(rows) != 1 or len(rows[0]) != 3 or rows[0][2] != "kB"
            or not rows[0][1].isascii() or not rows[0][1].isdecimal()):
        raise ValueError("MemAvailable observation is invalid or unavailable")
    if (type(cgroup_hierarchy) not in (tuple, list) or len(cgroup_hierarchy) > 32
            or type(thermal_thresholds) not in (tuple, list) or len(thermal_thresholds) > 16
            or type(thermal_blocked) is not bool):
        raise ValueError("invalid pressure sensor configuration")

    def integer(path, *, allow_max=False, allow_signed=False):
        with path.open("r", encoding="ascii") as reading:
            raw = reading.read(64)
        value = raw.strip()
        if allow_max and value == "max":
            return None
        digits = value[1:] if allow_signed and value.startswith("-") else value
        if (len(raw) == 64 or not digits or not digits.isascii() or not digits.isdecimal()
                or len(digits) > 20):
            raise ValueError("invalid bounded pressure sensor reading")
        return int(value)

    available = int(rows[0][1]) * KIB
    for directory in cgroup_hierarchy:
        location = Path(directory)
        usage = integer(location / "memory.current")
        hard = integer(location / "memory.max", allow_max=True)
        throttled = integer(location / "memory.high", allow_max=True)
        limits = tuple(limit for limit in (hard, throttled) if limit is not None)
        if limits:
            available = min(available, max(0, min(limits) - usage))
    for sensor, ceiling in thermal_thresholds:
        if type(ceiling) is not int or not 0 < ceiling <= 150_000:
            raise ValueError("expected thermal threshold in millidegrees Celsius")
        millidegrees = integer(Path(sensor), allow_signed=True)
        if not -100_000 <= millidegrees <= 200_000:
            raise ValueError("thermal reading outside sensor range")
        thermal_blocked |= millidegrees >= ceiling
    return HostPressure(available, foreground_headroom_bytes, thermal_blocked)


class Admission:
    """One supervisor's shared, thread-safe reservations, not OS-wide accounting."""

    def __init__(self, capacity):
        if type(capacity) is not DeviceCapacity:
            raise ValueError("device capacity must be owner-configured")
        self.capacity = capacity
        self._workers = {}
        self._reserved = 0
        self._lock = Lock()

    @property
    def state(self):
        with self._lock:
            return sum(map(len, self._workers.values())), self._reserved

    @contextmanager
    def reserve(self, profile):
        if type(profile) is not ResourceEnvelope:
            raise ValueError("resource envelope required")
        key = profile.name
        with self._lock:
            active = self._workers.get(key, [])
            # Another caller using a looser envelope with the same name must
            # not weaken limits already promised to active workers.
            same_profile_cap = min([profile.max_concurrent, *active])
            if (sum(map(len, self._workers.values())) >= self.capacity.max_workers
                    or len(active) >= same_profile_cap
                    or self._reserved + profile.reserved_bytes > self.capacity.available_bytes_for_pine):
                raise CapacityError("insufficient configured worker or memory reservation")
            active.append(profile.max_concurrent)
            self._workers[key] = active
            self._reserved += profile.reserved_bytes
        try:
            yield
        finally:
            with self._lock:
                active = self._workers[key]
                active.remove(profile.max_concurrent)
                if not active:
                    del self._workers[key]
                self._reserved -= profile.reserved_bytes


def evaluate_graph(profile, *, logical_cells, references, checkpoint_bytes=0):
    """Classify measured host receipts without deleting state or re-counting aliases."""
    if type(profile) is not ResourceEnvelope:
        raise ValueError("resource envelope required")
    dimensions = (
        ("logical_cells", logical_cells, profile.logical_cells),
        ("graph_references", references, profile.graph_references),
        ("checkpoint_bytes", checkpoint_bytes, profile.checkpoint_bytes),
    )
    if any(type(actual) is not int or actual < 0 for _, actual, _ in dimensions):
        raise ValueError("metrics must be nonnegative integers")
    return tuple(name for name, actual, limit in dimensions if actual > limit)


def assess_workload(profile, capacity, *, logical_cells, references, checkpoint_bytes,
                    peak_rss_bytes, cpu_seconds, wall_seconds, active_slots=0,
                    active_reserved_bytes=0):
    """Audit one measured run plus existing reservations; never admit or rerun it.

    Results classify the supplied observations. A fit on a Linux host cannot
    establish fit on an unmeasured device. The caller must measure that device.
    """
    from math import isfinite

    if type(capacity) is not DeviceCapacity:
        raise ValueError("explicit measured-device capacity required")
    for count in (peak_rss_bytes, active_slots, active_reserved_bytes):
        if type(count) is not int or count < 0:
            raise ValueError("invalid workload counts")
    for seconds in (cpu_seconds, wall_seconds):
        if type(seconds) not in (int, float) or not isfinite(seconds) or seconds < 0:
            raise ValueError("invalid elapsed time")
    reasons = list(evaluate_graph(profile, logical_cells=logical_cells, references=references,
                                  checkpoint_bytes=checkpoint_bytes))
    dimensions = (
        ("worker_rss", peak_rss_bytes, profile.worker_rss_bytes),
        ("cpu_time", cpu_seconds, profile.cpu_seconds),
        ("wall_time", wall_seconds, profile.wall_seconds),
        ("device_workers", active_slots + 1, capacity.max_workers),
        ("device_reservation", active_reserved_bytes + profile.reserved_bytes,
         capacity.available_bytes_for_pine),
    )
    reasons.extend(name for name, observed, limit in dimensions if observed > limit)
    return tuple(reasons)
