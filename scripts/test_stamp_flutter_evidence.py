import json
from hashlib import sha256
from pathlib import Path
import struct
import tempfile
import unittest

from stamp_flutter_evidence import manifest, PNG


class EvidenceManifestTest(unittest.TestCase):
    def setUp(self):
        self.root = Path(self.enterContext(tempfile.TemporaryDirectory()))
        self.head = "a" * 40
        self.fixture = PNG + b"\x00\x00\x00\x0dIHDR" + struct.pack(">II", 430, 1000)

    def test_sorted_source_hash_dimensions_and_checkout_label(self):
        for name in ["z.png", "a.png"]:
            (self.root / name).write_bytes(self.fixture)
        first = manifest(self.root, self.head, self.head)
        self.assertTrue(first["head_matches_checkout"])
        self.assertFalse(first["android_verified"] or first["device_fps_verified"])
        self.assertEqual(first["images"][0]["sha256"], sha256(self.fixture).hexdigest())
        self.assertEqual([row["file"] for row in first["images"]], ["a.png", "z.png"])
        self.assertEqual((first["images"][0]["width"], first["images"][0]["height"]), (430, 1000))
        merged = manifest(self.root, self.head, "b" * 40)
        self.assertFalse(merged["head_matches_checkout"])
        self.assertEqual(json.dumps(first), json.dumps(manifest(self.root, self.head, self.head)))

    def test_empty_non_png_and_invalid_sha_fail(self):
        with self.assertRaisesRegex(ValueError, "bounded set"):
            manifest(self.root, self.head, self.head)
        (self.root / "a.png").write_bytes(b"not a PNG")
        with self.assertRaisesRegex(ValueError, "Invalid bounded PNG"):
            manifest(self.root, self.head, self.head)
        with self.assertRaisesRegex(ValueError, "full workflow"):
            manifest(self.root, "cafe", self.head)

    def test_rejects_unreasonable_dimensions_and_links(self):
        path = self.root / "a.png"
        path.write_bytes(self.fixture[:16] + struct.pack(">II", 4097, 1000))
        with self.assertRaisesRegex(ValueError, "dimensions"):
            manifest(self.root, self.head, self.head)
        path.unlink()
        path.symlink_to("not-there.png")
        with self.assertRaisesRegex(ValueError, "regular capture"):
            manifest(self.root, self.head, self.head)
