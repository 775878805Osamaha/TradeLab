import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

from . import android_stage22_usb as usb

PIN = "a" * 64
FILES = [("python/lib/libpython3.14.so", "b" * 64), ("tradelab_pine_smoke", "c" * 64)]
CONTEXT = {"abi": "arm64-v8a", "kernel_machine": "aarch64", "android_api": 35,
           "page_size_bytes": 16384, "device_fingerprint": "omitted", "boot_binding_sha256": "d" * 64}
NATIVE = b'{"ok":true,"output_sha256":"reference","events":[],"drawings":[],"cursor":1}\n'


class USBRunnerTest(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        self.package = self.root / "cli"
        self.out = self.root / "out"
        for rel in ("python/lib/libpython3.14.so", "probe/tradelab_pine_smoke", "probe/vectors/expected.txt"):
            file = self.package / rel
            file.parent.mkdir(parents=True, exist_ok=True)
            file.write_bytes(NATIVE)
        self.addCleanup(patch.stopall)
        patch.object(usb, "verify_staged", return_value=FILES).start()
        patch.object(usb, "verify_bundle", return_value=2).start()
        self.assert_usb = patch.object(usb, "assert_usb").start()
        self.doctor = patch.object(usb, "doctor", return_value=CONTEXT).start()
        self.invoke = patch.object(usb, "_invoke", side_effect=self.adb).start()
        self.calls = []
        self.broken_transfer = self.partial_trial = self.failed_cleanup = False
        self.df = b"Filesystem      1K-blocks Used Available Use% Mounted on\n/dev/data 90000 20 89980 1% /data\n"
        self.remote = "/data/local/tmp/tradelab-stage22.AB12"

    def adb(self, _adb, *args, deadline):
        self.calls.append(args)
        if args[:2] == ("-d", "get-serialno"):
            return b"MyPrivateSerial\n"
        if args[2] == "push":
            return b""
        cmd = args[-1]
        if cmd.startswith("df -k"):
            return self.df
        if "getprop ro.build.version.release" == cmd:
            return b"15\n"
        if "mktemp" in cmd:
            return self.remote.encode() + b"\n"
        if "sha256sum " in cmd:
            if self.broken_transfer:
                return b""
            return "".join(f"{sha}  {rel}\n" for rel, sha in FILES).encode("ascii")
        if "LD_LIBRARY_PATH" in cmd:
            return b"" if self.partial_trial else NATIVE
        if "rm -rf" in cmd and self.failed_cleanup:
            raise ValueError("failed cleanup")
        return b""

    def invoke_run(self, output):
        return usb.run(Path("adb"), self.package, PIN, output, repeats=3)

    def test_wired_same_boot_hashes_and_parity_without_private_identifiers(self):
        result = self.invoke_run(self.out)
        raw = (self.out / "parity-receipt.json").read_bytes()
        self.assertEqual(json.loads(raw), result)
        self.assertEqual(result["status"], "passed")
        self.assertEqual(result["synthetic_trials"][0]["matched_frames"], 1)
        self.assertEqual(result["observed_inflight_cancellations_passed"], 3)
        self.assertFalse(any(text in raw for text in (b"MyPrivateSerial", b"omitted", b"boot_binding_sha256")))
        self.assertGreaterEqual(self.assert_usb.call_count, 4)
        self.assertTrue(self.calls[-1][-1].startswith("rm -rf"))

    def test_read_only_check_has_no_push_temp_or_execution(self):
        self.assertEqual(self.invoke_run(None)["status"], "preflight_only_no_execution")
        commands = " ".join(str(call) for call in self.calls)
        self.assertFalse(any(word in commands for word in ("push", "mktemp", "LD_LIBRARY_PATH")))

    def test_reject_insufficient_free_space_before_push(self):
        self.df = b"Filesystem 1K-blocks Used Available Use% Mounted on\n/dev/data 12 11 1 91% /data\n"
        with self.assertRaisesRegex(ValueError, "insufficient"):
            self.invoke_run(self.out)
        self.assertFalse(self.out.exists())

    def test_reject_nonarm_and_nonlocal_adb_before_push(self):
        with patch.dict("os.environ", {"ADB_SERVER_SOCKET": "tcp:nonlocal:5037"}):
            with self.assertRaisesRegex(ValueError, "local"):
                self.invoke_run(self.out)
        self.doctor.return_value = {**CONTEXT, "abi": "x86_64", "kernel_machine": "x86_64"}
        with self.assertRaisesRegex(ValueError, "ARM64"):
            self.invoke_run(self.out)
        self.assertFalse(self.out.exists())

    def test_bad_transfer_and_partial_trial_never_write_receipt(self):
        self.broken_transfer = True
        with self.assertRaisesRegex(ValueError, "verification failed"):
            self.invoke_run(self.out)
        self.assertFalse((self.out / "parity-receipt.json").exists())
        self.assertFalse(any("LD_LIBRARY_PATH" in call[-1] for call in self.calls))
        self.broken_transfer = False
        self.partial_trial = True
        with self.assertRaisesRegex(ValueError, "expected 1 result frames"):
            self.invoke_run(self.root / "partial")
        self.assertFalse((self.root / "partial" / "parity-receipt.json").exists())

    def test_cleanup_failure_never_writes_success(self):
        self.failed_cleanup = True
        with self.assertRaisesRegex(ValueError, "cleanup"):
            self.invoke_run(self.out)
        self.assertFalse((self.out / "parity-receipt.json").exists())

    def test_target_boot_change_never_pushes_or_writes_success(self):
        self.doctor.side_effect = (CONTEXT, {**CONTEXT, "boot_binding_sha256": "x"})
        with self.assertRaisesRegex(ValueError, "boot changed"):
            self.invoke_run(self.out)
        self.assertFalse((self.out / "parity-receipt.json").exists())
        self.assertFalse(any("push" in call for call in self.calls))


if __name__ == "__main__":
    unittest.main()
