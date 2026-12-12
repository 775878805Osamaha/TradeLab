import copy
import unittest

from archived_candle_geometry_ab import FIELDS, paired_compare


def sample(*rows, pixel="candidate", region="a"):
    measured = []
    for index, value in enumerate(rows):
        if value is None:
            measured.append({"index": index, "status": "clipped_by_overlay"})
        else:
            measured.append({
                "index": index, "status": "silhouettes_measured",
                "delta": {key: value for key in FIELDS},
                "native": {"top_y": index}, "search_box": [1, 3, 7, 19],
            })
    return {
        "reference_sha256": "source_pixel", "data_sha256": "source_ohlcv",
        "total_candles": len(rows), "status": "diagnostic", "candidate_sha256": pixel,
        "region_sha256": region, "rows": measured, "counts": {},
        "body_pairs_measurable": 0, "max_abs_silhouette_delta": {},
        "median_abs_silhouette_delta": {},
    }


class PairedComparisonTests(unittest.TestCase):
    def test_retains_removed_points_and_only_scores_same_admissible_samples(self):
        output = paired_compare(sample(14, 1, 3, 4), sample(None, 1, 3, 4, region="b"),
                                sample(None, 2, None, 0, region="b", pixel="trial"))
        self.assertEqual(output["paired"], 2)
        self.assertEqual(output["removed_since_frozen"], [0])
        self.assertEqual(output["only_baseline"], [2])
        self.assertEqual(output["paired_moves"]["top_y"]["closer"], 1)
        self.assertEqual(output["paired_moves"]["top_y"]["further"], 1)

    def test_rejects_retargeting_or_mutating_native_geometry(self):
        frozen = sample(14, 1)
        baseline = sample(None, 1, region="b")
        trial = sample(None, 2, region="b", pixel="trial")
        for attr in ("reference_sha256", "data_sha256", "region_sha256"):
            mutated = copy.deepcopy(trial)
            mutated[attr] = "alien"
            with self.subTest(attr=attr), self.assertRaises(ValueError):
                paired_compare(frozen, baseline, mutated)
        changed_native = copy.deepcopy(trial)
        changed_native["rows"][1]["native"]["top_y"] = 10
        with self.assertRaisesRegex(ValueError, "Underlying native"):
            paired_compare(frozen, baseline, changed_native)

    def test_empty_intersection_is_unavailable_not_matched(self):
        output = paired_compare(sample(14, 1), sample(None, 1, region="b"),
                                sample(3, None, region="b", pixel="trial"))
        self.assertEqual(output["paired"], 0)
        self.assertIsNone(output["paired_moves"]["top_y"])


if __name__ == "__main__":
    unittest.main()
