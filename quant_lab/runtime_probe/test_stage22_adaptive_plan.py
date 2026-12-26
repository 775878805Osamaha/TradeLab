from unittest import TestCase
from runtime_probe.stage22_adaptive_plan import design


class MeasuredPlan(TestCase):
    def test_heavy_bars_shift_internal_anchors_without_changing_pack_edges(self):
        baseline = design([.01]*384,[.2]*2,span=192)
        costs=[.05 if 64<=i<104 else .001 for i in range(384)]
        adaptive=design(costs,[.2]*2,span=192)
        self.assertNotEqual(baseline.anchors,adaptive.anchors)
        self.assertEqual(len(adaptive.anchors),12)
        self.assertEqual([adaptive.anchors[i] for i in (0,5,6,11)],[32,192,224,384])
        self.assertLess(adaptive.modeled_max_seconds,1.80)

    def test_fails_closed_for_missing_or_nonfinite_measurements(self):
        for series, restores, span in (([.1]*64,[],32),([.1]*40+[float('inf')]*24,[.2]*2,32),
                                       ([.1]*32,[.2]*32,1)):
            with self.assertRaises(ValueError):
                design(series,restores,span=span)
