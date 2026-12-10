from itertools import combinations
from random import Random
import unittest

from pine_replay_index_plan import adaptive_index_plan


def worst(costs, saved):
    tail = answer = 0
    for i, cost in enumerate(costs, 1):
        tail = 0 if i in saved else tail + cost
        answer = max(answer, tail)
    return answer


class PlannerTest(unittest.TestCase):
    def test_greedy_minimax_agrees_with_independent_enumeration(self):
        rng = Random(19)
        for _ in range(60):
            c = [rng.randrange(1, 12) for _ in range(8)]
            plan = adaptive_index_plan(c, bucket_span=4, max_anchors=4,
                max_bytes=400, estimated_anchor_bytes=100, max_bucket_bytes=300)
            reference = []
            for n in range(5):
                for anchors in combinations(range(1, 9), n):
                    if {4, 8}.issubset(anchors) and max(sum(1 <= x <= 4 for x in anchors),
                                                       sum(5 <= x <= 8 for x in anchors)) <= 3:
                        reference.append(worst(c, anchors))
            self.assertEqual(plan.maximum_estimated_reexecution_us, min(reference))
            self.assertEqual(worst(c, plan.targets), min(reference))
            self.assertLessEqual(plan.planned_storage_bytes, 400)

    def test_dense_region_gets_more_targets_and_hard_pack_quota(self):
        costs = [1] * 24 + [8] * 24
        args = dict(bucket_span=24, max_anchors=8,
                    max_bytes=800, estimated_anchor_bytes=100, max_bucket_bytes=600)
        plan = adaptive_index_plan(costs, **args)
        self.assertLess(sum(i <= 24 for i in plan.targets), sum(i > 24 for i in plan.targets))
        self.assertLessEqual(plan.maximum_estimated_reexecution_us, worst(costs, range(6, 49, 6)))
        self.assertLessEqual(sum(i > 24 for i in plan.targets), 6)

    def test_rejects_weakening_quota_or_bad_profile(self):
        base = dict(bucket_span=2, max_anchors=3, max_bytes=400,
                    estimated_anchor_bytes=100, max_bucket_bytes=300)
        for changes, costs in ((dict(max_bytes=50), [1, 2, 3]),
                               (dict(max_bucket_anchors=33), [1, 2, 3]),
                               ({}, [True, 2]), ({}, [0]), ({}, [])):
            with self.subTest(changes=changes), self.assertRaises(ValueError):
                adaptive_index_plan(costs, **(base | changes))


if __name__ == "__main__":
    unittest.main()
