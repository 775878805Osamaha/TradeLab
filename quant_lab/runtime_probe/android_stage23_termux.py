"""TradeLab synthetic CLI on the same phone via paired, loopback-only wireless ADB."""
from __future__ import annotations

import argparse
from getpass import GetPassWarning, getpass
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import time
import warnings

from . import android_stage22_usb as usb

PIN = "0c65a339819d53e91711688916bff825e2fece3d180bd22b7dee47775bed8b2d"
SCOPE = "same-phone Termux loopback Android ARM64 Native CLI; synthetic only; no APK, Flutter, or device UI"
HOST = "127.0.0.1"
SERVER_PORT = "5039"
GETPROP = "/system/bin/getprop"
ADB_ENV = (
    "ADB_SERVER_SOCKET", "ANDROID_ADB_SERVER_ADDRESS", "ANDROID_ADB_SERVER_PORT", "ADB_SERVER_PORT",
    "ADB_VENDOR_KEYS", "ADB_TRACE", "ANDROID_SERIAL", "ADB_MDNS_AUTO_CONNECT", "ADB_LOCAL_TRANSPORT_MAX_PORT",
)


def local_endpoint(port: str) -> str:
    if (not re.fullmatch(r"[0-9]{1,5}", port) or not 1024 <= int(port) <= 65535
            or int(port) in (5037, 5039, 5555)):
        raise ValueError("أدخل رقم منفذ التصحيح المعروض فقط، ولا تدخل عنوان IP.")
    return f"{HOST}:{int(port)}"


def _local_property(key: str) -> str:
    return subprocess.run([GETPROP, key], check=True, capture_output=True,
                          text=True, timeout=5).stdout.strip()


def local_android() -> dict:
    if not Path(GETPROP).is_file() or not os.environ.get("TERMUX_VERSION"):
        raise ValueError("شغّل هذا الملف داخل تطبيق Termux على هاتف Android.")
    sdk = _local_property("ro.build.version.sdk")
    abi = _local_property("ro.product.cpu.abi")
    fingerprint = _local_property("ro.build.fingerprint")
    if not re.fullmatch(r"[0-9]{2,4}", sdk) or int(sdk) < 30:
        raise ValueError("يلزم Android 11 أو أحدث والتصحيح اللاسلكي من إعدادات الهاتف.")
    if abi != usb.ABI or os.uname().machine != "aarch64":
        raise ValueError("يلزم Android ARM64 بنظام 64 بت.")
    if not fingerprint or len(fingerprint) > 512:
        raise ValueError("تعذر التحقق من النظام المحلي.")
    return {"android_api": int(sdk), "abi": abi, "device_fingerprint": fingerprint}


def session_command() -> tuple[str, ...]:
    prefix = Path(sys.executable).parent
    adb = prefix / "adb"
    if not adb.is_file() or not os.access(adb, os.X_OK):
        raise ValueError("ثبّت حزمة android-tools من مستودع Termux الرسمي.")
    # Keep device keys separate from any unrelated Termux ADB work.
    key_home = Path.home() / ".tradelab-termux-adb"
    key_home.mkdir(mode=0o700, exist_ok=True)
    if key_home.is_symlink() or (key_home.stat().st_mode & 0o077):
        raise ValueError("مجلد مفاتيح الاختبار ليس خاصًا. أوقف الاختبار.")
    for variable in ADB_ENV:
        os.environ.pop(variable, None)
    os.environ.update(ADB_MDNS_AUTO_CONNECT="0", ADB_LOCAL_TRANSPORT_MAX_PORT="5553",
                      ANDROID_USER_HOME=str(key_home), ANDROID_SDK_HOME=str(key_home), HOME=str(key_home))
    # AOSP binds tcp:localhost by default; pin it explicitly on a dedicated port.
    return (str(adb), "-L", f"tcp:localhost:{SERVER_PORT}")


def _bounded(adb, *argv) -> bytes:
    return usb._invoke(adb, *argv, deadline=time.monotonic() + 15)


def inspect_endpoint(adb, serial: str, local: dict):
    def check_target():
        if _bounded(adb, "-s", serial, "get-state").strip() != b"device":
            raise ValueError("الاتصال المحلي غير جاهز. تأكد من منفذ الاتصال، لا منفذ الاقتران.")
        if _bounded(adb, "-s", serial, "shell", "-T", "id -u").strip() != b"2000":
            raise ValueError("الاختبار يتطلب صلاحية Android shell العادية؛ لا يستخدم Root.")

    def check_context():
        current = usb._device_context(adb, serial)
        if any(current[key] != value for key, value in local.items()):
            raise ValueError("لم تُطابق قناة ADB نفس نظام Android المحلي.")
        return current

    return serial, check_target, check_context, SCOPE


def execute(adb, action: str, port: str | None, local: dict, package: Path, out: Path) -> dict | None:
    if action == "off":
        _bounded(adb, "kill-server")
        return None
    if port is None:
        raise ValueError("أدخل رقم المنفذ الذي يعرضه الهاتف.")
    serial = local_endpoint(port)
    if action == "pair":
        # Pass the code only on stdin; never accept it in argv or write a log.
        with warnings.catch_warnings():
            warnings.simplefilter("error", GetPassWarning)
            try:
                code = getpass("اكتب رمز الاقتران محليًا، لن يظهر أثناء الكتابة: ")
            except (EOFError, GetPassWarning) as error:
                raise ValueError("اكتب الرمز من شاشة Termux التفاعلية فقط.") from error
        if not re.fullmatch(r"[0-9]{6}", code):
            raise ValueError("رمز الاقتران يتكون من ستة أرقام.")
        result = subprocess.run([*adb, "pair", serial], input=(code + "\n").encode("ascii"),
                                capture_output=True, timeout=90, check=False)
        if result.returncode or b"Successfully paired" not in result.stdout:
            raise ValueError("الاقتران لم يكتمل. أبقِ نافذة رمز الاقتران مفتوحة وأعد المحاولة.")
        print("تم الاقتران المحلي. ارجع لشاشة التصحيح واستعمل رقم منفذ الاتصال.")
        return None
    _bounded(adb, "connect", serial)
    return usb.run(adb, package, PIN, out if action == "run" else None,
                   _transport=inspect_endpoint(adb, serial, local))


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("action", choices=("pair", "check", "run", "off"))
    parser.add_argument("port", nargs="?")
    parser.add_argument("--out", type=Path, default=Path("guest-termux"))
    args = parser.parse_args()
    try:
        local = local_android()
        result = execute(session_command(), args.action, args.port, local, Path("cli"), args.out)
    except (UnicodeError, subprocess.SubprocessError, OSError):
        parser.exit(2, "تعذّر الاتصال أو انتهى وقت الاختبار. استخدم شبكة Wi-Fi خاصة وتحقق من المنفذ المحلي.\n")
    except ValueError as error:
        println = str(error)
        # Remote/device metadata parser values are diagnostic only. Do not emit
        # their representations (serials or unexpected device properties).
        if "unsupported or unreported" in println or "unsupported Android API" in println:
            println = "إصدار Android أو مقاس صفحة الذاكرة غير مدعوم."
        parser.exit(2, f"لم يكتمل اختبار الهاتف: {println}\n")
    if result is not None:
        print(json.dumps(result, sort_keys=True, indent=2))


if __name__ == "__main__":
    main()
