"""Causal Binance M1 level-break candidate. Outputs hypotheses, not orders."""

from dataclasses import dataclass
from datetime import datetime, timedelta, timezone
from decimal import Decimal, InvalidOperation
from itertools import product
from typing import Sequence

_MINUTE = timedelta(minutes=1)


def _number(value) -> Decimal:
    # Decimal(str(...)) prevents an exactly 0.3% input from drifting past
    # the comparison boundary through binary floating-point rounding.
    if isinstance(value, bool):
        raise ValueError("boolean is not a market value")
    try:
        result = Decimal(str(value))
    except (InvalidOperation, TypeError, ValueError) as exc:
        raise ValueError("invalid market value") from exc
    if not result.is_finite():
        raise ValueError("non-finite market value")
    return result


def _utc(value: datetime) -> datetime:
    if not isinstance(value, datetime) or value.utcoffset() is None:
        raise ValueError("timestamps must be timezone-aware")
    return value.astimezone(timezone.utc)


@dataclass(frozen=True)
class MinuteBar:
    """A data adapter must certify Binance source and symbol provenance."""

    time: datetime  # UTC minute opening time; closes at time + 1 minute
    open: Decimal
    high: Decimal
    low: Decimal
    close: Decimal
    volume: Decimal


@dataclass(frozen=True)
class BreakoutConfig:
    lookback: int = 30
    volume_lookback: int = 15
    btc_lookback: int = 15
    opposition_lookback: int = 240
    minimum_volume_multiple: Decimal = Decimal("2.5")
    early_volume_multiple: Decimal = Decimal("5")
    max_adverse_btc: Decimal = Decimal("0.003")
    target_margin_bps: Decimal = Decimal("5")

    def __post_init__(self):
        for name in ("lookback", "volume_lookback", "btc_lookback", "opposition_lookback"):
            x = getattr(self, name)
            if type(x) is not int or x <= 0:
                raise ValueError(f"{name}: expected positive integer")
        for name in ("minimum_volume_multiple", "early_volume_multiple",
                     "max_adverse_btc", "target_margin_bps"):
            object.__setattr__(self, name, _number(getattr(self, name)))
        if self.opposition_lookback <= self.lookback:
            raise ValueError("opposition lookback must exceed level lookback")
        if not 0 < self.minimum_volume_multiple <= self.early_volume_multiple:
            raise ValueError("invalid volume threshold")
        if not 0 <= self.max_adverse_btc < 1:
            raise ValueError("invalid adverse BTC threshold")
        if not 0 <= self.target_margin_bps < 10000:
            raise ValueError("invalid target margin")


@dataclass(frozen=True)
class BreakoutGates:
    confirmation: bool = True
    volume: bool = True
    btc: bool = True


@dataclass(frozen=True)
class BreakoutSignal:
    bar_open_at: datetime
    decision_at: datetime  # no trade or fill is possible before this close
    side: str
    confirmation: str
    level: Decimal
    close: Decimal
    stop: Decimal
    target: Decimal
    opposition: Decimal
    volume_multiple: Decimal | None
    btc_return: Decimal


def _closed_series(rows: Sequence[MinuteBar], as_of: datetime) -> tuple[MinuteBar, ...]:
    result = []
    for b in rows:
        t = _utc(b.time)
        o, h, lo, c, v = map(_number, (b.open, b.high, b.low, b.close, b.volume))
        if t.second or t.microsecond:
            raise ValueError("bar is not aligned to a UTC minute")
        if t + _MINUTE > as_of:
            raise ValueError("unclosed or future bar")
        if result and t != result[-1].time + _MINUTE:
            raise ValueError("missing, duplicated, or unordered M1 data")
        if not (0 < lo <= min(o, c) <= max(o, c) <= h) or v < 0:
            raise ValueError("invalid OHLCV bar")
        result.append(MinuteBar(t, o, h, lo, c, v))
    if not result:
        raise ValueError("empty M1 data")
    return tuple(result)


def _inputs(asset, btc, as_of):
    as_of = _utc(as_of)
    a, b = _closed_series(asset, as_of), _closed_series(btc, as_of)
    if len(a) != len(b) or any(x.time != y.time for x, y in zip(a, b)):
        raise ValueError("asset and BTC must share the same closed-minute grid")
    return a, b


def _evaluate(a, b, cfg, gates):
    output = []
    # Identical warm-up across treatment groups. The target never looks at bars
    # in the breakout cohort (including the bar that confirms the signal).
    warmup = max(cfg.opposition_lookback + 2, cfg.volume_lookback, cfg.btc_lookback)
    for i in range(warmup, len(a)):
        bar = a[i]
        reference = sum(x.volume for x in a[i-cfg.volume_lookback:i])
        volume_multiple = bar.volume * cfg.volume_lookback / reference if reference > 0 else None
        if gates.volume and (reference <= 0 or
            bar.volume * cfg.volume_lookback < reference * cfg.minimum_volume_multiple):
            continue
        early = reference > 0 and bar.volume * cfg.volume_lookback >= reference * cfg.early_volume_multiple
        btc_old, btc_now = b[i-cfg.btc_lookback].close, b[i].close
        btc_return = btc_now / btc_old - 1
        # First choice freezes the level before the initial crossing. Requiring
        # close 1..3 at this level avoids moving the level with breakout bars.
        checks = [(i-2, "three_closes"), (i, "one_close_5x")] if gates.confirmation else [(i, "one_close_ablation")]
        for start, label in checks:
            if label == "one_close_5x" and not early:
                continue
            lookback = a[start-cfg.lookback:start]
            ceiling, floor = max(x.high for x in lookback), min(x.low for x in lookback)
            closes = tuple(x.close for x in a[start:i+1])
            if all(x > ceiling for x in closes):
                side, level = "long", ceiling
                if gates.btc and btc_now < btc_old * (1 - cfg.max_adverse_btc):
                    continue
            elif all(x < floor for x in closes):
                side, level = "short", floor
                if gates.btc and btc_now > btc_old * (1 + cfg.max_adverse_btc):
                    continue
            else:
                continue
            # A distinct prior opposing level must exist beyond the close.
            # No fixed reward multiple or substitution for missing resistance.
            older = a[start-cfg.opposition_lookback:start-cfg.lookback]
            margin = cfg.target_margin_bps / 10000
            if side == "long":
                opposition = min((x.high for x in older if x.high > bar.close), default=None)
                if opposition is None or (target := opposition * (1-margin)) <= bar.close:
                    continue
            else:
                opposition = max((x.low for x in older if x.low < bar.close), default=None)
                if opposition is None or (target := opposition * (1+margin)) >= bar.close:
                    continue
            output.append(BreakoutSignal(bar.time, bar.time + _MINUTE, side, label,
                level, bar.close, level, target, opposition, volume_multiple, btc_return))
            break  # deterministic priority: earliest crossing, at most one setup per bar
    return tuple(output)


def evaluate(asset: Sequence[MinuteBar], btc: Sequence[MinuteBar], *,
             as_of: datetime, config: BreakoutConfig = BreakoutConfig(),
             gates: BreakoutGates = BreakoutGates()) -> tuple[BreakoutSignal, ...]:
    """Evaluate a contiguous grid of M1 asset and BTCUSDT.

    Baseline: all three optional signal gates enabled, 30 past bars for level,
    15 past bars for mean volume, 15 closed minutes for BTC direction, older
    240-bar window (excluding the level window) for opposition. Signal only
    when the target has room; stop is the broken level. This model does not
    simulate fills or position sizing. Never infer prices from missing bars.
    """
    a, b = _inputs(asset, btc, as_of)
    return _evaluate(a, b, config, gates)


def ablate(asset: Sequence[MinuteBar], btc: Sequence[MinuteBar], *,
           as_of: datetime, config: BreakoutConfig = BreakoutConfig()
           ) -> dict[str, tuple[BreakoutSignal, ...]]:
    """Return all eight combinations of confirmation, volume and BTC gates.

    Stops, prior opposition, temporal validation and the required external
    risk sizing are structural controls, not toggles. Signal counts are not
    performance; use an independent fill model and untouched holdout.
    """
    a, b = _inputs(asset, btc, as_of)
    names = ("confirmation", "volume", "btc")
    return {
        "+".join(name for name, enabled in zip(names, flags) if enabled) or "none":
            _evaluate(a, b, config, BreakoutGates(*flags))
        for flags in product((True, False), repeat=3)
    }
