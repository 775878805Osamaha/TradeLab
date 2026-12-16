"""Worker-only deep backtests using a trusted, exact closed-history lease.

A signed host must inject a prepared provider. The wire can pick an interval
within that provider's approved series; it cannot supply rows, paths, quotes,
authorization, a future data horizon, or larger resource limits.
"""
from contextlib import contextmanager
from dataclasses import asdict, dataclass, replace
from types import SimpleNamespace
from time import monotonic
import math
import re

from runtime_probe.contract import MAX_ROWS, MAX_SOURCE, require, to_wire

from .backtest import (BacktestCancelled, BacktestDeadline, BacktestScope,
                       _owned_history_iterator, _owned_history_lease, bounded_history_pages, run_backtest)

_IDENTITY = {"provider", "venue", "symbol", "timeframe_ms"}
_SHA256 = re.compile(r"[0-9a-f]{64}\Z")
_SYMBOL = re.compile(r"[A-Z0-9][A-Z0-9._-]{0,39}\Z")
WRITE_BATCH = 256
MAX_WALL_SECONDS = 120


@dataclass(frozen=True, slots=True)
class PreviewHistory:
    """Exact approved series with a context manager for the sealed data.

    `open_history(check)` verifies its independently pinned data before
    yielding a lease and checks it again before returning successfully.
    The lease is exposing only its own closed span, providing first_open_ms,
    end_ms, and iter_rows(start_ms,end_ms). Values are exact Decimal strings.
    """
    symbol: str
    timeframe_ms: int
    closed_at_ms: int
    archive_sha256: str
    open_history: object
    symbol_mintick: str
    wall_budget_seconds: int = MAX_WALL_SECONDS

    def __post_init__(self):
        require(type(self.symbol) is str and _SYMBOL.fullmatch(self.symbol)
                and type(self.timeframe_ms) is int and 0 < self.timeframe_ms < 2**53
                and type(self.closed_at_ms) is int and 0 < self.closed_at_ms < 2**53
                and type(self.symbol_mintick) is str and 0 < len(self.symbol_mintick) <= 96
                and type(self.wall_budget_seconds) is int and 1 <= self.wall_budget_seconds <= MAX_WALL_SECONDS
                and type(self.archive_sha256) is str and _SHA256.fullmatch(self.archive_sha256)
                and callable(self.open_history), "invalid trusted history authorization")

    @classmethod
    def from_sealed(cls, path, *, secret, series, manifest_sha256, closed_at_ms,
                    symbol_mintick, wall_budget_seconds=MAX_WALL_SECONDS):
        """Trusted host-only handoff, not a grant derived from IPC or a file."""
        from .schema import SeriesKey
        from .sealed import SealedHistory

        require(type(series) is SeriesKey and series.provider == "binance" and series.venue == "spot",
                "history market-session model unsupported")

        @contextmanager
        def opening(check):
            check()
            with SealedHistory(path, secret=secret, series=series,
                               expected_manifest_sha256=manifest_sha256, check_cancelled=check) as store:
                coverage = store.coverage
                require(coverage.manifest_sha256 == manifest_sha256 and coverage.gaps == 0
                        and coverage.row_count == (coverage.end_ms - coverage.first_open_ms) // series.timeframe_ms,
                        "sealed history lacks contiguous coverage")

                def rows(start, end):
                    return store.iter_rows(series, from_open_ms=start, before_open_ms=end,
                                           closed_at_ms=end, check_cancelled=check)

                yield SimpleNamespace(first_open_ms=coverage.first_open_ms, end_ms=coverage.end_ms,
                                      iter_rows=rows)
            check()
            # Repeat authenticated manifest verification before publication.
            # Each consumed compressed block was already checked before decoding.
            with SealedHistory(path, secret=secret, series=series,
                               expected_manifest_sha256=manifest_sha256, check_cancelled=check):
                check()

        return cls(series.symbol, series.timeframe_ms, closed_at_ms, manifest_sha256,
                   opening, symbol_mintick, wall_budget_seconds)

    def seek_strategy(self, request, *, checkpoint_store=None, cancelled=None, validate_response=None):
        from .strategy_replay import _iter_bars, execute_strategy_replay

        history = self
        if request.get("direction") == "backward":
            # Snapshot this command's cursor. The evaluator still owns scope,
            # pin, input and deadline admission, and creates the same route.
            scope = request["scope"]
            if type(scope) is dict and type(scope.get("close_ms")) is int:
                scope = scope.copy()
                request = request | {"scope": scope}
                current = scope["close_ms"]
                period = self.timeframe_ms

                @contextmanager
                def validate_current(check):
                    with _owned_history_lease(self.open_history(check)) as lease:
                        first, end = lease.first_open_ms, lease.end_ms
                        if (type(first) is int and type(end) is int and
                                0 <= first < current-period < current <= end <= self.closed_at_ms
                                and first % period == end % period == 0):
                            BacktestScope("binance", self.symbol, period, first,
                                          current, end, MAX_ROWS).expected_bars()
                            # This candle attests the displayed cursor only.
                            # Neither it nor its values enter the earlier frame.
                            _, = _iter_bars(lease, current-period, current, period, check)
                        yield lease

                history = replace(self, open_history=validate_current)
        return execute_strategy_replay(history, request, checkpoint_store=checkpoint_store,
                                       cancelled=cancelled, validate_response=validate_response)

    def execute(self, command, request, *, cancelled=None, processed=None, validate_response=None,
                pause_requested=None):
        start_time = monotonic()

        def interrupted():
            if cancelled is not None and cancelled():
                return True
            if monotonic() - start_time >= self.wall_budget_seconds:
                raise BacktestDeadline("history worker time budget exceeded")
            return False

        def check():
            if interrupted():
                raise BacktestCancelled("history worker cancelled; no result")

        check()
        scope = request["scope"]
        run = command == "deep_backtest_run"
        checkpoint_capability = command in {"deep_replay_checkpoint_capability", "deep_replay_reopen_capability"}
        require(type(scope) is dict and scope.keys() == _IDENTITY | ({"start_ms", "end_ms"} if run else set()),
                "invalid history scope")
        identity = {name: scope[name] for name in sorted(_IDENTITY)}
        require(type(scope["timeframe_ms"]) is int and identity == {
            "provider": "binance", "venue": "spot", "symbol": self.symbol,
            "timeframe_ms": self.timeframe_ms,
        }, "history series not authorized")
        if checkpoint_capability:
            require(request["archive_sha256"] == self.archive_sha256, "stale sealed Replay archive")
        if command == "deep_backtest_preflight":
            selection = request["selection"]
            require(type(selection) is dict and len(selection) <= 3, "invalid history horizon selection")
            selection = selection.copy()
        if run:
            start, end = scope["start_ms"], scope["end_ms"]
            bound = BacktestScope("binance", self.symbol, self.timeframe_ms, start, end, self.closed_at_ms,
                                  MAX_ROWS, self.symbol_mintick)
            bound.expected_bars()   # Never opens a store to bypass the per-job cap.
            source, inputs = request["source"], request["inputs"]
            require(type(source) is str and 0 < len(source.encode("utf-8")) <= MAX_SOURCE, "invalid source length")
            require(type(inputs) is dict and len(inputs) <= 128, "expected scalar input overrides")
            # Seal job-local scalar settings before opening the history source.
            inputs = inputs.copy()
            require(len(inputs) <= 128 and all(
                type(k) is str and 0 < len(k) <= 256 and
                (type(v) in (str, bool, int) or type(v) is float and math.isfinite(v)) for k,v in inputs.items()),
                "expected scalar input overrides")
        with _owned_history_lease(self.open_history(check)) as lease:
            first, last = lease.first_open_ms, lease.end_ms
            require(type(first) is int and type(last) is int and 0 <= first < last <= self.closed_at_ms
                    and first % self.timeframe_ms == last % self.timeframe_ms == 0, "invalid sealed history range")
            if checkpoint_capability:
                field = ("checkpoint_reopen" if command == "deep_replay_reopen_capability"
                         else "checkpoint_confirmation")
                result = {field: identity | {"archive_sha256": self.archive_sha256, "schema": 1}}
            elif command == "deep_backtest_preflight":
                from .long_run_plan import preflight_mounted_horizon
                window = preflight_mounted_horizon(
                    first_ms=first, end_ms=last, timeframe_ms=self.timeframe_ms, selection=selection)
                # Admit the Pine timeframe model as run() would, without opening a cursor.
                BacktestScope("binance", self.symbol, self.timeframe_ms,
                              window["start_ms"], window["end_ms"],
                              self.closed_at_ms, MAX_ROWS).pine_timeframe()
                result = {"preflight": identity | window | {"archive_sha256": self.archive_sha256}}
            elif not run:
                result = {"coverage": identity | {"first_open_ms": first, "end_ms": last,
                                                  "rows": (last-first)//self.timeframe_ms,
                                                  "max_run_bars": MAX_ROWS, "archive_sha256": self.archive_sha256}}
            else:
                require(first <= start < end <= last, "requested range not covered by committed history")
                equity, drawdown, monthly = [], [], []
                with _owned_history_iterator(iter(lease.iter_rows(start, end))) as rows:
                    receipt = run_backtest(source, bound, bounded_history_pages(rows, WRITE_BATCH),
                                           inputs=inputs, cancelled=interrupted, collect_equity=equity,
                                           collect_drawdown=drawdown, collect_monthly_risk=monthly,
                                           compact_ledger=True, processed=processed,
                                           pause_requested=pause_requested)
                summary = asdict(receipt)
                del summary["scope"]
                summary["processed"] = summary.pop("bars")
                summary["equity_curve"] = [
                    {"open_ms": opened, "equity": value, "drawdown": loss}
                    for (opened, value), loss in zip(equity, drawdown, strict=True)
                ]
                if monthly:
                    summary["monthly_risk"] = asdict(monthly[0])
                summary["sha256"] = summary.pop("strategy_sha256")
                result = {"receipt": identity | to_wire(summary) | {
                    "start_ms": start, "end_ms": end, "archive_sha256": self.archive_sha256}}
        check()  # Lease final verification precedes response admission.
        if validate_response is not None:
            validate_response(result)
            check()  # Encoding is part of the same cancellation and deadline budget.
        return result
