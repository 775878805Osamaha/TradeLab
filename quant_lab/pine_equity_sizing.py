"""Opt-in offline sizing profile for one same-currency, unleveraged order.

This module provides quantity arithmetic only. It does not predict margin
calls or approve any order. The supplied contract step must be an instrument
property or a separately pinned native-report observation.
"""
from dataclasses import dataclass
from decimal import Decimal, InvalidOperation, localcontext
from fractions import Fraction


def _decimal(value):
    if type(value) not in {int, float, str, Decimal} or len(str(value)) > 64:
        raise ValueError("equity sizing requires decimal-compatible data")
    try:
        result = Decimal(str(value))
    except InvalidOperation as e:
        raise ValueError("equity sizing requires finite decimal inputs") from e
    if not result.is_finite() or (result and abs(result.adjusted()) > 18):
        raise ValueError("equity sizing value falls outside numeric bounds")
    return result


@dataclass(frozen=True)
class EquityPercentSizing:
    percent: Decimal
    quantity_step: Decimal

    def __post_init__(self):
        object.__setattr__(self, "percent", _decimal(self.percent))
        object.__setattr__(self, "quantity_step", _decimal(self.quantity_step))
        if not 0 < self.percent <= 100 or self.quantity_step <= 0:
            raise ValueError("only positive unleveraged percentage and instrument step supported")

    def quantity(self, *, equity, exchange_price, point_value):
        capital, price, point = map(_decimal, (equity, exchange_price, point_value))
        if price <= 0 or point <= 0:
            raise ValueError("price and point value must be positive")
        if capital <= 0:
            return Decimal(0)
        numerator = Fraction(capital)*Fraction(self.percent)
        denominator = 100*Fraction(price)*Fraction(point)*Fraction(self.quantity_step)
        units = numerator//denominator
        with localcontext() as ctx:
            ctx.prec = 160
            return self.quantity_step*units
