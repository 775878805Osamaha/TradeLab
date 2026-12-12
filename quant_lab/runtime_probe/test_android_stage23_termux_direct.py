from pathlib import Path
import json
import os
import subprocess
import tempfile
import unittest
from unittest.mock import patch

from runtime_probe import android_stage22_usb as usb
from runtime_probe import android_stage23_termux_direct as direct


class DirectRunnerTest(unittest.TestCase):
    def test_private_path_not_shared(self):
        self.assertTrue(direct.PRIVATE_HOME.fullmatch("/data/data/com.termux/files/home"))
        self.assertTrue(direct.PRIVATE_HOME.fullmatch("/data/user/0/com.termux/files/home"))
        for name in ("/storage/emulated/0/Download", "/data/local/tmp",
                     "/data/data/com.thirdparty/files/home", "/data/data/com.termux/files/home/extra"):
            self.assertFalse(direct.PRIVATE_HOME.fullmatch(name))

    def test_environment_and_exec_arguments_are_closed(self):
        root, result = Path("/tmp/app"), Path("/tmp/fake")
        with patch.dict(os.environ, {"ADB_VENDOR_KEYS": "sensitive", "LD_PRELOAD": "sensitive",
                                     "PYTHONPATH": "sensitive"}), patch.object(
            direct.subprocess, "run", return_value=subprocess.CompletedProcess([], 0, b"result", b"")
        ) as child, patch.object(direct.Path, "write_bytes") as write:
            direct.native_trial(root, result, ["vectors/historical.json"])
        args = child.call_args
        self.assertEqual(args.args[0], ["/tmp/app/cli/probe/tradelab_pine_smoke",
                         "/tmp/app/cli/python", "/tmp/app/cli/probe/modules", "vectors/historical.json"])
        self.assertEqual(args.kwargs["cwd"], root / "cli/probe")
        self.assertNotIn("sensitive", str(args.kwargs["env"]))
        self.assertEqual(args.kwargs["stdin"], subprocess.DEVNULL)
        self.assertEqual(args.kwargs["timeout"], 40)
        write.assert_called_once_with(b"result")

    def test_error_codes_never_report_sensitive_stderr(self):
        for failure, code in ((PermissionError("sensitive"), "DIRECT_EXEC_DENIED"),
                              (FileNotFoundError("sensitive"), "DIRECT_LINKER_UNAVAILABLE"),
                              (subprocess.TimeoutExpired(["sensitive"], 1), "DIRECT_NATIVE_TIMEOUT"),
                              (subprocess.CompletedProcess([], 1, b"", b"runtime init failed: sensitive"), "DIRECT_CPYTHON_INIT_FAILED"),
                              (subprocess.CompletedProcess([], 1, b"", b"CANNOT LINK EXECUTABLE sensitive"), "DIRECT_LINKER_UNAVAILABLE"),
                              (subprocess.CompletedProcess([], 1, b"", b"sensitive"), "DIRECT_NATIVE_FAILED")):
            with self.subTest(code=code), patch.object(direct.subprocess, "run",
                    side_effect=(lambda *args, **kwargs: failure) if not isinstance(failure, Exception) else failure):
                with self.assertRaises(direct.DirectError) as error:
                    direct.native_trial(Path("/tmp/app"), Path("/tmp/fake"), [])
                self.assertEqual(str(error.exception), code)

    def test_receipt_after_three_trials_only_and_clean_failure(self):
        files = (("tradelab_pine_smoke", "a"), ("python/lib/libpython3.14.so", "b"))
        for fail in (False, True):
            with self.subTest(fail=fail), tempfile.TemporaryDirectory() as temp:
                root = Path(temp)
                with patch.object(direct, "android_context", return_value={"android_api": 33}), \
                     patch.object(direct.os, "access", return_value=True), \
                     patch.object(usb, "verify_staged", return_value=files), \
                     patch.object(usb, "verify_bundle", return_value=3), \
                     patch.object(usb, "digest", return_value="oracle"), \
                     patch.object(usb, "compare", side_effect=[5, ValueError("sensitive")] if fail else [5, 5, 5]), \
                     patch.object(direct, "native_trial", return_value=1.0) as child:
                    self.assertEqual(direct.execute("check", root)["status"], "preflight_only_no_execution")
                    self.assertFalse((root / "guest-direct").exists())
                    child.assert_not_called()
                    if fail:
                        with self.assertRaisesRegex(direct.DirectError, "^DIRECT_ORACLE_MISMATCH$"):
                            direct.execute("run", root)
                        self.assertFalse((root / "guest-direct").exists())
                    else:
                        receipt = direct.execute("run", root)
                        self.assertEqual(receipt["transport"], "termux_private_direct")
                        self.assertEqual([t["matched_frames"] for t in receipt["synthetic_trials"]], [5, 5, 5])
                        self.assertEqual(receipt["prestart_cancellations_passed"], 3)
                        self.assertEqual(receipt["observed_inflight_cancellations_passed"], 3)
                        self.assertEqual(json.loads((root / "guest-direct/parity-receipt.json").read_bytes()), receipt)
                        self.assertEqual(set(p.name for p in (root / "guest-direct").iterdir()), {"parity-receipt.json"})
                        with self.assertRaisesRegex(direct.DirectError, "^DIRECT_OUTPUT_EXISTS$"):
                            direct.execute("run", root)
