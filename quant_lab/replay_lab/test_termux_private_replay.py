"""Local no-private-data receipt/pinning tests; no phone is simulated as evidence."""
from hashlib import sha256
import json
from pathlib import Path
import tempfile
import unittest

import termux_private_replay as launcher
from verify_termux_private_replay import verify


class PrivateTermuxDeckTest(unittest.TestCase):
    def test_path_allowlist_excludes_index_or_unapproved_bins(self):
        for rel in ("private/ahv.pine", "private/oracle1.json", "engine/runtime_probe/contract.py"):
            self.assertTrue(launcher._relative_allowed(rel))
        for rel in ("private/unapproved.pine", "engine/../pine_x.py", "replay-index/cache.tlp", "engine/malicious.so"):
            self.assertFalse(launcher._relative_allowed(rel))

    def test_bad_manifest_fails_before_copy(self):
        with tempfile.TemporaryDirectory() as root:
            root = Path(root)
            (root / "manifest.json").write_bytes(b"{}")
            (root / "staged").mkdir()
            with self.assertRaisesRegex(ValueError, "MANIFEST_SHA256_MISMATCH"):
                launcher._stage(root, root / "staged", "1" * 64)
            self.assertFalse(list((root / "staged").iterdir()))

    def test_symlink_and_wrong_fd_type_fail(self):
        with tempfile.TemporaryDirectory() as root:
            root = Path(root)
            source = root / "source"
            source.write_bytes(b"a")
            link = root / "link"
            link.symlink_to(source)
            with self.assertRaises(OSError):
                launcher._local_bytes(link, 10)
            with self.assertRaises((ValueError, OSError)):
                launcher._local_bytes(root, 10)

    def test_linux_receipts_cannot_satisfy_android_gate(self):
        with tempfile.TemporaryDirectory() as root:
            root = Path(root)
            manifest = sha256(b"synthetic manifest").hexdigest()
            tree = "e" * 40
            context = {"execution": "linux_host_smoke_not_android", "machine": "x86_64", "page_bytes": 4096}
            paths = [root / f"{case}.json" for case in ("build", "seek")]
            build = {
                "retained_anchors": 638, "bars": 11481, "closed": 238, "fills": 461,
                "rejections": 0, "evictions": 0, "budget_bytes": 64 << 20,
                "pack_budget": 24, "max_pack_bytes": 8 << 20, "exact_disk_bytes": 59 << 20,
            }
            seek = {
                "actions": 4170, "matched": 4170, "output_sha256": launcher.SEEK_DIGEST,
                "index_anchors": 638, "plain_c_decoder_calls": 3200, "max_seconds": .75,
                "wall_seconds": 20, "cpu_seconds": 18, "peak_rss_kib": 64,
                "latency": {"actions":4170,"median_ms":225,"p95_ms":370,"p99_ms":420},
                "groups": {"arbitrary_indexed":{"actions":3364,"median_ms":300,
                           "p95_ms":430,"p99_ms":495,"max_seconds":.74}},
            }
            rows = []
            for case, file, result in zip(("build", "seek"), paths, (build, seek)):
                common = {"schema": 1, "case": case, "deck_manifest_sha256": manifest,
                          "git_tree": tree, "platform": context, "result": result,
                          "wall_seconds": 30, "cpu_seconds": 15, "peak_rss_kib": 100}
                rows.append(common)
                file.write_text(json.dumps(common), encoding="utf8")
            self.assertEqual(verify(*paths, manifest, tree, linux=True)["status"], "linux_reference_verified")
            with self.assertRaisesRegex(ValueError, "expected ARM64 Termux"):
                verify(*paths, manifest, tree)
            self.assertIsNone(verify(*paths, manifest, tree, linux=True)
                              ["latency"]["physical_android_performance_gate_passed"])
            seek["groups"]["arbitrary_indexed"]["p99_ms"] = 550
            paths[1].write_text(json.dumps(rows[1]), encoding="utf8")
            slow = verify(*paths, manifest, tree, linux=True)
            self.assertTrue(slow["parity_passed"])
            self.assertFalse(slow["latency"]["numeric_targets_met"])
            seek["matched"] -= 1
            paths[1].write_text(json.dumps(rows[1]), encoding="utf8")
            with self.assertRaisesRegex(ValueError, "full plain C replay parity differs"):
                verify(*paths, manifest, tree, linux=True)
