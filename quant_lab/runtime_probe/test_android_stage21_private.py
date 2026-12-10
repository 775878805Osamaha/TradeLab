from pathlib import Path
import json
import os
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch

from runtime_probe.android_stage21_private import assert_usb, compare, copy_inputs, prepare, verify
from runtime_probe.benchmark import example
from runtime_probe.contract import encode, execute


class AndroidPrivateDeckTest(unittest.TestCase):
    def setUp(self):
        scratch = tempfile.TemporaryDirectory()
        self.addCleanup(scratch.cleanup)
        self.scratch = Path(scratch.name)
        self.frame = self.scratch / "original-authorized.json"
        self.request = example(8, "historical", "summary")
        self.frame.write_bytes(encode(self.request))
        self.deck = self.scratch / "deck"

    def test_actual_prepare_entrypoint_parity_and_case_copy(self):
        cli = subprocess.run([sys.executable, "-m", "runtime_probe.android_stage21_private", "prepare",
                              "--out", str(self.deck), str(self.frame)], capture_output=True, check=True,
                             cwd=Path(__file__).resolve().parents[1])
        outcome = json.loads(cli.stdout)
        record = verify(self.deck, outcome["private_deck_receipt_sha256"])
        actual = compare(record, encode(execute(self.request)) + b"\n")
        self.assertEqual(actual["matching_cases"], 1)
        self.assertEqual(self.deck.stat().st_mode & 0o777, 0o700)
        self.assertEqual((self.deck / "case-1.json").stat().st_mode & 0o777, 0o600)
        copy = self.scratch / "guest-copy"
        copy_inputs(self.deck, outcome["private_deck_receipt_sha256"], copy)
        self.assertEqual([file.name for file in copy.iterdir()], ["case-1.json"])
        self.assertEqual((copy / "case-1.json").read_bytes(), self.frame.read_bytes())

    def test_corrupt_case_or_partial_batch_never_reports_success(self):
        record = prepare([self.frame, self.frame], self.deck)
        frame = encode(execute(self.request)) + b"\n"
        with self.assertRaisesRegex(ValueError, "partial"):
            compare(record, frame)
        bad = frame.replace(b'"ok":true', b'"ok":false')
        with self.assertRaisesRegex(ValueError, "valid summary"):
            compare(record, frame + bad)
        (self.deck / "case-1.json").write_bytes(frame)
        with self.assertRaisesRegex(ValueError, "changed"):
            verify(self.deck, record["private_deck_receipt_sha256"])

    def test_prepare_rejects_event_payload_and_read_symlink(self):
        linked = self.scratch / "linked.json"
        linked.symlink_to(self.frame)
        with self.assertRaises(OSError):
            prepare([linked], self.deck)
        self.frame.write_bytes(encode({**self.request, "response": "events"}))
        with self.assertRaisesRegex(ValueError, "summary mode"):
            prepare([self.frame], self.deck)
        self.assertFalse(self.deck.exists())

    def test_adb_usb_target_never_uses_remote_servers_or_emulator(self):
        with (patch.dict(os.environ, {"ADB_SERVER_SOCKET": "tcp:example:5037"}),
              patch("runtime_probe.android_stage21_private.subprocess.run") as tool):
            with self.assertRaisesRegex(ValueError, "standard local"):
                assert_usb(Path("adb"), "AUTHORIZED")
            tool.assert_not_called()
        with patch.dict(os.environ, {}, clear=True):
            for bad in ("192.0.2.1:5555", "emulator-5554", "-X"):
                with self.assertRaisesRegex(ValueError, "local USB serial"):
                    assert_usb(Path("adb"), bad)
            with patch("runtime_probe.android_stage21_private.subprocess.run") as tool:
                tool.return_value.stdout = "A_DIFFERENT_DEVICE"
                with self.assertRaisesRegex(ValueError, "USB-attached"):
                    assert_usb(Path("adb"), "AUTHORIZED")
                tool.return_value.stdout = "AUTHORIZED\n"
                assert_usb(Path("adb"), "AUTHORIZED")
                self.assertEqual(tool.call_args.args[0], ["adb", "-d", "get-serialno"])


if __name__ == "__main__":
    unittest.main()
