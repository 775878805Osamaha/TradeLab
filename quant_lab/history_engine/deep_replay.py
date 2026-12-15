"""Bounded, candle-only Deep Replay above a selected read-only history source.

A UTC cutoff is a *closed-candle* boundary, not a license to mint a candle
or recompute a Pine script on a partial window. Script-state restoration stays
in the authenticated PineReplaySession and is intentionally not inferred here.
"""
from dataclasses import dataclass, field, replace
from typing import Any, Callable

from .schema import SeriesKey, _row


_MAX_VISIBLE_ROWS = 128
_MAX_UTC_MS = 253_402_300_799_999  # Last ms of year 9999.


class DeepReplayError(ValueError):
    """Closed public reasons; never include raw history, paths or exceptions."""


class DeepReplayCancelled(DeepReplayError):
    pass


def _time(value: int) -> int:
    if type(value) is not int or not 0 <= value <= _MAX_UTC_MS:
        raise DeepReplayError("invalid Replay UTC boundary")
    return value


def _visible_limit(limit: int) -> None:
    if type(limit) is not int or not 1 <= limit <= _MAX_VISIBLE_ROWS:
        raise DeepReplayError("invalid Replay visible page size")


def _poll(cancelled: Callable[[], bool] | None) -> None:
    if cancelled is not None and cancelled():
        raise DeepReplayCancelled("Replay lookup cancelled")


@dataclass(frozen=True, slots=True)
class DeepReplayWindow:
    requested_close_ms: int
    causal_cutoff_ms: int
    last_confirmed_close_ms: int | None
    # Tuples contain only validated source candles in the declared UTC prefix.
    rows: tuple[Any, ...]
    next_before_open_ms: int | None
    has_more_before: bool
    _context: object = field(repr=False, compare=False)

    @property
    def exact_close(self) -> bool:
        return self.last_confirmed_close_ms == self.requested_close_ms

    @property
    def outside_sealed_coverage(self) -> bool:
        return self.requested_close_ms != self.causal_cutoff_ms


class DeepReplayTimeline:
    """Keeps neither a full price prefix nor a timestamp array in memory.

    Constructed by the trusted host with one immutable SeriesKey and the
    admitted upper close boundary. Never accept a pathname, credential, source
    override, or app-supplied graph checkpoint from the Replay request.
    """

    __slots__ = ("_store", "_key", "_covered_through", "_context")

    def __init__(self, store, key, *, covered_through_ms: int):
        self._store = store
        self._key = key
        self._covered_through = _time(covered_through_ms)
        self._context = object()

    def seek(
        self,
        close_ms: int,
        *,
        limit: int = 128,
        before_open_ms: int | None = None,
        cancelled: Callable[[], bool] | None = None,
    ) -> DeepReplayWindow:
        """Return a bounded latest confirmed window, or an older exclusive page."""
        requested = _time(close_ms)
        cutoff = min(requested, self._covered_through)
        _visible_limit(limit)
        if before_open_ms is not None:
            _time(before_open_ms)
            if before_open_ms > cutoff:
                raise DeepReplayError("Replay page cursor exceeds causal cutoff")
        _poll(cancelled)
        try:
            query = dict(before_open_ms=before_open_ms, limit=limit, closed_at_ms=cutoff)
            checked_read = getattr(self._store, "read_page_checked", None)
            if cancelled is not None and checked_read is not None:
                page = checked_read(self._key, check_cancelled=lambda: _poll(cancelled), **query)
            else:
                page = self._store.read_page(self._key, **query)
            cursor = iter(page.rows)
            try:
                collected = []
                latest = first_open = None
                while True:
                    _poll(cancelled)
                    try:
                        row = next(cursor)
                    except StopIteration:
                        break
                    _poll(cancelled)
                    if len(collected) == limit:
                        raise DeepReplayError("invalid Replay page bounds")
                    opened, closed = self._validate_candle(row)
                    if (closed > cutoff or (before_open_ms is not None and opened >= before_open_ms)
                            or (latest is not None and opened < latest)):
                        raise DeepReplayError("Replay page failed closed-prefix validation")
                    if first_open is None:
                        first_open = opened
                    latest = closed
                    collected.append(row)
                rows = tuple(collected)
            finally:
                close_cursor = getattr(cursor, "close", None)
                if close_cursor is not None:
                    close_cursor()
            has_more, following = page.has_more, page.next_before_open_ms
        except DeepReplayError:
            raise
        except Exception:
            raise DeepReplayError("authoritative history page unavailable") from None
        _poll(cancelled)
        if type(has_more) is not bool or (has_more and len(rows) != limit):
            raise DeepReplayError("invalid Replay page bounds")
        if has_more and (not rows or type(following) is not int or following != first_open):
            raise DeepReplayError("invalid exclusive Replay paging cursor")
        # A store may provide the oldest-row cursor on its final page; never
        # expose a misleading continuation to callers if there is no next page.
        if not has_more and following is not None and (
                type(following) is not int or following != first_open):
            raise DeepReplayError("invalid exclusive Replay paging cursor")
        return DeepReplayWindow(
            requested, cutoff, latest, rows, following if has_more else None, has_more,
            self._context,
        )

    def previous(self, current: DeepReplayWindow, **options) -> DeepReplayWindow:
        """Rewind one real revealed bar, not one nominal interval in a gap."""
        self._check_context(current)
        if not current.rows:
            raise DeepReplayError("no prior revealed Replay position")
        opened, closed = self._bounds(current.rows[-1])
        if closed != current.last_confirmed_close_ms or closed > self._covered_through:
            raise DeepReplayError("invalid Replay rewind position")
        window = self.seek(opened, **options)
        before = options.get("before_open_ms")
        known = tuple(row for row in current.rows[:-1]
                      if before is None or self._bounds(row)[0] < before)
        if known and (not window.rows or window.rows[-1] != known[-1]):
            raise DeepReplayError("history changed during Replay step")
        self._verify_overlap(known, window.rows)
        _poll(options.get("cancelled"))
        return window

    def next(self, current: DeepReplayWindow, *, limit=128, cancelled=None):
        """Reveal exactly the following source candle, if covered; no fabricated bars."""
        self._check_context(current)
        _visible_limit(limit)
        if not current.rows:
            raise DeepReplayError("choose a confirmed Replay start before advancing")
        _opened, closed = self._bounds(current.rows[-1])
        if closed != current.last_confirmed_close_ms or closed > self._covered_through:
            raise DeepReplayError("invalid Replay advance position")
        if closed == self._covered_through:
            return None
        _poll(cancelled)
        try:
            query = dict(from_open_ms=closed, before_open_ms=None,
                         closed_at_ms=self._covered_through)
            checked = getattr(self._store, "iter_rows_checked", None)
            if cancelled is not None and callable(checked):
                stream = checked(self._key, check_cancelled=lambda: _poll(cancelled), **query)
            else:
                stream = self._store.iter_rows(self._key, **query)
            iterator = iter(stream)
            try:
                candidate = next(iterator, None)
            finally:
                close_iterator = getattr(iterator, "close", None)
                if close_iterator is not None:
                    close_iterator()
        except DeepReplayCancelled:
            raise
        except Exception:
            _poll(cancelled)
            raise DeepReplayError("authoritative history page unavailable") from None
        _poll(cancelled)
        if candidate is None:
            return None
        opened, next_close = self._validate_candle(candidate)
        if opened < closed or next_close > self._covered_through:
            raise DeepReplayError("Replay step failed closed-prefix validation")
        # Even a one-row display needs the last revealed candle as an
        # internal witness. Never let a reload revise or fill an already
        # observed interval while presenting it as the same running timeline.
        window = self.seek(next_close, limit=max(2, limit), cancelled=cancelled)
        anchor = current.rows[-1]
        if (not window.exact_close or len(window.rows) < 2
                or window.rows[-1] != candidate or window.rows[-2] != anchor):
            raise DeepReplayError("history changed during Replay step")
        self._verify_overlap(current.rows, window.rows[:-1])
        _poll(cancelled)
        if limit == 1:
            return replace(window, rows=(candidate,), has_more_before=True,
                           next_before_open_ms=opened)
        return window

    def _verify_overlap(self, prior, observed) -> None:
        if not prior or not observed:
            return
        common_open = max(self._bounds(prior[0])[0], self._bounds(observed[0])[0])
        before = tuple(row for row in prior if self._bounds(row)[0] >= common_open)
        after = tuple(row for row in observed if self._bounds(row)[0] >= common_open)
        if before != after:
            raise DeepReplayError("history changed during Replay step")

    def _check_context(self, current: DeepReplayWindow) -> None:
        if type(current) is not DeepReplayWindow or current._context is not self._context:
            raise DeepReplayError("Replay position belongs to another session")

    def _validate_candle(self, row) -> tuple[int, int]:
        # Canonical fixed-series adapters are required to preserve the exact
        # UTC grid and decimal OHLCV, even at the Replay presentation edge.
        if type(self._key) is SeriesKey:
            try:
                _row(row, self._key.timeframe_ms)
            except (ValueError, TypeError):
                raise DeepReplayError("invalid Replay series candle") from None
        return self._bounds(row)

    @staticmethod
    def _bounds(row) -> tuple[int, int]:
        try:
            opened, closed = _time(row.open_ms), _time(row.end_ms)
        except Exception:
            raise DeepReplayError("invalid Replay candle boundary") from None
        if closed <= opened:
            raise DeepReplayError("invalid Replay candle boundary")
        return opened, closed
