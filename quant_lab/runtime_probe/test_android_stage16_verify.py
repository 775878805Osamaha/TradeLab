import hashlib
import json
import io
import tarfile
from pathlib import Path
import shutil
import tempfile
import unittest

from runtime_probe.android_stage12_bundle import NATIVE
from runtime_probe.android_stage15_package import REQUIRED
from runtime_probe.android_stage16_verify import (
    _device_name, verify_round_trip, verify_round_trip_stream, verify_staged,
)


class StagedVerificationTest(unittest.TestCase):
    def setUp(self):
        td = tempfile.TemporaryDirectory()
        self.addCleanup(td.cleanup)
        self.root = Path(td.name)
        self.abi = "arm64-v8a"
        files = {}
        for name in ("probe/" + name for name in (*NATIVE, "manifest.json")):
            self._file(name, files)
        for name in ("python/lib/" + name for name in REQUIRED):
            self._file(name, files)
        self.receipt = self.root / "package-receipt.json"
        self.expected = {"abi": self.abi, "files": files}
        self.sha = self._seal()

    def _file(self, name, files):
        data = name.encode()
        target = self.root / name
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_bytes(data)
        files[name] = {"size": len(data), "sha256": hashlib.sha256(data).hexdigest()}

    def _seal(self):
        raw = json.dumps(self.expected).encode()
        self.receipt.write_bytes(raw)
        return hashlib.sha256(raw).hexdigest()

    def test_authentic_manifest_maps_both_transfer_roots(self):
        result = dict(verify_staged(self.root, self.sha, self.abi))
        for name, record in self.expected["files"].items():
            self.assertEqual(result[name.removeprefix("probe/")], record["sha256"])
        self.assertEqual(len(result), len(self.expected["files"]))

    def test_wrong_abi_cannot_verify(self):
        with self.assertRaisesRegex(ValueError, "ABI"):
            verify_staged(self.root, self.sha, "x86_64")

    def test_changed_library_cannot_verify(self):
        p = self.root / "python/lib/libpython3.14.so"
        p.write_bytes(b" " * p.stat().st_size)
        with self.assertRaisesRegex(ValueError, "audited bytes"):
            verify_staged(self.root, self.sha, self.abi)

    def test_resealed_payload_cannot_verify_with_old_pin(self):
        name = "probe/manifest.json"
        value = b"{}"
        (self.root / name).write_bytes(value)
        self.expected["files"][name] = {"size": len(value), "sha256": hashlib.sha256(value).hexdigest()}
        self._seal()
        with self.assertRaisesRegex(ValueError, "SHA-256 mismatch"):
            verify_staged(self.root, self.sha, self.abi)

    def test_extra_file_cannot_verify(self):
        (self.root / "probe/surprise.py").touch()
        with self.assertRaisesRegex(ValueError, "inventory"):
            verify_staged(self.root, self.sha, self.abi)

    def test_contained_link_cannot_replace_identical_bytes(self):
        target = self.root / "probe" / NATIVE[0]
        renamed = target.with_name("alias")
        target.rename(renamed)
        target.symlink_to(renamed.name)
        self.expected["files"]["probe/alias"] = self.expected["files"]["probe/" + NATIVE[0]]
        with self.assertRaisesRegex(ValueError, "audited bytes"):
            verify_staged(self.root, self._seal(), self.abi)

    def test_guest_path_collision_cannot_verify(self):
        self._file("probe/python/lib/libpython3.14.so", self.expected["files"])
        with self.assertRaisesRegex(ValueError, "audited bytes"):
            verify_staged(self.root, self._seal(), self.abi)

    def test_round_trip_rejects_changed_guest_bytes_and_inventory(self):
        td = tempfile.TemporaryDirectory()
        self.addCleanup(td.cleanup)
        base = Path(td.name)
        guest = base / "guest"
        expected = base / "sha256.txt"
        pairs = verify_staged(self.root, self.sha, self.abi)
        expected.write_text("".join(f"{sha}  {name}\n" for name, sha in pairs), encoding="ascii")
        shutil.copytree(self.root / "probe", guest)
        shutil.copytree(self.root / "python", guest / "python")
        self.assertEqual(verify_round_trip(guest, expected), len(pairs))
        manifest = guest / "manifest.json"
        manifest.write_bytes(b"edited")
        with self.assertRaisesRegex(ValueError, "SHA-256 mismatch"):
            verify_round_trip(guest, expected)
        manifest.unlink()
        with self.assertRaisesRegex(ValueError, "inventory"):
            verify_round_trip(guest, expected)

    def test_round_trip_stream_validates_every_file_without_extraction(self):
        checksums = self.root / "checksums"
        pairs = verify_staged(self.root, self.sha, self.abi)
        checksums.write_text("".join(f"{sha}  {name}\n" for name, sha in pairs), encoding="ascii")

        def make_archive(variant=None):
            stream = io.BytesIO()
            with tarfile.open(fileobj=stream, mode="w") as tar:
                for source in sorted(self.expected["files"]):
                    name = "./" + source.removeprefix("probe/")
                    payload = (self.root / source).read_bytes()
                    if source == "probe/manifest.json":
                        if variant == "missing":
                            continue
                        if variant == "corrupt":
                            payload += b"altered"
                    info = tarfile.TarInfo(name)
                    info.size = len(payload)
                    tar.addfile(info, io.BytesIO(payload))
                    if variant == "duplicate":
                        tar.addfile(info, io.BytesIO(payload))
                if variant in ("link", "unexpected"):
                    info = tarfile.TarInfo("./surprise")
                    if variant == "link":
                        info.type = tarfile.SYMTYPE
                        info.linkname = "/other"
                    tar.addfile(info)
            stream.seek(0)
            return stream

        self.assertEqual(verify_round_trip_stream(make_archive(), checksums), len(pairs))
        for bad in ("missing", "corrupt", "duplicate", "link", "unexpected"):
            with self.subTest(bad=bad), self.assertRaises(ValueError):
                verify_round_trip_stream(make_archive(bad), checksums)

    def test_duplicate_round_trip_record_is_invalid(self):
        expected = self.root / "checksums"
        expected.write_text(("1" * 64 + "  probe.json\n") * 2, encoding="ascii")
        with self.assertRaisesRegex(ValueError, "duplicate"):
            verify_round_trip(self.root, expected)

    def test_disallow_escaped_or_unsafe_checksum_paths(self):
        for path in ("probe/../odd", "probe//odd", "probe/line break", "probe/x\n", "probe/."):
            with self.assertRaisesRegex(ValueError, "path"):
                _device_name(path)
