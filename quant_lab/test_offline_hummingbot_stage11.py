import json
import os
from pathlib import Path
import subprocess
import sys
import unittest
from decimal import Decimal as D

from offline_hummingbot_stage11 import ASKS, DIFF, BIDS


class Stage11HummingbotFixtureTests(unittest.TestCase):
    def test_fixtures_provide_adverse_depth_and_insufficient_supply(self):
        self.assertLess(BIDS[0][0], ASKS[0][0])
        self.assertEqual(sum(D(str(x[1])) for x in ASKS), D(2))
        self.assertEqual(D(str(ASKS[0][1])) + D(str(ASKS[1][1])), D(1))
        self.assertEqual(DIFF[0], (ASKS[0][0], 0))

    @unittest.skipUnless(os.getenv("TRADELAB_HUMMINGBOT_OFFLINE") == "1", "isolated Hummingbot wheel required")
    def test_compiled_depth_and_snapshot_diff_recovery(self):
        env = {k: os.environ[k] for k in ("PATH", "PYTHONPATH", "HOME", "LANG") if k in os.environ}
        script = Path(__file__).with_name("offline_hummingbot_stage11.py")
        r = json.loads(subprocess.check_output([sys.executable, str(script)], env=env, text=True, timeout=30))
        self.assertIn("verified EPERM", r["no_network"])
        self.assertFalse(r["external_orders"])
        self.assertEqual(len(r["ledger"]), 11)
        x = r["ledger"]
        self.assertEqual(x["buy"], x["repeat_buy"])
        self.assertEqual(x["after_diff"], x["restored_buy"])
        self.assertEqual(sum(D(str(e[1])) for e in x["request_three"]), D(2))


if __name__ == "__main__":
    unittest.main()
