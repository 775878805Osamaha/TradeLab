"""Non-executing horizon planner; its output never grants a runnable job."""
from calendar import monthrange
from dataclasses import dataclass, field
from datetime import datetime, timedelta, timezone

from runtime_probe.contract import MAX_ROWS

from .preview import MAX_WALL_SECONDS
from .sealed import CHUNK_ROWS, FILE_LIMIT as SEALED_FILE_BYTES

UTC = timezone.utc
EPOCH = datetime(1970, 1, 1, tzinfo=UTC)
HORIZONS = (1, 2, 5, 10, "all")
_MONTH_HORIZONS = {"1m": 1, "3m": 3, "6m": 6}
_SUPPORTED_HORIZONS = (*HORIZONS, *_MONTH_HORIZONS, "custom")
# Flutter PineEmbeddedReplay defaults to 15s and rejects values above 45s.
EMBEDDED_DEFAULT_SECONDS = 15
EMBEDDED_MAX_SECONDS = 45
# Existing single BTCUSDT 2025 1m Linux witness. Integer ceilings of the
# measured 418.388361 CPU s / 420.765361 wall s, retaining milliseconds.
LINUX_REFERENCE_BARS = 525_600
LINUX_REFERENCE_CPU_MS = 418_389
LINUX_REFERENCE_WALL_MS = 420_766
PLANNING_HEADROOM_PERCENT = 25
SEALED_MAX_BLOCKS = 8_192
MAX_REVIEWED_SPANS = 8_192


def _ceil_div(numerator, denominator):
    return (numerator + denominator - 1) // denominator


def _ticks(instant):
    if (type(instant) is not datetime or instant.tzinfo != UTC
            or instant < EPOCH or instant.microsecond % 1000):
        raise ValueError("expected a UTC millisecond boundary")
    delta = instant - EPOCH
    return delta.days * 86_400_000 + delta.seconds * 1000 + delta.microseconds // 1000


def _calendar_start(end, months):
    year, zero_month = divmod(end.year * 12 + end.month - 1 - months, 12)
    if year < 1970:
        raise ValueError("requested start predates the UTC epoch")
    month = zero_month + 1
    return end.replace(year=year, month=month, day=min(end.day, monthrange(year, month)[1]))


@dataclass(frozen=True, slots=True)
class HorizonPlan:
    horizon: int | str
    start_utc: datetime
    end_utc: datetime
    timeframe_ms: int
    grid_bars: int
    rows_in_archive_envelope: int
    reviewed_rows: int | None
    missing_or_unverified_rows: int | None
    active_bar_limit: int
    exceeds_active_bar_limit: bool
    nominal_block_count: int
    minimum_shards_by_block_count: int
    current_per_sealed_file_bytes: int
    linux_reference_cpu_ms: int
    linux_reference_wall_ms: int
    linux_projection_cpu_ms: int
    linux_projection_wall_ms: int
    proposal_cpu_with_margin_seconds: int
    proposal_wall_with_margin_seconds: int
    required_rows_per_second_at_max_transport: int
    embedded_default_seconds: int
    embedded_max_seconds: int
    existing_worker_wall_ceiling_seconds: int
    # These are invariant facts, not flags accepted from a request.
    long_run_enabled: bool = field(default=False, init=False)
    android_time_qualified: bool = field(default=False, init=False)


def plan_horizons(*, archive_first_utc, archive_end_utc, timeframe_ms,
                  selected_end_utc=None, reviewed_spans=None, horizons=HORIZONS,
                  custom_start_utc=None):
    """Estimate exact selected closed windows without granting execution.

    Defaults to 1/2/5/10 years and all available history. Callers can request
    only relevant choices, including 1m/3m/6m (calendar months) and custom.

    All bounds are exclusive at end. The calendar preserves UTC time and
    clamps the day only when it does not exist in the start month. If an
    exact requested boundary is not on the timeframe grid, reject rather than
    shifting the test. 'all' begins at archive_first; calendar periods never
    get shortened to the available archive. reviewed_spans is optional
    coverage metadata, not a provenance proof. To represent gaps, give only
    reviewed contiguous spans; never bridge gaps with placeholder rows.
    """
    if type(timeframe_ms) is not int or timeframe_ms < 1000 or timeframe_ms % 1000:
        raise ValueError("expected an exact whole-second timeframe")
    first, last = _ticks(archive_first_utc), _ticks(archive_end_utc)
    end_utc = archive_end_utc if selected_end_utc is None else selected_end_utc
    end = _ticks(end_utc)
    if not first < end <= last or any(t % timeframe_ms for t in (first, last, end)):
        raise ValueError("invalid aligned archive/end interval")
    if (type(horizons) is not tuple or not 1 <= len(horizons) <= len(_SUPPORTED_HORIZONS)
            or any(type(h) not in (int, str) or h not in _SUPPORTED_HORIZONS for h in horizons)
            or len(set(horizons)) != len(horizons)):
        raise ValueError("invalid horizon selection")
    if ("custom" in horizons) != (custom_start_utc is not None):
        raise ValueError("custom start requires exactly one custom horizon")
    spans = None
    if reviewed_spans is not None:
        spans = []
        previous = first
        for span in reviewed_spans:
            if len(spans) == MAX_REVIEWED_SPANS:
                raise ValueError("reviewed span metadata exceeds planner bound")
            if type(span) is not tuple or len(span) != 2:
                raise ValueError("expected a pair of UTC bounds per span")
            lo, hi = map(_ticks, span)
            if not previous <= lo < hi <= last or lo % timeframe_ms or hi % timeframe_ms:
                raise ValueError("invalid, overlapping or unordered reviewed spans")
            spans.append((lo, hi))
            previous = hi

    output = []
    for horizon in horizons:
        if horizon == "all":
            start_utc = archive_first_utc
        elif horizon == "custom":
            start_utc = custom_start_utc
        else:
            months = horizon * 12 if type(horizon) is int else _MONTH_HORIZONS[horizon]
            start_utc = _calendar_start(end_utc, months)
        start = _ticks(start_utc)
        if start >= end or start % timeframe_ms:
            raise ValueError("invalid aligned horizon start")
        rows = (end - start) // timeframe_ms
        envelope_rows = (end - max(first, start)) // timeframe_ms
        reviewed = None if spans is None else sum(
            max(0, min(end, hi) - max(start, lo)) // timeframe_ms for lo, hi in spans
        )
        cpu = _ceil_div(rows * LINUX_REFERENCE_CPU_MS, LINUX_REFERENCE_BARS)
        wall = _ceil_div(rows * LINUX_REFERENCE_WALL_MS, LINUX_REFERENCE_BARS)
        blocks = _ceil_div(rows, CHUNK_ROWS)
        output.append(HorizonPlan(
            horizon, start_utc, end_utc, timeframe_ms, rows,
            envelope_rows, reviewed, None if reviewed is None else rows - reviewed,
            MAX_ROWS, rows > MAX_ROWS, blocks, _ceil_div(blocks, SEALED_MAX_BLOCKS),
            SEALED_FILE_BYTES, LINUX_REFERENCE_CPU_MS, LINUX_REFERENCE_WALL_MS, cpu, wall,
            _ceil_div(cpu * (100 + PLANNING_HEADROOM_PERCENT), 100_000),
            _ceil_div(wall * (100 + PLANNING_HEADROOM_PERCENT), 100_000),
            _ceil_div(rows, EMBEDDED_MAX_SECONDS), EMBEDDED_DEFAULT_SECONDS,
            EMBEDDED_MAX_SECONDS, MAX_WALL_SECONDS,
        ))
    return tuple(output)

def preflight_mounted_horizon(*, first_ms, end_ms, timeframe_ms, selection):
    """Explain exact window blockers from the current authenticated archive envelope.

    The caller must provide a contiguous authenticated lease. This metadata
    check does not verify candle payloads or grant execution: run still
    authenticates consumed data and enforces its own wall and bar limits.
    """
    if type(selection) is not dict or type(selection.get("horizon")) not in (str, int):
        raise ValueError("invalid history horizon selection")
    horizon = selection["horizon"]
    fields = {"horizon", "end_ms"} | ({"start_ms"} if horizon == "custom" else set())
    if (horizon not in _SUPPORTED_HORIZONS or not selection.keys() <= fields
            or (horizon == "custom" and "start_ms" not in selection)):
        raise ValueError("invalid history horizon selection")

    def moment(ms):
        if type(ms) is not int or not 0 <= ms < 2**53:
            raise ValueError("invalid history horizon timestamp")
        try:
            return EPOCH + timedelta(milliseconds=ms)
        except OverflowError as exc:
            raise ValueError("invalid history horizon timestamp") from exc

    first, last = moment(first_ms), moment(end_ms)
    plan, = plan_horizons(
        archive_first_utc=first, archive_end_utc=last, timeframe_ms=timeframe_ms,
        selected_end_utc=moment(selection.get("end_ms", end_ms)), horizons=(horizon,),
        custom_start_utc=moment(selection["start_ms"]) if horizon == "custom" else None,
    )
    # Attribute counts to the authenticated envelope, never to a candle-content scan.
    blocked = []
    if plan.exceeds_active_bar_limit:
        blocked.append("bar_budget")
    uncovered = plan.grid_bars - plan.rows_in_archive_envelope
    if uncovered:
        blocked.append("archive_coverage")
    return {
        "horizon": horizon,
        "start_ms": _ticks(plan.start_utc), "end_ms": _ticks(plan.end_utc),
        "bars": plan.grid_bars, "covered_bars": plan.rows_in_archive_envelope,
        "uncovered_bars": uncovered, "max_run_bars": plan.active_bar_limit,
        "blocked_by": blocked,
    }
