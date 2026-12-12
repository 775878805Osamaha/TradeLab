from collections import deque
from decimal import Decimal
from hashlib import sha256
import json
from pathlib import Path
import struct
from tempfile import TemporaryDirectory
from types import MappingProxyType
import unittest

from replay_lab import termux_direct_capture as witness
from replay_lab.termux_native_tape import _compile
from pine_replay_checkpoint_binary import encode_binary
from pine_replay_checkpoint_codec import _BY_CLASS, _decimal, CheckpointError, encode_graph, ref_type
from pine_replay_segment_acceptance import _layout
from pine_ta_window import TAScalarWindow


class DirectBuildWitnessTests(unittest.TestCase):
    def setUp(self):
        folder = TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.root = Path(folder.name)
        self.native = _compile(Path(__file__).with_name("native_tape.c"), self.root, host_smoke=True)

    def _capture(self, root):
        return self.native.capture_binary(root, 8 << 20, CheckpointError, None, _BY_CLASS,
            (MappingProxyType, deque, TAScalarWindow, Decimal), _decimal, ref_type)

    def test_flat_reference_chain_beyond_python_recursion_and_numeric_boundary(self):
        root = []
        cursor = root
        for _ in range(1500):
            following = []
            cursor.append(following)
            cursor = following
        cursor.extend((root, -(1 << 63), (1 << 63) - 1, -0.0, 5e-324, 1.7976931348623157e308))
        self.assertEqual(self._capture(root), encode_binary(encode_graph(root), 8 << 20))
        for bad in (-(1 << 63) - 1, 1 << 63, float("nan"), float("-inf"), Decimal("Infinity")):
            with self.subTest(bad=bad), self.assertRaises(CheckpointError):
                self._capture([bad])

    def test_audit_rejects_corruption_digest_and_cancel_without_mutating_packs(self):
        route = "b" * 64
        path = self.root / "index"
        wire = self._capture(["authenticated", {"count": 1}])
        digest = sha256(struct.pack(">II", 3, len(wire)) + sha256(wire).digest()).hexdigest()
        with _layout(path, 48, "binary-dense") as index:
            index._put_binary_tape(route, 3, wire)
        file, = path.glob("*.tlp")
        snapshot = file.read_bytes()
        report = {"route": route, "bars": 48}
        def audit(pin=digest, module=self.native):
            return witness._audit(path, report, module, expected_positions=(3,),
                                  digest=pin, raw_bytes=len(wire))
        self.assertEqual(audit()["authenticated_records"], 1)
        with self.assertRaisesRegex(ValueError, "CANONICAL_CHECKPOINT_BYTES_MISMATCH"):
            audit("0" * 64)

        class Cancel:
            def decode(self, *_):
                raise KeyboardInterrupt

        with self.assertRaises(KeyboardInterrupt):
            audit(module=Cancel())
        self.assertEqual(file.read_bytes(), snapshot)
        file.write_bytes(snapshot[:-1] + bytes([snapshot[-1] ^ 1]))
        with self.assertRaises(CheckpointError):
            audit()
        self.assertNotEqual(file.read_bytes(), snapshot)

    def test_independent_manifest_pin_required_before_reading_members(self):
        bundle = self.root / "bundle"
        bundle.mkdir()
        runner = witness._helper(Path(__file__).parent.resolve())
        raw = json.dumps({"schema": 1, "source_base": witness.BASE, "git_tree": "a" * 40, "files": {}}).encode()
        (bundle / "engine-manifest.json").write_bytes(raw)
        with self.assertRaisesRegex(ValueError, "ENGINE_MANIFEST_SHA256_MISMATCH"):
            witness._stage_engine(bundle, self.root / "not-created", "x" * 64, runner)
        with self.assertRaisesRegex(ValueError, "ENGINE_MANIFEST_SCHEMA_INVALID"):
            witness._stage_engine(bundle, self.root / "not-created", sha256(raw).hexdigest(), runner)
        self.assertFalse((self.root / "not-created").exists())


if __name__ == "__main__":
    unittest.main()
