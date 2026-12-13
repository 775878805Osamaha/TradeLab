"""Source-only closed history backtest. Not a Preview transport or data importer."""
from __future__ import annotations

from collections.abc import Callable, Iterable, Mapping
from dataclasses import dataclass, fields, is_dataclass
from decimal import Decimal
from hashlib import sha256
import json
import re

from pine_runtime import Bar, PineRuntime, number, valid_bar

MAX_PARTITION_ROWS = 4096
_DECIMAL = re.compile(r"-?(?:0|[1-9][0-9]*)(?:\.[0-9]+)?\Z")


class BacktestError(ValueError):
    pass


class BacktestCancelled(BacktestError):
    pass


@dataclass(frozen=True, slots=True)
class BacktestScope:
    """An exact [start, end) continuous UTC grid with a caller budget.

    No filling gaps, market sessions, synthetic volume or supplemental feeds.
    """
    provider: str
    symbol: str
    timeframe_ms: int
    start_ms: int
    end_ms: int
    closed_at_ms: int
    max_bars: int
    symbol_mintick: str | None = None

    def pine_timeframe(self):
        seconds = self.timeframe_ms // 1000
        if seconds in {1, 5, 10, 15, 30, 45}:
            return f"{seconds}S"
        if seconds % 86400 == 0 and 1 <= seconds // 86400 <= 365:
            return f"{seconds // 86400}D"
        if seconds % 60 == 0 and 1 <= seconds // 60 < 1440:
            return str(seconds // 60)
        raise BacktestError("unsupported fixed Pine timeframe")

    def expected_bars(self):
        for token in (self.provider, self.symbol):
            if not isinstance(token, str) or not token.strip() or len(token) > 96:
                raise BacktestError("invalid series identity")
        if (any(type(value) is not int for value in (
                self.timeframe_ms, self.start_ms, self.end_ms, self.closed_at_ms,
                self.max_bars))
                or self.timeframe_ms < 1000 or self.timeframe_ms % 1000
                or not 0 <= self.start_ms < self.end_ms <= self.closed_at_ms < 2**63
                or self.start_ms % self.timeframe_ms or self.end_ms % self.timeframe_ms
                or self.max_bars < 1):
            raise BacktestError("invalid closed history scope")
        count = (self.end_ms - self.start_ms) // self.timeframe_ms
        if count > self.max_bars:
            raise BacktestError("history exceeds the approved job bar budget")
        return count


@dataclass(frozen=True, slots=True)
class BacktestReceipt:
    scope: BacktestScope
    bars: int
    source_sha256: str
    input_sha256: str
    market_sha256: str
    strategy_sha256: str
    fills: int
    closed_trades: int
    final_equity: Decimal
    final_net_profit: Decimal
    final_open_profit: Decimal
    max_drawdown: Decimal


def _digest(digest, value):
    digest.update(json.dumps(value, ensure_ascii=True, allow_nan=False,
                             sort_keys=True, default=_encode).encode("ascii"))
    digest.update(b"\n")


def _encode(value):
    if isinstance(value, Decimal):
        return {"decimal": str(value)}
    if is_dataclass(value) and not isinstance(value, type):
        return {"type": type(value).__name__,
                "fields": {f.name: getattr(value, f.name) for f in fields(value)}}
    raise TypeError(f"unsupported backtest receipt type: {type(value).__name__}")


def _price(value):
    if not isinstance(value, str) or len(value) > 96 or not _DECIMAL.fullmatch(value):
        raise BacktestError("invalid historical decimal field")
    return Decimal(value)


def _bar(row, expected_open, period):
    if not isinstance(row, tuple) or len(row) != 7:
        raise BacktestError("invalid historical candle shape")
    opened, ended, *fields = row
    if (type(opened) is not int or type(ended) is not int
            or opened != expected_open or ended != opened + period):
        raise BacktestError("historical candle gap, overlap or out of range")
    if fields[-1] is None:
        raise BacktestError("history has unavailable volume; no synthetic volume permitted")
    exact = tuple(map(_price, fields))
    o, h, l, c, v = exact
    if not 0 < l <= min(o, c) <= max(o, c) <= h or v < 0:
        raise BacktestError("invalid historical OHLCV")
    bar = Bar(opened, ended, *map(float, exact))
    if not valid_bar(bar) or min(bar.open, bar.high, bar.low, bar.close) <= 0:
        raise BacktestError("historical values outside Pine numeric domain")
    return bar


def run_backtest(source: str, scope: BacktestScope, partitions: Iterable[Iterable[tuple]],
                 *, inputs: Mapping | None = None,
                 cancelled: Callable[[], bool] | None = None) -> BacktestReceipt:
    """Run legacy Pine semantics once across ascending partitions.

    Consumes no future candle ahead of the current evaluation. The agreed
    range gives Pine its only real last-bar flag. No per-page output or
    reusable runtime escapes on cancellation, data error, or resource failure.
    Provider/source authorization and trust in the immutable feed's provenance
    belong to the owner of this adapter, not to this pure evaluator.
    """
    def check_cancel():
        if cancelled is not None and cancelled():
            raise BacktestCancelled("history backtest cancelled")

    check_cancel()
    expected = scope.expected_bars()
    frozen_inputs = None if inputs is None else dict(inputs)
    input_hash = sha256()
    _digest(input_hash, frozen_inputs)
    tick_size = scope.symbol_mintick
    if tick_size is not None:
        tick_size = float(_price(tick_size))
        if not number(tick_size) or tick_size <= 0:
            raise BacktestError("invalid strategy minimum tick")
    runtime = PineRuntime(source, inputs=frozen_inputs, chart_symbol=scope.symbol,
                          chart_timeframe=scope.pine_timeframe(),
                          chart_standard=True, symbol_mintick=tick_size,
                          audit_strategy=True)
    if runtime.broker is None:
        raise BacktestError("Deep Backtesting requires a strategy")
    markets, results = sha256(b"historical-candle-v1\n"), sha256(b"pine-strategy-v1\n")
    _digest(markets, (scope.provider, scope.symbol, scope.timeframe_ms))
    count = fills = 0
    peak = runtime.broker.config.initial_capital
    drawdown = Decimal(0)
    # Check cancellation before triggering the next upstream page, not only
    # after a provider has already fetched it.
    pages = iter(partitions)
    while True:
        check_cancel()
        try:
            page = next(pages)
        except StopIteration:
            break
        check_cancel()
        try:
            rows = iter(page)
        except TypeError as exc:
            raise BacktestError("invalid historical partition") from exc
        size = 0
        while True:
            check_cancel()
            try:
                row = next(rows)
            except StopIteration:
                break
            check_cancel()
            size += 1
            if size > MAX_PARTITION_ROWS:
                raise BacktestError("history partition exceeds the bounded adapter size")
            if count >= expected:
                raise BacktestError("history contains rows beyond the exact range")
            bar = _bar(row, scope.start_ms + count * scope.timeframe_ms, scope.timeframe_ms)
            last = count + 1 == expected
            output = runtime.step(bar, dataset_last=last, last_confirmed_history=last)
            statement = runtime.last_strategy_receipt
            snapshot = statement.post_fill
            _digest(markets, row)
            _digest(results, (output.bar_index, output.plots, statement))
            count += 1
            fills += len(snapshot.fills)
            peak = max(peak, snapshot.equity)
            drawdown = max(drawdown, peak - snapshot.equity)
        if not size:
            raise BacktestError("empty history partition")
    check_cancel()
    if count != expected:
        raise BacktestError("incomplete closed history coverage")
    return BacktestReceipt(scope, count, sha256(source.encode("utf-8")).hexdigest(),
                           input_hash.hexdigest(), markets.hexdigest(), results.hexdigest(),
                           fills, snapshot.closed_count, snapshot.equity, snapshot.netprofit,
                           snapshot.openprofit, drawdown)
