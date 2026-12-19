import json
from pathlib import Path
import subprocess
import sys
import unittest

import quant_desk_evidence as desk


class DeskOperationalCapabilitiesTest(unittest.TestCase):
    def test_reuses_existing_role_identities_and_never_grants_authority(self):
        report = desk.operational_capabilities()
        canonical = {key for key, _ in desk._ROLES}
        self.assertEqual((len(canonical), report["canonical_role_count"]), (24, 24))
        aliases = {item["alias"]: item for item in report["capabilities"]}
        self.assertEqual(set(aliases), {
            "chief", "scout", "rug", "whale", "sniper", "risk", "exit",
            "shill", "signal", "journal",
        })
        self.assertEqual(aliases["risk"]["roles"], ["risk_management"])
        self.assertNotIn("paper_execution", aliases["sniper"]["roles"])
        for item in aliases.values():
            self.assertTrue(set(item["roles"]) <= canonical)
            self.assertEqual(item["status"], "mapped_not_dispatched")
        for key in ("new_execution", "model_provider_used", "paper_eligible",
                    "live_order_authority"):
            self.assertIs(report[key], False)

    def test_metadata_cli_rejects_a_mixed_evidence_request(self):
        command = [sys.executable, str(Path(desk.__file__)), "--operational-capabilities"]
        good = subprocess.run(command, check=True, capture_output=True, timeout=15)
        self.assertEqual(json.loads(good.stdout), desk.operational_capabilities())
        bad = subprocess.run(command + ["--root", "/missing-owner-workspace"],
                             capture_output=True, timeout=15)
        self.assertEqual(bad.returncode, 2)
        self.assertEqual(bad.stdout, b"")
        self.assertIn(b"cannot be combined", bad.stderr)
        self.assertNotIn(b"/missing-owner-workspace", bad.stderr)
