"""Tests for offline payload scoping, ABI rejection, and package integrity."""
from pathlib import Path
import tempfile
import unittest

from .android_stage12_bundle import NATIVE, bundle, elf_abi, local_sources, verify_bundle

MODULE_ROOT = Path(__file__).resolve().parents[1]


def _test_header(machine):
    return (b"\x7fELF\x02\x01\x01" + bytes(9) +
            (3).to_bytes(2, "little") + machine.to_bytes(2, "little"))


class AndroidStage12BundleTest(unittest.TestCase):
    def test_dependencies_do_not_include_other_quant_or_private_fixtures(self):
        graph = local_sources(MODULE_ROOT)
        self.assertIn("pine_feed_context.py", graph)
        self.assertIn("runtime_probe/native_wire.py", graph)
        for rel in graph:
            self.assertTrue(rel.startswith(("pine_", "runtime_probe/")))
            self.assertTrue(rel.endswith(".py"))
            self.assertNotIn("test_", rel)

    def test_manifest_integrity_and_device_abi(self):
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            for name in NATIVE:
                (root / name).write_bytes(_test_header(62))
            payload = root / "payload"
            full = bundle(payload, root)
            self.assertEqual(full["abi"], "x86_64")
            self.assertEqual(verify_bundle(payload, "x86_64"), len(full["files"]))
            with self.assertRaises(ValueError):
                verify_bundle(payload, "arm64-v8a")
            self.assertEqual(elf_abi(payload / NATIVE[0]), "x86_64")
            (payload / "extra.txt").write_text("untracked")
            with self.assertRaises(ValueError):
                verify_bundle(payload, "x86_64")
            (root / NATIVE[1]).write_bytes(_test_header(183))
            with self.assertRaises(ValueError):
                bundle(root / "wrong", root)

    def test_rejects_symlink_module_and_unexpected_local_import(self):
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            package = root / "runtime_probe"
            package.mkdir()
            for name in ("__init__", "native_wire", "worker", "contract"):
                (package / (name + ".py")).write_text("")
            (package / "worker.py").write_text("import unapproved\n")
            (root / "unapproved.py").write_text("")
            with self.assertRaises(ValueError):
                local_sources(root)
            (package / "worker.py").unlink()
            (package / "worker.py").symlink_to(root / "unapproved.py")
            with self.assertRaises(ValueError):
                local_sources(root)
