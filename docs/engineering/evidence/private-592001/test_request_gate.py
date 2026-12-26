"""Reproduce only the pinned first step. No credentials, assemblies or deployments."""
import hashlib
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import textwrap
import unittest

PIN = "a8ae05dabdf4b80e63efbd3fad93252155cca48b6fefe4e5d4b0557fd172c26b"
SOURCE = "b80486f9cf147aefc411a05a4ff90e6ac213d627"


class Request(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        path = Path(sys.argv[1]) if len(sys.argv) == 2 and sys.argv[1].endswith(".yml") else (
            Path(__file__).resolve().parents[4] / ".github/workflows/ep39-one.yml")
        cls.workflow = path.read_text()
        code = cls.workflow.split("        shell: python\n        run: |\n", 1)[1].split("      - uses:", 1)[0]
        cls.script = textwrap.dedent(code)
        if hashlib.sha256(cls.script.encode()).hexdigest() != PIN:
            raise ValueError("Gate changed. Review before executing.")

    def test_bound_environment(self):
        head = self.workflow.split("        shell: python", 1)[0]
        self.assertIn("environment: ctrader-signing", head)
        self.assertIn("PEM: ${{ secrets.EP39_RECIPIENT_PEM }}", head)
        self.assertIn("SIGNER_PRESENT: ${{ secrets.TL_CTRADER_RELEASE_SIGNING_BUNDLE_V1 != '' }}", head)
        self.assertIn("github.run_attempt == 1", head)
        self.assertIn("ref: " + SOURCE, self.workflow)
        self.assertEqual(self.workflow.count("flutter build apk"), 1)

    def reject(self, value, reason):
        with tempfile.TemporaryDirectory() as directory:
            env = dict(PATH=os.environ["PATH"], RUNNER_TEMP=directory, PEM=value, SIGNER_PRESENT="false")
            result = subprocess.run([sys.executable, "-I", "-S", "-B", "-c", self.script],
                                    env=env, capture_output=True, timeout=10)
            self.assertEqual(result.returncode, 1)
            self.assertFalse(result.stdout)
            self.assertTrue(result.stderr == (reason + ". No assembly.\n").encode())
            self.assertFalse(any(Path(directory).iterdir()))

    def test_missing_or_empty(self):
        for value in ("", " \r\n"):
            self.reject(value, "Recipient secret unavailable in ctrader-signing")

    def test_wrong_identity_is_distinct(self):
        self.reject("synthetic-wrong-identity", "Recipient fingerprint or source mismatch")


if __name__ == "__main__":
    unittest.main(argv=[sys.argv[0]], verbosity=2)
