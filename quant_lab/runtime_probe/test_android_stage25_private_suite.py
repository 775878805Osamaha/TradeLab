import json
from hashlib import sha256
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest

from runtime_probe import android_stage25_private_suite as suite


class PrivatePhoneSuiteTests(unittest.TestCase):
    def test_pins_before_use_and_refuses_extra_files(self):
        with TemporaryDirectory() as tmp:
            root = Path(tmp)
            (root / "engine").mkdir()
            (root / "private").mkdir()
            data = root / "private/reference.csv"
            data.write_bytes(b"frozen")
            manifest = root / "manifest.json"
            manifest.write_text(json.dumps({"schema": 1, "engine_tree": "a" * 40,
                 "files": {"private/reference.csv": sha256(b"frozen").hexdigest()}, "linux_reference": {}}))
            pin = suite.sha(manifest)
            self.assertEqual(suite.verify(root, pin)["engine_tree"], "a" * 40)
            with self.assertRaisesRegex(ValueError, "^PRIVATE_DECK_PIN_MISMATCH$"):
                suite.verify(root, "c" * 64)
            bad = root / "engine/pine_runtime.py"
            bad.write_text("unexpected code")
            with self.assertRaisesRegex(ValueError, "^PRIVATE_DECK_CHANGED$"):
                suite.verify(root, pin)
            bad.unlink()
            data.write_bytes(b"changed")
            with self.assertRaisesRegex(ValueError, "^PRIVATE_DECK_CHANGED$"):
                suite.verify(root, pin)

    def test_publishes_once_and_preserves_prior_receipt(self):
        with TemporaryDirectory() as tmp:
            receipt = Path(tmp) / "parity.json"
            suite.atomic_json(receipt, {"status": "passed"})
            with self.assertRaises(FileExistsError):
                suite.atomic_json(receipt, {"status": "failed"})
            self.assertEqual(json.loads(receipt.read_bytes()), {"status": "passed"})
            self.assertEqual(list(receipt.parent.iterdir()), [receipt])

    def test_mismatch_does_not_expose_private_values(self):
        with self.assertRaisesRegex(ValueError, "^PRIVATE_LINUX_PARITY_MISMATCH$"):
            suite.same({"private": "actual value"}, {"private": "expected value"})
