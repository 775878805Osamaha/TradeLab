from decimal import Decimal as D
import json
import os
from pathlib import Path
import subprocess
import sys
import unittest

from offline_jesse_stage11 import candle_fixture, expected_execution, assert_execution, FEE


class Stage11JesseFixtureTests(unittest.TestCase):
    def test_long_gap_fixture_and_base_fee_are_accounted(self):
        bars = candle_fixture(D(".25"))
        self.assertEqual(len(bars), 8)
        self.assertEqual(bars[3][1:], (90, 92, 93, 89, .25))
        for a, b in zip(bars, bars[1:]):
            self.assertEqual(b[0] - a[0], 60_000)
        row = expected_execution(FEE)
        self.assertEqual(row["exit_filled"], D("2.4975"))
        self.assertEqual(row["quote_fee"], D(".474775"))
        self.assertEqual(row["quote_net"], D("-25.449775"))
        with self.assertRaisesRegex(AssertionError, "exit_filled"):
            assert_execution(row | {"exit_filled": D("2.5")}, row)


@unittest.skipUnless(os.getenv("TRADELAB_JESSE_OFFLINE") == "1", "isolated Jesse dependencies required")
class Stage11JesseIsolatedIntegrationTests(unittest.TestCase):
    def test_native_spot_step_and_fast_gap_fee_and_volume(self):
        # Keep launcher and upstream code free of any exchange credentials.
        env = {k: os.environ[k] for k in ("PATH", "PYTHONPATH", "HOME", "LANG") if k in os.environ}
        script = Path(__file__).with_name("offline_jesse_stage11.py")
        result = json.loads(subprocess.check_output([sys.executable, str(script)], env=env, text=True, timeout=60))
        self.assertIn("verified EPERM", result["no_network"])
        self.assertEqual(result["case_count"], 8)
        self.assertEqual(result["rust_version"], "1.3.1")
        self.assertFalse(result["private_holdout"])
        keys = set(expected_execution(FEE))
        conditions = set()
        for row in result["ledger"]:
            fee = D(row["configured_fee"])
            conditions.add((bool(row["fast"]), D(row["volume"]), fee))
            assert_execution({k: row[k] for k in keys}, expected_execution(fee))
        self.assertEqual(len(conditions), 8)


if __name__ == "__main__":
    unittest.main()
