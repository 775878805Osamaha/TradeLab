import json
import os
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

import termux_native_tape as harness


class TermuxNativeTapeTest(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.top = Path(temporary.name)
        self.deck = self.top / "deck"
        self.dest = self.top / "dest"
        self.dest.mkdir()
        self.names = (
            "pine_replay_checkpoint_segments.py", "pine_replay_checkpoint_binary.py",
            "replay_lab/verify_native_tape.py", "replay_lab/native_tape.c",
        )
        self.record = {"schema": 1, "files": {}}
        for name in self.names:
            path = self.deck / "src" / name
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_bytes(name.encode("ascii"))
            self.record["files"][name] = harness.checksum(path.read_bytes())

    def write_manifest(self):
        content = json.dumps(self.record).encode("ascii")
        (self.deck / "manifest.json").write_bytes(content)
        return harness.checksum(content)

    def test_copies_only_exact_bound_source_bytes(self):
        pin = self.write_manifest()
        self.assertEqual(harness.stage_sources(self.deck, pin, self.dest), self.record["files"])
        for name in self.names:
            self.assertEqual((self.dest / name).read_bytes(), name.encode("ascii"))

    def test_rejects_wrong_pin_before_copying_source(self):
        self.write_manifest()
        with self.assertRaisesRegex(ValueError, "manifest SHA-256 mismatch"):
            harness.stage_sources(self.deck, "8" * 64, self.dest)
        self.assertEqual(list(self.dest.iterdir()), [])

    def test_rejects_source_content_changes(self):
        pin = self.write_manifest()
        (self.deck / "src" / self.names[0]).write_text("do not trust", encoding="ascii")
        with self.assertRaisesRegex(ValueError, "source SHA-256 mismatch"):
            harness.stage_sources(self.deck, pin, self.dest)

    def test_rejects_symlinks_even_with_matching_content(self):
        pin = self.write_manifest()
        p = self.deck / "src" / self.names[1]
        target = self.top / "outside.txt"
        p.rename(target)
        p.symlink_to(target)
        with self.assertRaisesRegex(ValueError, "source links"):
            harness.stage_sources(self.deck, pin, self.dest)

    def test_does_not_allow_unexpected_market_or_executable_member(self):
        self.record["files"]["unapproved.bin"] = "1" * 64
        pin = self.write_manifest()
        with self.assertRaisesRegex(ValueError, "unsupported"):
            harness.stage_sources(self.deck, pin, self.dest)

    def test_receipt_never_overwrites_and_needs_no_os_link(self):
        output = self.top / "receipt"
        with patch.object(os, "link", None, create=True):
            harness._publish(output, {"implementation": "verified"})
            with self.assertRaises(OSError):
                harness._publish(output, {"implementation": "would lose owner result"})
        self.assertEqual(json.loads((output / output.name).read_bytes()), {"implementation": "verified"})

    def test_host_smoke_has_never_android_receipt_context(self):
        if harness.sys.platform != "linux" or Path("/system/bin/getprop").is_file():
            self.skipTest("Linux workstation only")
        self.assertEqual(harness._android_info(True)["execution"], "linux_host_smoke_not_android")
        with self.assertRaisesRegex(ValueError, "Linux is not an Android test"):
            harness._android_info(False)


if __name__ == "__main__":
    unittest.main()
