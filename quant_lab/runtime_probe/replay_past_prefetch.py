"""Opt-in offline backward Replay prefetch experiment; no runtime registration.

Predict from two published navigational cursors only. Materialize an owned,
authenticated *earlier* state through the normal Replay path, then offer it
to the existing capped memory tier. No new state reaches the visible cursor
or Pine script, and no bar is evaluated by prefetch. The caller must serialize
this experiment with ordinary navigation on the owning worker.
"""
from __future__ import annotations

from dataclasses import dataclass
from time import perf_counter, process_time

from pine_replay_session import PineReplaySession, ReplayCancelled


@dataclass(frozen=True, slots=True)
class BackwardPrefetchReceipt:
    predicted: int | None
    anchor: int | None
    admitted: bool
    disk_rejections: int
    cpu_seconds: float
    wall_seconds: float


def predict(previous: int, current: int) -> int | None:
    if type(previous) is not int or type(current) is not int or previous <= current or current <= 1:
        return None
    distance = min(previous - current, 4096)
    return max(1, current - distance)


def prefetch_backward(session: PineReplaySession, previous: int, *, cancelled=None):
    if type(session) is not PineReplaySession or (cancelled is not None and not callable(cancelled)):
        raise ValueError("owned exact Replay session required")
    start, cpu = perf_counter(), process_time()
    published = session.cursor
    target = predict(previous, published)
    anchor, admitted, rejected = None, False, 0

    if (target is not None and session._durable is not None and session._position_valid
            and session._limit and session._cache_budget):
        if cancelled is not None and cancelled():
            raise ReplayCancelled("past Replay prefetch cancelled")
        restored, engines, rows, _, status = session._best(target, cancelled)
        tier, rejected = status
        if tier == "disk":
            # The index / _best path independently validates exact provenance,
            # authenticated bytes and restore position before returning engines.
            if not 0 < restored <= target < published:
                raise ValueError("prefetch must not expose or materialize an unpublished cursor")
            anchor = restored
            plan = session._checkpoints.copy()
            weights = session._checkpoint_weights.copy()
            session._checkpoint(anchor, engines, rows, plan, weights)
            admitted = anchor in plan
            if cancelled is not None and cancelled():
                raise ReplayCancelled("past Replay prefetch cancelled")
            if session.cursor != published or not session._position_valid:
                raise ValueError("prefetch publication context changed")
            if admitted:
                session._checkpoints, session._checkpoint_weights = plan, weights
    return BackwardPrefetchReceipt(target, anchor, admitted, rejected,
                                   process_time()-cpu, perf_counter()-start)
