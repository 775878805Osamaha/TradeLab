import json
import os
from concurrent.futures import ThreadPoolExecutor
from threading import Barrier
from unittest.mock import patch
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

    def test_publishes_when_os_link_is_absent_and_preserves_prior_receipt(self):
        with TemporaryDirectory() as tmp:
            receipt = Path(tmp) / "parity.json"
            link = getattr(os, "link", None)
            if hasattr(os, "link"):
                delattr(os, "link")
            try:
                self.assertFalse(hasattr(os, "link"))
                published = suite.atomic_json(receipt, {"status": "passed"})
                with self.assertRaises(FileExistsError):
                    suite.atomic_json(receipt, {"status": "failed"})
            finally:
                if link is not None:
                    os.link = link
            self.assertEqual(published, Path(tmp) / "parity/parity.json")
            self.assertEqual(json.loads(published.read_bytes()), {"status": "passed"})
            self.assertEqual(list(receipt.parent.iterdir()), [published.parent])

    def test_racing_writers_cannot_replace_nonempty_outcome(self):
        with TemporaryDirectory() as tmp:
            path = Path(tmp) / "race.json"
            sync = Barrier(2, timeout=5)
            real_rename = os.rename
            def race_at_publish(src, dst):
                sync.wait()
                return real_rename(src, dst)
            def write(n):
                try:
                    suite.atomic_json(path, {"winner": n})
                    return n
                except FileExistsError:
                    return None
            with patch.object(suite.os, "rename", race_at_publish), ThreadPoolExecutor(2) as pool:
                results = tuple(pool.map(write, (1, 2)))
            winner, = (v for v in results if v is not None)
            self.assertEqual(json.loads((Path(tmp) / "race/race.json").read_bytes()), {"winner": winner})
            self.assertEqual([x.name for x in Path(tmp).iterdir()], ["race"])

    def test_legacy_receipt_and_interrupted_write_are_preserved(self):
        with TemporaryDirectory() as tmp:
            legacy = Path(tmp) / "check.json"
            legacy.write_text('{"version":1}')
            with self.assertRaises(FileExistsError):
                suite.atomic_json(legacy, {"version": 2})
            self.assertEqual(legacy.read_text(), '{"version":1}')
            with patch.object(suite.json, "dump", side_effect=KeyboardInterrupt):
                with self.assertRaises(KeyboardInterrupt):
                    suite.atomic_json(Path(tmp) / "cancelled.json", {})
            self.assertEqual(list(Path(tmp).iterdir()), [legacy])

    def test_mismatch_does_not_expose_private_values(self):
        with self.assertRaisesRegex(ValueError, "^PRIVATE_LINUX_PARITY_MISMATCH$"):
            suite.same({"private": "actual value"}, {"private": "expected value"})
