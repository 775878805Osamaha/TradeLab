from pathlib import Path
import os
import subprocess
import hashlib
import sys
import tempfile
import unittest
from unittest.mock import patch

from runtime_probe.android_stage18_device import PAGE_COMMAND, doctor, parity_receipt, preflight, run


FINGERPRINT = "Android/Pixel/Pixel_Device"
BOOT = "12dca8b2-58ac-4a2d-b735-4353641358e3"
DEVICE = {
    ("get-state",): "device", ("shell", "getprop ro.product.cpu.abi"): "arm64-v8a",
    ("shell", "uname -m"): "aarch64", ("shell", "getprop ro.build.version.sdk"): "35",
    ("shell", PAGE_COMMAND): "16384",
    ("shell", "getprop ro.build.fingerprint"): FINGERPRINT,
    ("shell", "cat /proc/sys/kernel/random/boot_id"): BOOT,
    ("shell", "getprop sys.boot_completed"): "1",
}


class AndroidDeviceGateTest(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        self.stage = self.root / "package"
        self.adb = Path("adb")
        self.pin = "f" * 64
        self.files = [("demo.txt", "9" * 64)]
        self.context = {
            "abi": "arm64-v8a", "kernel_machine": "aarch64", "android_api": 35,
            "page_size_bytes": 16384, "package_receipt_sha256": self.pin,
        }
        for name, returned in (("verify_staged", self.files), ("verify_bundle", 3)):
            mock = patch("runtime_probe.android_stage18_device." + name, return_value=returned)
            mock.start()
            self.addCleanup(mock.stop)

    def props(self, responses):
        def run_device(args, **kwargs):
            self.assertEqual(args[:3], ["adb", "-s", "device.test:5555"])
            self.assertEqual(kwargs["timeout"], 18)
            stdout = {**DEVICE, **responses}[tuple(args[3:])]
            return subprocess.CompletedProcess(args, 0, stdout + "\n", "")
        return patch("runtime_probe.android_stage18_device.subprocess.run", side_effect=run_device)

    def test_preflight_binds_exact_serial_and_only_reads(self):
        with self.props({
            ("get-state",): "device", ("shell", "getprop ro.product.cpu.abi"): "arm64-v8a",
            ("shell", "uname -m"): "aarch64", ("shell", "getprop ro.build.version.sdk"): "35",
            ("shell", PAGE_COMMAND): "16384",
        }):
            result = preflight(self.adb, "device.test:5555", self.stage, self.pin, "arm64-v8a", 16384)
        self.assertEqual(result["abi"], "arm64-v8a")
        self.assertEqual(result["verified_local_payload_files"], 1)
        self.assertEqual(result["verified_local_probe_manifest_files"], 3)

    def test_doctor_is_read_only_and_reports_current_boot_without_raw_id(self):
        with self.props({}):
            got = doctor(self.adb, "device.test:5555")
        self.assertEqual(got["boot_binding_sha256"],
                         hashlib.sha256(f"{FINGERPRINT}\n{BOOT}".encode()).hexdigest())
        self.assertNotIn(BOOT, str(got))
        self.assertEqual(got["page_size_bytes"], 16384)

    def test_doctor_rejects_incomplete_boot_or_malformed_boot_id(self):
        for changes in (
            {("shell", "getprop sys.boot_completed"): "0"},
            {("shell", "cat /proc/sys/kernel/random/boot_id"): "denied"},
        ):
            with self.subTest(changes), self.props(changes), self.assertRaisesRegex(ValueError, "boot"):
                doctor(self.adb, "device.test:5555")

    def test_boot_change_during_run_does_not_publish_even_if_child_status_is_zero(self):
        staged_boot = {**self.context, "boot_binding_sha256": "a" * 64}
        next_boot = {**staged_boot, "boot_binding_sha256": "b" * 64}
        module = "runtime_probe.android_stage18_device."
        output = self.root / "out"
        with (patch(module + "preflight", return_value=staged_boot),
              patch(module + "doctor", return_value=next_boot),
              patch(module + "parity_receipt") as seal,
              patch(module + "subprocess.Popen") as popen):
            popen.return_value.__enter__.return_value.wait.return_value = 0
            with self.assertRaisesRegex(ValueError, "changed"):
                run(self.adb, "device.test:5555", self.stage, self.pin, "arm64-v8a", 16384,
                    output, repeats=1, timeout=90)
            seal.assert_not_called()
            self.assertEqual(popen.call_args.kwargs["env"]["TL_HOST_PYTHON"], sys.executable)
            self.assertEqual(popen.call_args.kwargs["env"]["TL_EXPECTED_BOOT_BINDING"], "a" * 64)
        self.assertFalse(output.exists())

    def test_shell_boot_binding_blocks_before_any_device_write(self):
        prefix = self.stage / "python"
        (prefix / "lib/python3.14").mkdir(parents=True)
        bundle = self.stage / "probe"
        bundle.mkdir()
        (bundle / "manifest.json").write_text("{}")
        ledger = self.root / "device-read-log"
        fake_adb = self.root / "adb"
        fake_adb.write_text(f"""#!{sys.executable}
import os
import sys

command = " ".join(sys.argv[3:])
with open(os.environ["TRACE_ADB"], "a") as log:
    print(command, file=log)
props = {{
    "get-state": "device",
    "shell getprop ro.build.version.sdk": "35",
    "shell getprop ro.product.cpu.abi": "arm64-v8a",
    "shell getprop ro.build.fingerprint": {FINGERPRINT!r},
    "shell cat /proc/sys/kernel/random/boot_id": {BOOT!r},
}}
if command.startswith("shell getconf PAGE_SIZE"):
    print("16384")
elif command in props:
    print(props[command])
else:
    sys.exit("unexpected simulated device command")
""")
        fake_adb.chmod(0o700)
        shim = self.root / "host-python"
        shim.write_text(f"""#!/usr/bin/env bash
if [[ "$1" == '-c' ]]; then exec {sys.executable!r} "$@"; fi
# Cryptographic fixture checks are covered independently; keep this transport test stubbed.
if [[ "$1" == '-' ]]; then cat >/dev/null; fi
""")
        shim.chmod(0o700)
        runner = Path(__file__).with_name("android_stage12_adb.sh")
        result = subprocess.run(
            ["bash", str(runner), str(fake_adb), "unit-test", str(prefix), str(bundle),
             str(self.root / "result")],
            text=True, capture_output=True, timeout=10,
            env={**os.environ, "TL_STAGED_ROOT": str(self.stage),
                 "TL_EXPECTED_ANDROID_PAGE_SIZE": "16384", "TL_PACKAGE_RECEIPT_SHA256": self.pin,
                 "TL_HOST_PYTHON": str(shim), "TRACE_ADB": str(ledger),
                 "TL_EXPECTED_BOOT_BINDING": "f" * 64},
        )
        self.assertEqual(result.returncode, 2)
        self.assertIn("no files pushed", result.stderr)
        device_commands = ledger.read_text()
        self.assertIn("boot_id", device_commands)
        self.assertNotIn("mktemp", device_commands)
        self.assertNotIn("push", device_commands)
        self.assertFalse((self.root / "result/parity-receipt.json").exists())

    def test_non_native_alias_and_wrong_page_rejected(self):
        common = {
            ("get-state",): "device", ("shell", "getprop ro.product.cpu.abi"): "arm64-v8a",
            ("shell", "getprop ro.build.version.sdk"): "35",
            ("shell", "uname -m"): "aarch64", ("shell", PAGE_COMMAND): "4096",
        }
        for command, value, failure in [
            (("shell", "getprop ro.product.cpu.abi"), "x86_64", "ABI mismatch"),
            (("shell", "uname -m"), "x86_64", "kernel architecture mismatch"),
            (("shell", PAGE_COMMAND), "4096", "page size mismatch"),
            (("get-state",), "unauthorized", "online/authorized"),
        ]:
            with self.subTest(failure=failure), self.props({**common, command: value}):
                with self.assertRaisesRegex(ValueError, failure):
                    preflight(self.adb, "device.test:5555", self.stage, self.pin, "arm64-v8a", 16384)

    def test_invalid_explicit_target_parameters_refused(self):
        for serial, page in [("", 4096), ("-e --transport-id 1", 4096), ("target", 8192)]:
            with self.subTest(serial=serial, page=page), self.assertRaises(ValueError):
                preflight(self.adb, serial, self.stage, self.pin, "arm64-v8a", page)

    def evidence(self):
        result = self.root / "guest"
        result.mkdir()
        expected = self.stage / "probe/vectors/expected.txt"
        expected.parent.mkdir(parents=True)
        expected.write_text('{"ok":false,"error_phase":"compile"}\n', encoding="utf8")
        files = {
            "guest.txt": f"primary_abi=arm64-v8a\nandroid_api=35\npage_size_bytes=16384\n"
                         f"package_receipt_sha256={self.pin}\n",
            "device_sha256.txt": f"{'9' * 64}  demo.txt\n",
            "device_checksum.log": "Verified 1 guest round-trip payload files (streamed tar).\n",
            "wall.tsv": "trial\tadb_guest_wall_seconds\n1\t1.000\n2\t1.100\n",
            "result-1.ndjson": '{"ok":false,"error":{"phase":"compile"}}\n',
            "result-2.ndjson": '{"ok":false,"error":{"phase":"compile"}}\n',
        }
        for name, content in files.items():
            (result / name).write_text(content, encoding="utf8")
        return result

    def test_evidence_checks_all_trials_and_rejects_changed_frames(self):
        result = self.evidence()
        audited = parity_receipt(self.stage, result, self.context, 2)
        self.assertEqual([trial["matching_frames"] for trial in audited["native_contract_trials"]], [1, 1])
        self.assertEqual(audited["verified_payload_files"], 1)
        (result / "result-2.ndjson").write_text('{"ok":false,"error":{"phase":"runtime"}}\n')
        with self.assertRaisesRegex(ValueError, "unexpected smoke frame"):
            parity_receipt(self.stage, result, self.context, 2)

    def test_evidence_changed_guest_and_altered_digest_rejected(self):
        result = self.evidence()
        guest = result / "guest.txt"
        original = guest.read_text()
        guest.write_text(original.replace("16384", "4096"))
        with self.assertRaisesRegex(ValueError, "metadata changed"):
            parity_receipt(self.stage, result, self.context, 2)
        guest.write_text(original)
        (result / "device_sha256.txt").write_text(f"{'a' * 64}  demo.txt\n")
        with self.assertRaisesRegex(ValueError, "pinned package"):
            parity_receipt(self.stage, result, self.context, 2)

    def test_refuse_overwriting_previous_evidence_or_unbounded_time(self):
        result = self.evidence()
        for dest, seconds in [(result, 30), (self.root / "new", 1000)]:
            with self.assertRaises(ValueError):
                run(self.adb, "device.test:5555", self.stage, self.pin, "arm64-v8a", 16384,
                    dest, repeats=2, timeout=seconds)
