"""Source-only closed history backtest. Not a Preview transport or data importer."""
from __future__ import annotations

from contextlib import contextmanager
from collections import deque
from collections.abc import Callable, Iterable, Mapping, Sequence
from dataclasses import dataclass, fields, is_dataclass
from decimal import Decimal
from hashlib import sha256
from functools import lru_cache
from itertools import chain, islice
import json
from operator import attrgetter, index
from time import sleep
import re

from pine_runtime import Bar, PineRuntime, number, valid_bar
from pine_strategy import ClosedTrade, Fill
from .monthly_risk import MonthlyRisk, MonthlyRiskReceipt

MAX_PARTITION_ROWS = 4096
MAX_EQUITY_SAMPLES = 256
MAX_CLOSED_TRADE_SAMPLES = 24
BACKTEST_PROGRESS_ROWS = 256
_LEDGER_BLOCK = 64
_LEDGER_SCALARS = frozenset((str, int, bool, Decimal, type(None)))


class _HistoricalLedger(Sequence):
    """Copy-on-write append ledger for a private, synchronous historical run.

    A broker clones its state at each bar before evaluating anything. The fills
    and closed trades remain deeply immutable; share complete frozen blocks
    between clones, never mutable container state. Index/slice order and
    transactional suffix deletion follow list semantics. This representation
    is not exported to a script, checkpoint, authenticated wire or Replay.
    """

    __slots__ = ("_row_type", "_blocks", "_tail")

    def __init__(self, row_type, blocks=(), tail=()):
        self._row_type = row_type
        self._blocks = blocks
        self._tail = tail

    def __len__(self):
        return len(self._blocks) * _LEDGER_BLOCK + len(self._tail)

    def __iter__(self):
        for block in self._blocks:
            yield from block
        yield from self._tail

    def __reversed__(self):
        yield from reversed(self._tail)
        for block in reversed(self._blocks):
            yield from reversed(block)

    def __getitem__(self, key):
        if isinstance(key, slice):
            return [self[i] for i in range(*key.indices(len(self)))]
        i = index(key)
        if i < 0:
            i += len(self)
        if not 0 <= i < len(self):
            raise IndexError("historical ledger index out of range")
        block, offset = divmod(i, _LEDGER_BLOCK)
        return self._blocks[block][offset] if block < len(self._blocks) else self._tail[offset]

    def __delitem__(self, key):
        if type(key) is not slice or key.stop is not None or key.step is not None:
            raise TypeError("historical transaction can only delete a ledger suffix")
        start, _, _ = key.indices(len(self))
        full, tail = divmod(start, _LEDGER_BLOCK)
        if full == len(self._blocks):
            self._tail = self._tail[:tail]
        else:
            self._tail = self._blocks[full][:tail]
            self._blocks = self._blocks[:full]

    def __deepcopy__(self, memo):
        clone = type(self)(self._row_type, self._blocks, self._tail)
        memo[id(self)] = clone
        return clone

    def append(self, row):
        if type(row) is not self._row_type or not _LEDGER_SCALARS.issuperset(map(type, vars(row).values())):
            raise BacktestError("unexpected mutable historical ledger row")
        tail = self._tail + (row,)
        if len(tail) == _LEDGER_BLOCK:
            self._blocks += (tail,)
            self._tail = ()
        else:
            self._tail = tail

    def extend(self, rows):
        for row in rows:
            self.append(row)

_DECIMAL = re.compile(r"-?(?:0|[1-9][0-9]*)(?:\.[0-9]+)?\Z")


class BacktestError(ValueError):
    pass


class BacktestCancelled(BacktestError):
    pass


class BacktestDeadline(BacktestError):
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

    def pine_symbol(self):
        # Keep the archive key unchanged; only the Pine chart identity is qualified.
        if self.provider == "binance" and ":" not in self.symbol:
            return f"BINANCE:{self.symbol}"
        return self.symbol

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
    digest.update(_RECEIPT_ENCODER.encode(value).encode("ascii"))
    digest.update(b"\n")


def _digest_market_row(digest, row):
    """Encode the existing market-v1 hash bytes for a validated candle.

    _bar has already enforced integer times and ASCII decimal lexemes.
    Preserve the exact original JSON spaces/newline and never normalize
    prices (including trailing zeros). Fallback for non-plain string values.
    """
    o, h, low, close, volume = row[2:]
    if type(o) is type(h) is type(low) is type(close) is type(volume) is str:
        digest.update(('[%d, %d, "%s", "%s", "%s", "%s", "%s"]\n' % row).encode("ascii"))
    else:
        _digest(digest, row)


@lru_cache(maxsize=32)
def _receipt_field_access(record_type):
    # Store class metadata only: never trade values, strategy code or rows.
    names = tuple(field.name for field in fields(record_type))
    return record_type.__name__, names, attrgetter(*names) if names else None


def _encode(value):
    if isinstance(value, Decimal):
        return {"decimal": str(value)}
    if is_dataclass(value) and not isinstance(value, type):
        name, names, read = _receipt_field_access(type(value))
        values = () if read is None else read(value)
        if len(names) == 1:
            values = (values,)
        return {"type": name, "fields": dict(zip(names, values))}
    raise TypeError(f"unsupported backtest receipt type: {type(value).__name__}")


_RECEIPT_ENCODER = json.JSONEncoder(ensure_ascii=True, allow_nan=False,
                                    sort_keys=True, default=_encode)


def _price(value):
    if not isinstance(value, str) or len(value) > 96 or not _DECIMAL.fullmatch(value):
        raise BacktestError("invalid historical decimal field")
    return Decimal(value)


def _backtest_price_parser():
    # Exact decimal strings often repeat (especially volume). Keep verified
    # Decimals only within this one run, never in a process-wide market cache.
    parsed = lru_cache(maxsize=512)(_price)

    def read(value):
        return parsed(value) if type(value) is str else _price(value)

    return read, parsed.cache_info


def _bar(row, expected_open, period, *, parse_price=_price):
    if not isinstance(row, tuple) or len(row) != 7:
        raise BacktestError("invalid historical candle shape")
    opened, ended, *fields = row
    if (type(opened) is not int or type(ended) is not int
            or opened != expected_open or ended != opened + period):
        raise BacktestError("historical candle gap, overlap or out of range")
    if fields[-1] is None:
        raise BacktestError("history has unavailable volume; no synthetic volume permitted")
    exact = tuple(map(parse_price, fields))
    o, h, l, c, v = exact
    if not 0 < l <= min(o, c) <= max(o, c) <= h or v < 0:
        raise BacktestError("invalid historical OHLCV")
    bar = Bar(opened, ended, *map(float, exact))
    if not valid_bar(bar) or min(bar.open, bar.high, bar.low, bar.close) <= 0:
        raise BacktestError("historical values outside Pine numeric domain")
    return bar


@contextmanager
def _owned_history_lease(context):
    """A trusted lease may veto success, never replace or suppress failure."""
    primary = None
    try:
        with context as lease:
            try:
                yield lease
            except BaseException as error:
                primary = error
                raise
    except Exception as teardown:
        if primary is None or teardown is primary:
            raise
        primary.add_note("historical lease teardown also failed")
        raise primary from None
    if primary is not None:
        # Context managers may return true from __exit__; no failed job can
        # publish a checkpoint or receipt through that path.
        raise primary from None


@contextmanager
def _owned_history_iterator(iterator):
    """Release provider cursors deterministically before any receipt escapes."""
    close = getattr(iterator, "close", None)
    try:
        yield iterator
    except BaseException as exc:
        if callable(close):
            try:
                close()
            except Exception:
                # Never turn a cancellation (or bad candle) into success or
                # replace the original failure with a secondary close error.
                exc.add_note("historical iterator close also failed")
        raise
    else:
        if callable(close):
            close()


def bounded_history_pages(rows, page_rows):
    """Yield nonempty bounded views without materializing future rows.

    Consumers must finish each page before opening the next. The owner of the
    original cursor remains responsible for closing it on success or failure.
    """
    if type(page_rows) is not int or not 1 <= page_rows <= MAX_PARTITION_ROWS:
        raise BacktestError("invalid historical page bound")
    while True:
        try:
            first = next(rows)
        except StopIteration:
            return
        yield chain((first,), islice(rows, page_rows - 1))


def run_backtest(source: str, scope: BacktestScope, partitions: Iterable[Iterable[tuple]],
                 *, inputs: Mapping | None = None,
                 cancelled: Callable[[], bool] | None = None,
                 collect_equity: list[tuple[int, Decimal]] | None = None,
                 collect_drawdown: list[Decimal] | None = None,
                 collect_monthly_risk: list[MonthlyRiskReceipt] | None = None,
                 collect_closed_trades: list[ClosedTrade] | None = None,
                 compact_ledger: bool = False,
                 processed: Callable[[int], None] | None = None,
                 pause_requested: Callable[[], bool] | None = None) -> BacktestReceipt:
    """Run legacy Pine semantics once across ascending partitions.

    Consumes no future candle ahead of the current evaluation. The agreed
    range gives Pine its only real last-bar flag. No per-page output or
    reusable runtime escapes on cancellation, data error, or resource failure.
    Provider/source authorization and trust in the immutable feed's provenance
    belong to the owner of this adapter, not to this pure evaluator. If an
    empty output list is supplied, it receives at most 256 uniformly spaced
    equity samples only after evaluation succeeds. Optional aligned drawdown
    samples use the full-session running peak, not just the sampled equity.
    An optional separate monthly result uses full-stream UTC boundaries; it
    also escapes only after exact coverage and cancellation checks pass. Transport admission and
    archive re-verification still precede publication by the caller. The
    history worker may use a chunked ledger for copy-on-write broker steps;
    the caller must not export the worker-local broker to a checkpoint.
    """
    def check_cancel():
        if cancelled is not None and cancelled():
            raise BacktestCancelled("history backtest cancelled")

    check_cancel()
    expected = scope.expected_bars()
    if collect_equity is not None and (type(collect_equity) is not list or collect_equity):
        raise BacktestError("expected empty equity output list")
    if collect_drawdown is not None and (collect_equity is None or
            type(collect_drawdown) is not list or collect_drawdown or collect_drawdown is collect_equity):
        raise BacktestError("expected separate empty drawdown output with equity")
    if collect_monthly_risk is not None and (type(collect_monthly_risk) is not list
            or collect_monthly_risk or collect_monthly_risk is collect_equity
            or collect_monthly_risk is collect_drawdown):
        raise BacktestError("expected separate empty monthly risk output")
    if collect_closed_trades is not None and (type(collect_closed_trades) is not list
            or collect_closed_trades or any(collect_closed_trades is sink for sink in
                (collect_equity, collect_drawdown, collect_monthly_risk))):
        raise BacktestError("expected separate empty closed trade output")
    recent = deque(maxlen=MAX_CLOSED_TRADE_SAMPLES) if collect_closed_trades is not None else None
    risk = MonthlyRisk() if collect_monthly_risk is not None else None
    samples = [] if collect_equity is not None else None
    drawdown_samples = [] if collect_drawdown is not None else None
    sample_count = min(expected, MAX_EQUITY_SAMPLES)
    next_sample = 0
    frozen_inputs = None if inputs is None else dict(inputs)
    input_hash = sha256()
    _digest(input_hash, frozen_inputs)
    tick_size = scope.symbol_mintick
    if tick_size is not None:
        tick_size = float(_price(tick_size))
        if not number(tick_size) or tick_size <= 0:
            raise BacktestError("invalid strategy minimum tick")
    runtime = PineRuntime(source, inputs=frozen_inputs, chart_symbol=scope.pine_symbol(),
                          chart_timeframe=scope.pine_timeframe(),
                          chart_standard=True, symbol_mintick=tick_size,
                          audit_strategy=True)
    if runtime.broker is None:
        raise BacktestError("Deep Backtesting requires a strategy")
    if compact_ledger:
        runtime.broker._fills = _HistoricalLedger(Fill)
        runtime.broker._closed = _HistoricalLedger(ClosedTrade)
    markets, results = sha256(b"historical-candle-v1\n"), sha256(b"pine-strategy-v1\n")
    _digest(markets, (scope.provider, scope.symbol, scope.timeframe_ms))
    count = fills = 0
    peak = runtime.broker.config.initial_capital
    drawdown = Decimal(0)
    parse_price, price_cache_info = _backtest_price_parser()
    # Check cancellation before triggering the next upstream page, not only
    # after a provider has already fetched it.
    with _owned_history_iterator(iter(partitions)) as pages:
        while True:
            check_cancel()
            try:
                page = next(pages)
            except StopIteration:
                break
            try:
                rows = iter(page)
            except TypeError as exc:
                raise BacktestError("invalid historical partition") from exc
            with _owned_history_iterator(rows):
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
                    bar = _bar(row, scope.start_ms + count * scope.timeframe_ms,
                               scope.timeframe_ms, parse_price=parse_price)
                    last = count + 1 == expected
                    output = runtime.step(bar, dataset_last=last, last_confirmed_history=last)
                    statement = runtime.last_strategy_receipt
                    snapshot = statement.post_fill
                    if risk is not None:
                        risk.observe(bar.time, bar.time_close, snapshot.equity)
                    _digest_market_row(markets, row)
                    _digest(results, (output.bar_index, output.plots, statement))
                    peak = max(peak, snapshot.equity)
                    from_peak = peak - snapshot.equity
                    drawdown = max(drawdown, from_peak)
                    if samples is not None and count == next_sample:
                        if drawdown_samples is not None:
                            drawdown_samples.append(from_peak)
                        samples.append((row[0], snapshot.equity))
                        if len(samples) < sample_count:
                            next_sample = len(samples) * (expected - 1) // (sample_count - 1)
                    count += 1
                    if count == 128:
                        # One bounded probe; bypass the cache for routes
                        # where real price lexemes rarely repeat.
                        sample = price_cache_info()
                        price_cache_info = None
                        if sample.hits < sample.misses:
                            parse_price = _price
                    fills += len(snapshot.fills)
                    if recent is not None:
                        recent.extend(snapshot.new_closed)
                    # Short windows have no periodic checkpoint. Give the
                    # controlled worker one nonterminal pause boundary after
                    # the first finalized bar, without changing progress ABI.
                    if (pause_requested is not None and count == 1 and
                            1 < expected <= BACKTEST_PROGRESS_ROWS):
                        check_cancel()
                        while pause_requested():
                            check_cancel()
                            sleep(0.025)
                        check_cancel()
                    if ((processed is not None or pause_requested is not None) and
                            count % BACKTEST_PROGRESS_ROWS == 0 and count < expected):
                        # Nonterminal only: store verification and the receipt still
                        # have to succeed before the host confirms the final count.
                        check_cancel()
                        if processed is not None:
                            processed(count)
                        if pause_requested is not None:
                            check_cancel()
                            while pause_requested():
                                check_cancel()
                                sleep(0.025)
                            check_cancel()
                if not size:
                    raise BacktestError("empty history partition")
    check_cancel()
    if count != expected:
        raise BacktestError("incomplete closed history coverage")
    receipt = BacktestReceipt(scope, count, sha256(source.encode("utf-8")).hexdigest(),
                           input_hash.hexdigest(), markets.hexdigest(), results.hexdigest(),
                           fills, snapshot.closed_count, snapshot.equity, snapshot.netprofit,
                           snapshot.openprofit, drawdown)
    if samples is not None:
        collect_equity.extend(samples)
    if drawdown_samples is not None:
        collect_drawdown.extend(drawdown_samples)
    if risk is not None and risk.latest is not None:
        collect_monthly_risk.append(risk.latest)
    if recent is not None:
        collect_closed_trades.extend(recent)
    return receipt
