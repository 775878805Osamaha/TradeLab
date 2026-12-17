"""Restore real Pine state on a closed prefix of a trusted immutable archive.

No chart-page warm-up, provider fetch, future rows handed to Pine, or partial
publication. Compressed edge blocks are authenticated as a unit by SealedHistory.
"""
from decimal import DecimalException
from hashlib import sha256
from pathlib import Path
from time import monotonic
import json
import math
import re

from pine_feed_context import RequestContext
from pine_replay_checkpoint import capture, provenance, restore
from pine_replay_checkpoint_codec import CheckpointCancelled, CheckpointError
from pine_replay_checkpoint_segments import ReplayCheckpointSegmentStore
from pine_replay_checkpoint_store import ReplayCheckpointStore
from pine_replay_session import ReplayCancelled
from pine_runtime import PineRuntime
from runtime_probe.contract import MAX_MESSAGE, MAX_ROWS, MAX_SOURCE, encode, require, to_wire

from .schema import HistoryError
from .backtest import (BacktestScope, _backtest_price_parser, _bar,
                       _owned_history_iterator, _owned_history_lease, _price)

_REPLAY_KEY = "archive"
_VISIBLE_ROWS = 128
_SHA256 = re.compile(r"[0-9a-f]{64}\Z")
_CONTEXT_LIMIT = 4
_CACHE_ERRORS = (OSError, ValueError, TypeError, AttributeError, RecursionError, DecimalException)


def _json(data):
    return json.dumps(data, ensure_ascii=True, separators=(",", ":"), sort_keys=True,
                      allow_nan=False).encode("ascii")


def _commitment(history, first, end, series, timeframe, source, inputs, *, cancelled):
    # Existing engine fingerprint plus archive pin, true origin/end, source,
    # settings and independent adapter version. No old index is reinterpreted.
    config = [(_REPLAY_KEY, source, {
        "inputs": inputs,
        "statement_budget": 10_000,
        "symbol_mintick": history.symbol_mintick,
    })]
    engine = provenance((), config, series, timeframe, None, cancelled=cancelled)
    identity = [history.archive_sha256, first, end, history.timeframe_ms,
                history.closed_at_ms, engine, sha256(Path(__file__).read_bytes()).hexdigest()]
    return sha256(b"TradeLab sealed origin replay v1\0" + _json(identity)).hexdigest()


def _iter_bars(lease, first, end, period, check):
    if first == end:
        # An exact restored anchor already reached the target. Do not open
        # an empty provider range; nonempty reads still prove EOF below.
        check()
        return
    opening = first
    # An anchor-only or short visual-prefix scan does not need a cache.
    probe_at = first + 128 * period
    parse_price, cache_info = (_backtest_price_parser() if end >= probe_at
                               else (_price, None))
    with _owned_history_iterator(iter(lease.iter_rows(first, end))) as rows:
        while opening < end:
            check()
            row = next(rows, None)
            check()
            require(row is not None, "sealed Replay data is incomplete")
            bar = _bar(row, opening, period, parse_price=parse_price)
            require(bar.time_close <= end, "sealed Replay close exceeds the cursor")
            yield row, bar
            opening += period
            if cache_info is not None and opening == probe_at:
                sample = cache_info()
                cache_info = None
                if sample.hits < sample.misses:
                    parse_price = _price
        check()
        exhausted = object()
        trailing = next(rows, exhausted)
        check()
        require(trailing is exhausted, "sealed Replay lease returned a future row")


def execute_strategy_replay(history, request, *, checkpoint_store=None, cancelled=None,
                            validate_response=None):
    """Only a trusted worker can supply the mount, cache and cancellation."""
    begin = monotonic()

    def expired():
        return (monotonic() - begin >= history.wall_budget_seconds or
                (cancelled is not None and cancelled()))

    def check():
        if expired():
            raise ReplayCancelled("sealed Replay cancelled")

    scope = request["scope"]
    identity = {"provider": "binance", "venue": "spot", "symbol": history.symbol,
                "timeframe_ms": history.timeframe_ms}
    require(type(scope) is dict and scope.keys() == set(identity) | {"close_ms"} and
            all(type(scope[key]) is type(value) and scope[key] == value
                for key, value in identity.items()), "sealed Replay series not authorized")
    target = scope["close_ms"]
    require(type(target) is int and 0 < target <= history.closed_at_ms and
            target % history.timeframe_ms == 0, "invalid sealed Replay close")
    current_close = target
    stepping = "direction" in request
    confirming = "frame_sha256" in request
    reopening = request.get("command") == "deep_replay_reopen_latest"
    expected_frame = request.get("frame_sha256")
    if stepping:
        direction = request["direction"]
        require(type(direction) is str and direction in {"forward", "backward"},
                "invalid sealed Replay direction")
    if stepping or confirming or reopening:
        prior_pin = request.get("archive_sha256")
        require(type(prior_pin) is str and prior_pin == history.archive_sha256,
                "stale sealed Replay archive")
    source, inputs, persist = request["source"], request["inputs"], request["persist"]
    if reopening:
        require(persist is False, "sealed Replay reopen is read-only")
    if confirming:
        require(persist is True, "checkpoint confirmation requires persistence")
        require(type(expected_frame) is str and _SHA256.fullmatch(expected_frame),
                "invalid displayed sealed Replay frame digest")
    require(type(source) is str and 0 < len(source.encode("utf-8")) <= MAX_SOURCE,
            "invalid Replay source")
    require(type(inputs) is dict and len(inputs) <= 128, "invalid Replay inputs")
    # Seal job-local scalar settings before opening the history source.
    inputs = inputs.copy()
    require(len(inputs) <= 128 and all(
        type(k) is str and 0 < len(k) <= 256 and
        (type(v) in (str, bool, int) or type(v) is float and math.isfinite(v))
        for k, v in inputs.items()), "invalid Replay inputs")
    require(type(persist) is bool and (checkpoint_store is None or
            type(checkpoint_store) in (ReplayCheckpointStore, ReplayCheckpointSegmentStore)),
            "invalid sealed Replay checkpoint grant")
    require(not (persist or reopening) or checkpoint_store is not None, "sealed Replay checkpoint store unavailable")
    check()
    payload = None
    try:
        with _owned_history_lease(history.open_history(check)) as lease:
            first, end, period = lease.first_open_ms, lease.end_ms, history.timeframe_ms
            require(type(first) is int and type(end) is int and
                    0 <= first < target <= end <= history.closed_at_ms and first % period == end % period == 0,
                    "sealed Replay does not cover the requested close")
            if stepping:
                # The supplied close represents a real existing cursor in
                # this mount, not permission to enter from outside the range.
                BacktestScope("binance", history.symbol, period, first, target, end,
                              MAX_ROWS).expected_bars()
                target += period if direction == "forward" else -period
                require(first < target <= end, "no adjacent closed Replay candle")
            # Scope always starts at the verified immutable archive origin;
            # requests cannot substitute a last-128 or arbitrary warm-up cutoff.
            model = BacktestScope("binance", history.symbol, period, first, target, end, MAX_ROWS)
            cursor = model.expected_bars()
            ticker, timeframe = model.pine_symbol(), model.pine_timeframe()
            route = _commitment(history, first, end, ticker, timeframe, source, inputs, cancelled=expired)
            context = RequestContext("replay", session_id=route, panel_id="sealed-archive",
                                     chart_ticker_id=ticker)
            def seed():
                runtime = PineRuntime(
                    source, inputs=inputs, chart_symbol=ticker, chart_timeframe=timeframe,
                    chart_standard=True, allow_future=False, audit_strategy=True,
                    symbol_mintick=float(_price(history.symbol_mintick)), statement_budget=10_000,
                )
                require(runtime.broker is not None, "sealed strategy Replay requires a strategy")
                return ((_REPLAY_KEY, runtime),)

            # Admit an actual broker-backed script before reading an anchor
            # candle or opening a checkpoint. Never reuse a restore-mutated seed.
            pristine = seed()
            if stepping and direction == "backward":
                # Attest the displayed close only after job and strategy
                # admission, in the same lease. It must not enter the earlier
                # frame, influence its execution or be used as a cache anchor.
                _, = _iter_bars(lease, current_close-period, current_close, period, check)

            def take_seed():
                nonlocal pristine
                initial, pristine = pristine, None
                return initial if initial is not None else seed()

            engines, rows, anchor, anchor_candle = None, (), 0, None
            reopened_visible = None
            unavailable_visible = False
            if checkpoint_store is not None:
                try:
                    candidates = checkpoint_store.candidates(route, cursor, cancelled=expired,
                                                             limit=_CONTEXT_LIMIT)
                except CheckpointCancelled:
                    raise
                except _CACHE_ERRORS:
                    candidates = ()
                for saved in candidates:
                    check()
                    try:
                        require(type(saved) is int and 0 < saved <= cursor, "invalid sealed Replay anchor")
                        # The candidate may have been evicted after listing.
                        # Admit its authenticated payload before touching the
                        # corresponding archive block. Restore still requires
                        # the exact, independently verified anchor candle.
                        candidate = checkpoint_store.get(route, saved, cancelled=expired)
                        opening = first + (saved - 1) * period
                        item, = _iter_bars(lease, opening, opening + period, period, check)
                        restored_engines, restored_rows = restore(
                            candidate, saved, take_seed(), item[1], context=context, cancelled=expired)
                    except (CheckpointCancelled, ReplayCancelled):
                        raise
                    except _CACHE_ERRORS:
                        # Corrupt checkpoint is never a substitute for exact
                        # clean-origin evaluation (nor an excuse to skip data).
                        continue
                    if reopening:
                        # A valid graph and anchor alone do not qualify its
                        # chart result. Verify the bounded saved prefix before
                        # selecting the candidate, then reuse those exact rows.
                        prefix_start = max(first, opening + period - _VISIBLE_ROWS * period)
                        try:
                            prefix = [row for row, _ in _iter_bars(
                                lease, prefix_start, opening, period, check)]
                        except HistoryError as error:
                            if str(error) != "history_seal_corrupt_data":
                                raise
                            # This is a local block digest failure under an
                            # already authenticated manifest, not a new pin.
                            unavailable_visible = True
                            continue
                        reopened_visible = prefix + [item[0]]
                    engines, rows = restored_engines, restored_rows
                    anchor, anchor_candle = saved, item[0]
                    break
            if reopening:
                # A bookmark result is an actual restored checkpoint, never
                # an origin replay mislabeled as reopening.
                require(engines is not None,
                        "checkpoint visible history unavailable" if unavailable_visible
                        else "no verified sealed Replay checkpoint")
                cursor = anchor
                target = first + anchor * period
            if engines is None:
                engines = take_seed()
            runtime = engines[0][1]
            evaluated_from = first + anchor * period
            visible_from = max(first, target - _VISIBLE_ROWS * period)
            evaluated_visible = []
            for candle, bar in _iter_bars(lease, evaluated_from, target, period, check):
                if candle[0] >= visible_from:
                    evaluated_visible.append(candle)
                runtime.chart_meta["chart.right_visible_bar_time"] = bar.time
                tick = runtime.step(bar, mode="replay", dataset_last=bar.time_close == end,
                                    request_context=context)
                rows = ((_REPLAY_KEY, tick, runtime.last_strategy_receipt),)
            require(runtime.count == cursor and runtime.last_close == target and len(rows) == 1,
                    "unverified sealed Replay state")
            # Those evaluated rows just passed the same sealed, exact-range
            # iterator as the visible chart. Only the skipped portion before
            # a restored checkpoint needs an extra read.
            # Restore already authenticated and validated the anchor row from
            # this lease. Reuse it rather than decoding its block a second time.
            include_anchor = anchor_candle is not None and anchor_candle[0] >= visible_from
            earlier_end = anchor_candle[0] if include_anchor else evaluated_from
            if reopened_visible is not None:
                visible = reopened_visible
            else:
                visible = [] if earlier_end <= visible_from else [row for row, _ in _iter_bars(
                    lease, visible_from, earlier_end, period, check,
                )]
                if include_anchor:
                    visible.append(anchor_candle)
            visible.extend(evaluated_visible)
            require(len(visible) == min(cursor, _VISIBLE_ROWS), "unverified sealed Replay frame")
            frame = identity | {
                "cursor": cursor, "close_ms": target, "archive_sha256": history.archive_sha256,
                "source_sha256": sha256(source.encode("utf-8")).hexdigest(),
                "rows": to_wire(visible),
                "tick": to_wire(rows[0][1]),
                "strategy_step": to_wire(rows[0][2]),
            }
            frame["frame_sha256"] = sha256(_json(frame)).hexdigest()
            if confirming:
                require(frame["frame_sha256"] == expected_frame,
                        "displayed sealed Replay frame changed")
            frame["checkpoint_cursor"] = anchor or None
            frame["processed"] = cursor - anchor
            # Size the complete result before capturing or writing anything.
            # False is also the longer serialized outcome when a write fails.
            frame["checkpoint_saved"] = anchor == cursor
            if validate_response is not None:
                validate_response({"sealed_frame": frame})
            else:
                require(len(encode(frame)) <= MAX_MESSAGE, "sealed Replay frame too large")
            if persist and anchor != cursor:
                try:
                    payload = capture(cursor, engines, rows, cancelled=expired)
                except CheckpointCancelled:
                    raise
                except _CACHE_ERRORS:
                    # A valid frame may be intrinsically too large to cache.
                    payload = None
        # The trusted lease re-authenticates after reading, before any result
        # or checkpoint is published. No unverified partial result escapes.
        check()
        if payload is not None:
            try:
                frame["checkpoint_saved"] = checkpoint_store.put(route, cursor, payload, cancelled=expired) > 0
            except CheckpointCancelled:
                raise
            except _CACHE_ERRORS:
                frame["checkpoint_saved"] = False
        else:
            frame["checkpoint_saved"] = anchor == cursor
        check()
        return {"sealed_frame": frame}
    except CheckpointCancelled as exc:
        raise ReplayCancelled("sealed Replay cancelled") from exc
