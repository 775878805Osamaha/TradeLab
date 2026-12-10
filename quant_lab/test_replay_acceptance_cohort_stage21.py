import json
from pathlib import Path
import tempfile
import unittest

from pine_replay_segment_acceptance import _additional_cohorts


class CausalCohortReceiptTests(unittest.TestCase):
    def test_exactly_one_thousand_novel_positions_and_observation_hash_agreement(self):
        with tempfile.TemporaryDirectory() as temp:
            path = Path(temp) / "cohort"
            opts = dict(pin="frozen-source", length=11481)
            first = {"expected": {"300": "match"}, "targets": [300]}
            base = {"source_sha": opts["pin"], "bars": opts["length"],
                    "targets": list(range(4001, 5001))}
            base["expected"] = {str(n): "%064x" % n for n in base["targets"]}
            base["expected"]["300"] = "match"
            path.write_text(json.dumps(base))
            actions = tuple(_additional_cohorts([path], first, **opts))
            self.assertEqual(len(actions), 1000)
            self.assertEqual(actions[0][:2], (4001, "additional_independent_1"))
            base["expected"]["300"] = "altered"
            path.write_text(json.dumps(base))
            with self.assertRaises(ValueError):
                list(_additional_cohorts([path], first, **opts))
            base["expected"]["300"] = "match"
            base["targets"][-1] = 300
            path.write_text(json.dumps(base))
            with self.assertRaises(ValueError):
                list(_additional_cohorts([path], first, **opts))
