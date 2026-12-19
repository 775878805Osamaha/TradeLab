"""Isolated storage authorization under Linux; not Android/linker evidence."""
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest
from types import SimpleNamespace
from unittest.mock import patch

from . import android_preview_replay as host
from .android_preview_replay import PreviewReplayProtocol, android_replay
from .native_wire import new_replay_checked


def scope(symbol="SYNTH:PRIMARY"):
    return {"series": {"symbol": symbol, "timeframe": "1", "rows": [
        [i * 60000, (i + 1) * 60000, i + 1, i + 2, i, i + 1, 1, True] for i in range(21)
    ]}, "scripts": [{"key": "indicator", "source": "//@version=6\nindicator('preview')\nplot(close)",
                    "inputs": {}, "statement_budget": 10000}], "stride": 8, "checkpoints": 0}


def invoke(protocol, command, **fields):
    return protocol.handle(dict(version=1, command=command, generation=protocol.generation, **fields))


class AndroidPreviewReplayTest(unittest.TestCase):
    def test_verified_reopen_does_not_publish_future_or_reuse_other_context(self):
        with TemporaryDirectory() as d:
            path = Path(d)
            old = PreviewReplayProtocol(path)
            self.assertTrue(invoke(old, "open", **scope())["ok"])
            self.assertTrue(invoke(old, "prepare_index", targets=[8, 16, 21])["ok"])
            self.assertEqual(old.session.cursor, 0)
            self.assertEqual(invoke(old, "verify_index")["index_audit"], {"checked": 3, "rejected": 0})
            a = invoke(old, "seek", cursor=17)
            self.assertTrue(a["ok"])
            del old
            new = PreviewReplayProtocol(path)
            self.assertTrue(invoke(new, "open", **scope())["ok"])
            self.assertEqual(new.session.cursor, 0)
            self.assertEqual(invoke(new, "verify_index")["index_audit"], {"checked": 3, "rejected": 0})
            b = invoke(new, "seek", cursor=17)
            self.assertEqual(a, b)
            self.assertEqual(new.session.checkpoint_restore_status[0], "disk")
            self.assertTrue(invoke(new, "open", **scope("SYNTH:SECONDARY"))["ok"])
            self.assertEqual(invoke(new, "verify_index")["index_audit"], {"checked": 0, "rejected": 0})

    def test_local_index_cap_and_explicit_scope(self):
        with TemporaryDirectory() as d:
            local = PreviewReplayProtocol(Path(d))
            self.assertTrue(invoke(local, "open", **scope())["ok"])
            self.assertFalse(invoke(local, "prepare_index", targets=list(range(1, 18)))["ok"])
            self.assertFalse(invoke(local, "prepare_index", targets=[22])["ok"])
            self.assertEqual(invoke(local, "verify_index")["index_audit"], {"checked": 0, "rejected": 0})
            prepared = invoke(local, "prepare_index", targets=[8, 16, 21])
            self.assertEqual((prepared["cursor"], prepared["length"], prepared["indexed_targets"]), (0, 21, 3))
            self.assertEqual(invoke(local, "verify_index")["index_audit"], {"checked": 3, "rejected": 0})
            self.assertEqual(local.session.cursor, 0)

    def test_stage_classification_redacts_local_paths(self):
        for name, expected in (("_native_bindings", 5), ("_private_directory", 6),
                               ("PreviewReplayProtocol", 7)):
            with self.subTest(name), patch.object(host.sys, "platform", "android"), \
                    patch.object(host, "_native_bindings", return_value=(None,) * 4), \
                    patch.object(host, "_private_directory", return_value=None), \
                    patch.object(host, name,
                                 side_effect=PermissionError("/private/DO_NOT_EXPORT")):
                self.assertEqual(new_replay_checked(), (None, expected))

    def test_bad_store_never_installs_global_runtime_hooks(self):
        with TemporaryDirectory() as tmp:
            directory = Path(tmp) / "replay-packs"
            directory.mkdir(0o755)
            # Mode is explicitly broad even if the harness umask is restrictive.
            directory.chmod(0o755)
            codec = SimpleNamespace(_native_bind_prevalidated=None)
            segments = SimpleNamespace(decode_binary=None)
            with patch.object(host.sys, "platform", "android"), \
                    patch.object(host, "_private_directory", return_value=directory), \
                    patch.object(host, "_native_bindings",
                                 return_value=(codec, segments, object(), object())):
                self.assertEqual(new_replay_checked(), (None, 7))
            self.assertIsNone(codec._native_bind_prevalidated)
            self.assertIsNone(segments.decode_binary)
            self.assertFalse((directory / ".seal").exists())
            self.assertEqual(directory.stat().st_mode & 0o777, 0o755)

    def test_desktop_cannot_activate_android_host_store(self):
        with self.assertRaises(RuntimeError):
            android_replay()


if __name__ == "__main__":
    unittest.main()
