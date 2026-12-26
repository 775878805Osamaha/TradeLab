"""Default tests need no third-party desk dependencies."""
from importlib.util import find_spec
import json
import os
import subprocess
import sys
import unittest

from access_policy import ROLE_NAMES
from desk_witness_stage13 import PROTECTED, ROOT, EXPECTED_DEV


class Stage13DeskWitnessTests(unittest.TestCase):
    def test_boundary_roles_are_registered_and_not_promoted(self):
        self.assertEqual(len(ROLE_NAMES),13)
        self.assertEqual(PROTECTED,{"risk_officer","execution_trader","independent_validator"})
        self.assertEqual(EXPECTED_DEV,595)

    @unittest.skipUnless(os.getenv("TRADELAB_STAGE13_DESK_ARCHIVES"),"local public archives and optional profile required")
    def test_two_public_native_cycles_reproduce(self):
        for package in ("duckdb","talib","skfolio","quantstats"):
            self.assertIsNotNone(find_spec(package))
        env={k:os.environ[k] for k in ("PATH","PYTHONPATH","LANG") if k in os.environ}
        path=os.environ["TRADELAB_STAGE13_DESK_ARCHIVES"]
        out=subprocess.check_output([sys.executable,str(ROOT/"desk_witness_stage13.py"),path,
                         "--acquired-utc","2026-12-10T09:13:06+00:00"],
                         env=env,text=True,timeout=60)
        r=json.loads(out)
        for x in r["results"]:
            self.assertEqual(x["roles_executed"],10)
            self.assertEqual(x["events"],17)
            self.assertEqual(x["live_or_paper_orders"],0)
            self.assertEqual(x["performance_metrics"],7)
            self.assertEqual(x["strategy_group"]["variants"],896)
            self.assertEqual(x["semantic_sha256"],
                             "449f26f37a7f4dbc90a505e30a47aab7a63c5160de5c45c888d6a1b987a0d4d7")


if __name__=="__main__":
    unittest.main()
