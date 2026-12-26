import hashlib
import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

from runtime_probe import android_stage23_termux_direct as direct
from runtime_probe import android_stage25_verify_direct_receipt as audit


def example_receipt():
    return {**audit.PINNED_VALUES, "android_api": 33, "page_size_bytes": 4096,
            "synthetic_trials": [{"matched_frames": 5, "process_wall_seconds": 1.25}] * 3}


class DirectReceiptTest(unittest.TestCase):
    def test_consistency_is_not_attestation(self):
        result = audit.verify(json.dumps(example_receipt()).encode())
        self.assertEqual(result["matching_trials"], 3)
        self.assertFalse(result["device_attested"])

    def test_redaction_and_strict_contract(self):
        for change, error in (
            ({"unknown_device_id": "sensitive"}, "RECEIPT_FIELDS_INVALID"),
            ({"receipt_version": True}, "RECEIPT_PIN_OR_RESULT_MISMATCH"),
            ({"libpython_sha256": "sensitive"}, "RECEIPT_PIN_OR_RESULT_MISMATCH"),
            ({"page_size_bytes": 8192}, "RECEIPT_ANDROID_CONTEXT_INVALID"),
            ({"synthetic_trials": [{"matched_frames": 5, "process_wall_seconds": float("nan")}] * 3},
             "RECEIPT_TRIALS_INVALID"),
        ):
            with self.subTest(change=change), self.assertRaisesRegex(ValueError, f"^{error}$"):
                audit.verify(json.dumps({**example_receipt(), **change}).encode())

    def test_duplicate_keys_and_size(self):
        with self.assertRaisesRegex(ValueError, "^RECEIPT_JSON_INVALID$"):
            audit.verify(b'{"status":"bad","status":"passed"}')
        with self.assertRaisesRegex(ValueError, "^RECEIPT_SIZE_INVALID$"):
            audit.verify(b"x" * (audit.MAX_RECEIPT + 1))

    def test_original_host_verification_before_import(self):
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            host = root / "host/quant_lab"
            host.mkdir(parents=True)
            payload = b"verified bytes"
            helper = host / "tool.py"
            helper.write_bytes(payload)
            manifest = (hashlib.sha256(payload).hexdigest() + "  host/quant_lab/tool.py\n").encode()
            (root / "SHA256SUMS.txt").write_bytes(manifest)
            with patch.object(direct, "HOST_MANIFEST_SHA256", hashlib.sha256(manifest).hexdigest()):
                self.assertEqual(direct.verify_host(root), host)
                extra = host / "extra.py"
                extra.write_bytes(b"never imported")
                with self.assertRaisesRegex(direct.DirectError, "^DIRECT_HOST_INTEGRITY_FAILED$"):
                    direct.verify_host(root)
                extra.unlink()
                helper.write_bytes(b"changed")
                with self.assertRaisesRegex(direct.DirectError, "^DIRECT_HOST_INTEGRITY_FAILED$"):
                    direct.verify_host(root)
                helper.unlink()
                helper.symlink_to(root / "SHA256SUMS.txt")
                with self.assertRaisesRegex(direct.DirectError, "^DIRECT_HOST_INTEGRITY_FAILED$"):
                    direct.verify_host(root)
