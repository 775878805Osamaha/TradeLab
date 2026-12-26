"""Constant-state monthly risk witness from admitted post-fill closes only."""
from dataclasses import dataclass
from datetime import datetime, timedelta, timezone
from decimal import Decimal, DecimalException, localcontext

DAY_MS = 86_400_000
MAX_DATETIME_MS = 253402300799999
_EPOCH = datetime(1970, 1, 1, tzinfo=timezone.utc)
_ZERO = Decimal(0)


@dataclass(frozen=True, slots=True)
class MonthlyRiskReceipt:
    months: int
    start_ms: int
    end_ms: int
    sharpe: Decimal | None
    sortino: Decimal | None


class MonthlyRisk:
    """No OHLC interpolation, full-stream buffers, source lookups or authority."""

    __slots__ = ("latest", "boundary", "boundary_equity", "count", "start", "mean",
                 "m2", "downside", "_last_close")

    def __init__(self):
        self.latest = None
        self._last_close = None
        self._reset()

    def _reset(self):
        self.boundary = self.boundary_equity = self.start = None
        self.count = 0
        self.mean = self.m2 = self.downside = _ZERO

    def observe(self, opened: int, closed: int, equity: Decimal):
        if self._last_close is not None and self._last_close != opened:
            self._reset()
        self._last_close = closed
        if not equity.is_finite() or equity <= _ZERO:
            self._reset()
            return
        if closed % DAY_MS or not 0 <= closed <= MAX_DATETIME_MS:
            return
        day = _EPOCH + timedelta(days=closed // DAY_MS)
        if day.day != 1:
            return
        tag = day.year * 12 + day.month
        if self.boundary and self.boundary[0] + 1 != tag:
            self._reset()
        if self.boundary:
            try:
                with localcontext() as context:
                    context.prec = 34
                    rate = Decimal("0.02") / Decimal(12)
                    change = (equity - self.boundary_equity) / self.boundary_equity
                    if self.start is None:
                        self.start = self.boundary[1]
                    self.count += 1
                    delta = change - self.mean
                    self.mean += delta / self.count
                    self.m2 += delta * (change - self.mean)
                    shortfall = min(_ZERO, change - rate)
                    self.downside += shortfall * shortfall
                    if self.count >= 2:
                        excess = self.mean - rate

                        def ratio(square):
                            if not square.is_finite() or square <= _ZERO:
                                return None
                            result = excess / (square / self.count).sqrt()
                            # Keep the UI's finite-number contract. Ordinary
                            # market receipts remain source decimal text.
                            return result if result.is_finite() and abs(result) <= Decimal("1e308") else None

                        self.latest = MonthlyRiskReceipt(self.count, self.start, closed,
                                                          ratio(self.m2), ratio(self.downside))
            except DecimalException:
                self._reset()  # Metrics cannot derail genuine broker simulation.
        self.boundary = (tag, closed)
        self.boundary_equity = equity
