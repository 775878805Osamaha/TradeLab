"""Opt-in planning over *owner-authorized*, already profiled causal bars.

No script data, prices, outcomes, predicted seek destinations or directory
access enter this calculation. Durability/quota enforcement stays in the store.
The caller supplies conservative bytes per *encoded* anchor plus overhead.
"""
from dataclasses import dataclass
from itertools import islice


@dataclass(frozen=True, slots=True)
class AdaptiveIndexPlan:
    targets: tuple[int, ...]
    maximum_estimated_reexecution_us: int
    planned_storage_bytes: int
    bucket_span: int


def adaptive_index_plan(bar_cpu_us, *, bucket_span, max_anchors, max_bytes,
                        estimated_anchor_bytes, max_bucket_bytes,
                        max_bucket_anchors=32):
    """Minimize a worst-case replay cost proxy under fixed cardinality quotas.

    The position at a saved anchor needs no replay. At a non-anchor position,
    work is the sum of profiled per-bar costs since the previous planned
    anchor. Every bucket ends with an anchor, bounding planned replay even
    across buckets. Exact restore/decode time is intentionally not inferred
    from per-bar CPU. Do not pass timings from a protected holdout.
    """
    bounds = (bucket_span, max_anchors, max_bytes, estimated_anchor_bytes,
              max_bucket_bytes, max_bucket_anchors)
    if any(type(x) is not int or x <= 0 for x in bounds) or max_bucket_anchors > 32:
        raise ValueError("positive bounded index quotas required")
    costs = tuple(islice(bar_cpu_us, 100_001))
    if not 0 < len(costs) <= 100_000 or any(type(x) is not int or not 1 <= x <= 600_000_000 for x in costs):
        raise ValueError("expected bounded positive integer microseconds for an authorized prefix")
    max_anchors = min(max_anchors, max_bytes // estimated_anchor_bytes)
    max_bucket_anchors = min(max_bucket_anchors, max_bucket_bytes // estimated_anchor_bytes)
    buckets = (len(costs) + bucket_span - 1) // bucket_span
    if not max_bucket_anchors or max_anchors < buckets:
        raise ValueError("quota cannot reserve one checkpoint per bucket")

    def lay_out(budget):
        targets = []
        for begin in range(0, len(costs), bucket_span):
            accum = records = 0
            end = min(begin + bucket_span, len(costs))
            for i in range(begin, end):
                accum += costs[i]
                if accum > budget or i + 1 == end:
                    accum = 0
                    targets.append(i + 1)
                    records += 1
                    if records > max_bucket_anchors or len(targets) > max_anchors:
                        return None
        return targets

    # Greedy chooses the latest feasible cut in each bucket. On positive
    # costs this minimizes the anchor count for the fixed budget; moving an
    # earlier cut right cannot make any remaining covered suffix more costly.
    low, high = 0, sum(costs)
    while low < high:
        mid = (low + high) // 2
        if lay_out(mid) is None:
            low = mid + 1
        else:
            high = mid
    targets = tuple(lay_out(low))
    return AdaptiveIndexPlan(targets, low, len(targets) * estimated_anchor_bytes, bucket_span)
