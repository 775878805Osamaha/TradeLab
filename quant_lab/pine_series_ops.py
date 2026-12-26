"""Streaming Pine series helpers with bounded sample windows."""
from pine_ta_window import TAScalarWindow
from pine_primitives import REQUEST_BAR_FIELDS
from math import fsum, isfinite
from itertools import islice
from dataclasses import replace


RUNNING_EXTREMA_NAMES = frozenset(("min", "max"))
SERIES_TA_NAMES = frozenset(("barssince","valuewhen","cum","rising","falling")) | RUNNING_EXTREMA_NAMES
VOLUME_SERIES = frozenset({"ta.obv", "ta.pvt", "ta.wad", "ta.wvad", "ta.iii", "ta.nvi", "ta.pvi"})
# Exact child-context variables that advance once per underlying bar; unlike
# TA calls, ordinary local variables, or dynamic/history-dependent selectors,
# re-reading them at a distinct lexical site does not change their state.
CURRENT_FIELDS = REQUEST_BAR_FIELDS | VOLUME_SERIES | {"ta.tr"}
MAX_WINDOW = 5000


def numeric(v):
    if v is not None and (type(v) not in (int,float) or not isfinite(v)):
        raise ValueError("expected numeric series")
    return v


class SeriesCall:
    def __init__(self,name):
        self.name=name
        self.values=TAScalarWindow(maxlen=1 if name in RUNNING_EXTREMA_NAMES or name in {"nvi", "pvi"} else MAX_WINDOW)
        self.running=None

    def update(self,*args):
        if self.name in RUNNING_EXTREMA_NAMES:
            if len(args) != 1:
                raise ValueError(f"ta.{self.name} takes one numeric source")
            sample = numeric(args[0])
            if sample is not None:
                if self.running is None:
                    self.running = sample
                else:
                    extreme = min if self.name == "min" else max
                    self.running = extreme(self.running, sample)
            return None if self.running is None else float(self.running)
        if self.name in {"nvi", "pvi"}:
            close, prior_close, volume = map(numeric, args)
            baseline = self.running or 1.0
            previous_volume = next(iter(self.values), 0)
            qualifies = (volume < previous_volume if self.name == "nvi"
                         else volume > previous_volume)
            if close and prior_close and qualifies:
                baseline += ((close - prior_close) / prior_close) * baseline
            if not isfinite(baseline):
                raise ValueError(f"ta.{self.name} result outside range")
            self.running = baseline
            self.values.append(volume)
            return baseline
        if self.name == "dynamic_sma":
            if len(args) != 2 or type(args[1]) is not int or not 1 <= args[1] <= MAX_WINDOW:
                raise ValueError(f"dynamic ta.sma length must be an integer in [1,{MAX_WINDOW}]")
            sample, length = numeric(args[0]), args[1]
            if sample is not None:
                self.values.append(sample)
            if len(self.values) < length:
                return None
            # Keep the existing admitted non-NA history independent of last
            # bar's length. Widening must not invent prices or fill gaps.
            try:
                return fsum(islice(reversed(self.values),length)) / length
            except OverflowError:
                return fsum(value / length for value in islice(reversed(self.values),length))
        if self.name=="sum":
            if len(args)!=2 or type(args[1]) is not int or not 1<=args[1]<=MAX_WINDOW:
                raise ValueError("math.sum requires source and length in [1,5000]")
            v=numeric(args[0]); n=args[1]
            if v is not None:
                self.values.append(v)
            if len(self.values)<n:
                return None
            return fsum(islice(reversed(self.values),n))
        if self.name == "fixnan":
            value, = args  # The evaluator validates the version and type.
            if value is not None:
                self.running = value
            return self.running
        if self.name in ("rising","falling"):
            if len(args)!=2 or type(args[1]) is not int or not 1<=args[1]<=MAX_WINDOW:
                raise ValueError(f"ta.{self.name} requires source and length in [1,5000]")
            sample=numeric(args[0])
            length=args[1]
            # No result is inferred from an incomplete window. A missing
            # current value is not admitted as an observation in this profile.
            if sample is None:
                return False
            matched=False
            if len(self.values)>=length:
                prior=islice(reversed(self.values),length)
                matched=(all(sample>value for value in prior) if self.name=="rising"
                         else all(sample<value for value in prior))
            self.values.append(sample)
            return matched
        if self.name=="cum":
            if len(args)!=1:
                raise ValueError("ta.cum takes one argument")
            v=numeric(args[0])
            if v is None:
                return None
            self.running=(self.running or 0)+v
            if not isfinite(self.running):
                raise ValueError("ta.cum result outside range")
            return self.running
        if not args or type(args[0]) is not bool:
            raise ValueError("condition must be boolean")
        if self.name=="barssince":
            if len(args)!=2 or type(args[1]) is not int or args[1]<0:
                raise ValueError("expected chart index for ta.barssince")
            if args[0]:
                self.running=args[1]
            return None if self.running is None else args[1]-self.running
        if self.name=="valuewhen":
            if len(args)!=3 or type(args[2]) is not int or not 0<=args[2]<MAX_WINDOW:
                raise ValueError("invalid ta.valuewhen occurrence")
            v=args[1]
            if v is not None and type(v) not in (bool,int,float,str):
                raise ValueError("ta.valuewhen currently supports simple scalar sources")
            if args[0]:
                self.values.append(v)
            return self.values[-1-args[2]] if len(self.values)>args[2] else None
        raise ValueError("unsupported series helper")


def lagged_expression(expr,scalar_names=frozenset()):
    """Proof for pure expressions whose every requested source leaf is lagged.

    Rebase by the common minimum offset. Conditional/dynamic unknown states,
    TA calls and user methods do not pass this proof.
    """
    pending=[expr]
    has_capture=False
    while scalar_names and pending and not has_capture:
        node=pending.pop()
        has_capture=node.tag=="name" and node.value in scalar_names
        pending.extend(node.args)
    def leaves(e):
        if e.tag in {"lit","number"} or e.tag=="name" and e.value in scalar_names:
            return ()
        if e.tag=="history" and e.value[0] in CURRENT_FIELDS:
            return (e.value[1],)
        if (e.tag in {"binary","unary","choice"} or
                has_capture and e.tag=="call" and e.value in {"math.abs","math.min","math.max"}):
            parts=tuple(map(leaves,e.args))
            return None if any(x is None for x in parts) else sum(parts,())
        return None
    offsets=leaves(expr)
    if not offsets or min(offsets)<1:
        return 0,expr
    amount=min(offsets)
    def rebase(e):
        if e.tag=="history":
            name,index=e.value
            return replace(e,tag="name",value=name) if index==amount else replace(e,value=(name,index-amount))
        return replace(e,args=tuple(map(rebase,e.args))) if e.args else e
    return amount,rebase(expr)
