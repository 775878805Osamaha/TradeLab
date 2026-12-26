"""Deterministic, offline margin arithmetic. Never routes or approves real orders.

The documentation supplies the balance equations and 4x truncated cover.
The optional zero-cover clip is a separately named empirical hypothesis. In
strict mode a deficit whose documented cover is zero is not silently filled.
"""
from dataclasses import dataclass
from decimal import Decimal as D, InvalidOperation, localcontext
from fractions import Fraction as F


class MarginError(ValueError):
    pass


def dec(value, *, positive=False):
    if type(value) not in (str, int, float, D) or len(str(value))>96:
        raise MarginError("expected finite bounded margin decimal")
    try:
        n=D(str(value))
    except InvalidOperation as e:
        raise MarginError("expected finite bounded margin decimal") from e
    if not n.is_finite() or (n and abs(n.adjusted())>24) or (positive and n<=0):
        raise MarginError("invalid margin decimal")
    return n


def _scaled(step, units):
    with localcontext() as ctx:
        ctx.prec=180
        return step*units


@dataclass(frozen=True)
class MarginPolicy:
    long_percent: D
    short_percent: D
    minimum_contract: D
    substep_clip: D | None = None
    same_node_exit_priority: str = "reject"

    def __post_init__(self):
        for name in ("long_percent","short_percent","minimum_contract","substep_clip"):
            value=getattr(self,name)
            if name=="substep_clip" and value is None:
                continue
            value=dec(value,positive=name in {"minimum_contract","substep_clip"})
            if name.endswith("percent") and not 0 <= value <= 1000:
                raise MarginError("margin percentage outside offline profile")
            object.__setattr__(self,name,value)
        if self.same_node_exit_priority not in ("reject","bracket"):
            raise MarginError("require explicit supported same-node priority")
        if self.substep_clip is not None and F(self.substep_clip)%F(self.minimum_contract):
            raise MarginError("hypothesis clip must be on the contract grid")

    def percent(self, side):
        if type(side) is not int or side not in (-1,1):
            raise MarginError("expected signed position side")
        return self.long_percent if side==1 else self.short_percent


@dataclass(frozen=True)
class MarginState:
    mark: D
    equity: D
    required: D
    available: D
    open_profit: D
    quantity: D
    liquidation_price: D | None
    percent: D
    point_value: D


@dataclass(frozen=True)
class MarginEvent:
    bar: int
    node: str
    before: MarginState
    after: MarginState
    liquidated: D
    quantity_rule: str


def state(policy, *, side, quantity, entry, point_value, tick, mark, cash, entry_fee=0):
    qty, ep, pv, grid, p = [dec(x,positive=True) for x in (quantity,entry,point_value,tick,mark)]
    fee=dec(entry_fee); capital=dec(cash)
    if fee<0:
        raise MarginError("entry fee must be nonnegative")
    pct=policy.percent(side)
    with localcontext() as ctx:
        ctx.prec=180
        open_profit=(p-ep)*side*qty*pv-fee
        equity=capital+open_profit
        need=p*pv*qty*pct/100
    threshold=None
    if pct and F(pct)/100!=side:
        raw=((F(capital)-F(fee))/(F(qty)*F(pv))-side*F(ep))/(F(pct)/100-side)
        if raw>0:
            u=raw/F(grid)
            index=u//1 if side==1 else -((-u)//1)
            if index>0:
                threshold=_scaled(grid,index)
    with localcontext() as ctx:
        ctx.prec=180
        available=equity-need
    return MarginState(p,equity,need,available,open_profit,qty,threshold,pct,pv)


def liquidation(policy, snapshot):
    """Quantity at an observed mark; no statement about when a broker fills."""
    if not snapshot.percent or snapshot.available>0:
        return D(0), "no_call"
    if snapshot.available==0:
        return D(0), "boundary_without_deficit"
    cover= -F(snapshot.available)*100/(F(snapshot.mark)*F(snapshot.point_value)*F(snapshot.percent))
    units=cover//F(policy.minimum_contract)
    if not units:
        if policy.substep_clip is None:
            raise MarginError("positive margin deficit truncates to zero; native minimum unresolved")
        return min(snapshot.quantity,policy.substep_clip), "hypothesis_substep_clip"
    return min(snapshot.quantity,_scaled(policy.minimum_contract,4*units)), "documented_four_times"
