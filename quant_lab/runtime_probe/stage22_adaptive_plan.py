"""Offline Replay anchor planner using measured per-bar and restore costs.

Plans are not a runtime default or a coverage promise. Every candidate plan
must still be packed into the existing byte/file limits and timed on disjoint
target cursors; otherwise keep the verified baseline. Inputs are diagnostic
CPU/wall timings for an approved data scope, not market values.
"""
from bisect import bisect_right
from dataclasses import dataclass
from math import isfinite


@dataclass(frozen=True)
class AnchorPlan:
    anchors: tuple
    modeled_max_seconds: float


def design(bar_costs, restore_cost, *, span, baseline_stride=32):
    """Reduce worst span-local modeled seek cost at unchanged pack counts.

    Keep each baseline first anchor and the terminal cursor. Additional anchors
    are redistributed only within the same pack, using a prefix sum of actual
    measured per-bar work and one empirical restore estimate per pack. We account
    for the cross-pack gap and reject moving a boundary anchor; no eviction or
    assumption about encoded sizes. Costs are times, not exposed Pine state.
    """
    samples = tuple(bar_costs)
    n=len(samples)
    if (not 1 <= n <= 100_000 or type(span) is not int or not 1 <= span <= 100_000
            or type(baseline_stride) is not int or not 8 <= baseline_stride <= 8192):
        raise ValueError("invalid diagnostic Replay anchor scope")
    count=(n+span-1)//span
    restores=tuple(restore_cost)
    if (not 1 <= count <= 24 or len(restores)!=count
            or any(type(x) not in (float,int) or not isfinite(x) or x < 0
                   for x in (*samples,*restores))):
        raise ValueError("must supply bounded measured costs for every planned pack")
    prefix=[0.0]
    for x in samples:
        prefix.append(prefix[-1]+x)
    fixed=tuple(range(baseline_stride,n,baseline_stride))+(n,)
    groups=[[] for _ in restores]
    for cursor in fixed:
        groups[(cursor-1)//span].append(cursor)
    output=[]
    upper=0.0
    for i, group in enumerate(groups):
        if not group or len(group)>32:
            raise ValueError("baseline plan does not have valid per-pack coverage")
        lo, hi=group[0],group[-1]
        output.append(lo)
        # The first and last unchanged anchors keep the cross-pack gap
        # identical. Internal anchors are greedily placed at cost quantiles.
        if len(group)>2:
            goal=(prefix[hi]-prefix[lo])/(len(group)-1)
            for k in range(1,len(group)-1):
                target=bisect_right(prefix,prefix[lo]+goal*k,lo+1,hi)-1
                output.append(min(hi-(len(group)-1-k),max(output[-1]+1,target)))
        if hi>lo:
            output.append(hi)
    def cost(anchors):
        # A cursor exactly on anchor needs only its restore. Before first
        # anchor it must use origin, including the leading gap.
        result=prefix[anchors[0]-1]
        for start,stop in zip(anchors,anchors[1:]+[n+1]):
            result=max(result,restores[(start-1)//span]+prefix[stop-1]-prefix[start])
        return result
    baseline=list(fixed)
    modeled=cost(output)
    if modeled>cost(baseline):
        output=baseline
        modeled=cost(output)
    return AnchorPlan(tuple(output),modeled)
