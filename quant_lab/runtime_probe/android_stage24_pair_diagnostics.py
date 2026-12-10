"""Diagnostic addon for the verified TradeLab Termux bundle, ADB loopback only."""
from __future__ import annotations

import argparse
from getpass import GetPassWarning, getpass
import json
from pathlib import Path
import re
import subprocess
import sys
import warnings


HINTS = {
    "SERVER_TIMEOUT": "خادم ADB المحلي لم يجهز في الوقت المحدد. أعد فتح Termux ثم نفّذ prepare.",
    "SERVER_START": "تعذّر تشغيل خادم ADB المحلي. افحص حزمة android-tools ثم نفّذ prepare.",
    "PORT_INVALID": "اكتب رقم المنفذ فقط، بلا عنوان IP.",
    "CODE_INPUT": "اكتب رمز الاقتران داخل Termux عند ظهور طلب الرمز، ثم Enter. الكتابة مخفية.",
    "PAIR_TIMEOUT": "انتهت مهلة الاقتران. افتح نافذة رمز جديدة واستعمل منفذها الحالي مرة واحدة.",
    "PAIR_REFUSED": "المنفذ المحلي غير مستمع. تحقق من منفذ نافذة الرمز وبقائها مفتوحة؛ وقد لا يتيح الهاتف الاتصال بذاته.",
    "PAIR_PROTOCOL": "خادم الهاتف لم يكمل بروتوكول الاقتران. تحقق من منفذ نافذة الرمز، أو اختبر الاتصال إذا ظهر الاقتران في الإعدادات.",
    "PAIR_AUTH": "رفضت جهة الاقتران التحقق. استخدم رمزًا جديدًا من النافذة نفسها؛ لا ترسله هنا.",
    "PAIR_UNKNOWN": "لم يعطِ ADB تأكيد اقتران يمكن التحقق منه. لا تكرر المحاولة عشوائيًا.",
    "CONNECT_TIMEOUT": "انتهت مهلة الاتصال. تأكد من منفذ الاتصال في صفحة التصحيح اللاسلكي الرئيسية.",
    "CONNECT_REFUSED": "منفذ الاتصال المحلي غير مستمع. تأكد أن التصحيح اللاسلكي ما زال يعمل.",
    "CONNECT_AUTH": "منفذ الاتصال لا يقبل هذا المفتاح. تحقق من ظهور الجهاز المقترن في الإعدادات.",
    "CONNECT_STATE": "لم تصبح قناة ADB جاهزة. استعمل منفذ الصفحة الرئيسية، لا منفذ نافذة الرمز.",
    "PREFLIGHT": "لم يجتز الهاتف أو الحزمة فحص ما قبل التشغيل. لم يُصدر إيصال نجاح.",
    "CONTEXT": "تعذّر التحقق من بيئة Termux أو من أداة ADB الرسمية.",
}


class DiagnosticError(ValueError):
    def __init__(self, code: str):
        super().__init__(code)
        self.code = code


def _classify(out: bytes, stage: str) -> str:
    # Never emit adb output: it may include the port, addresses, identifiers or paths.
    message = out[:65536].lower()
    if b"connection refused" in message:
        return stage + "_REFUSED"
    if stage == "PAIR" and (b"protocol fault" in message or b"couldn't read status message" in message):
        return "PAIR_PROTOCOL"
    if any(token in message for token in (
        b"failed to authenticate", b"wrong pairing code", b"invalid pairing code",
        b"authentication failed", b"unauthorized",
    )):
        return stage + "_AUTH"
    if b"timed out" in message or b"timeout" in message:
        return stage + "_TIMEOUT"
    if stage == "PAIR":
        return "PAIR_UNKNOWN"
    return "CONNECT_STATE"


def _command(adb, words, phase: str, seconds: int, code: bytes | None = None):
    try:
        return subprocess.run(
            [*adb, *words], **({"input": code} if code is not None else {"stdin": subprocess.DEVNULL}),
            capture_output=True, check=False, timeout=seconds,
        )
    except subprocess.TimeoutExpired:
        raise DiagnosticError(phase + "_TIMEOUT") from None
    except (OSError, subprocess.SubprocessError):
        raise DiagnosticError("SERVER_START" if phase == "SERVER" else (
            "PAIR_UNKNOWN" if phase == "PAIR" else "CONNECT_STATE"
        )) from None


def _secret() -> bytes:
    with warnings.catch_warnings():
        warnings.simplefilter("error", GetPassWarning)
        try:
            entered = getpass("اكتب الأرقام الستة الآن داخل Termux (لن تظهر)، ثم اضغط Enter: ")
        except (EOFError, GetPassWarning):
            raise DiagnosticError("CODE_INPUT") from None
    if re.fullmatch(r"[0-9]{6}", entered) is None:
        raise DiagnosticError("CODE_INPUT")
    return (entered + "\n").encode("ascii")


def pair(adb, endpoint):
    outcome = _command(adb, ("pair", endpoint), "PAIR", 24, _secret())
    if outcome.returncode == 0 and re.search(rb"(?mi)^(?:Enter pairing code:[ \t]*)?Successfully paired to ", outcome.stdout):
        return "PAIR_OK"
    raise DiagnosticError(_classify(outcome.stderr + outcome.stdout, "PAIR"))


def connect(adb, endpoint):
    outcome = _command(adb, ("connect", endpoint), "CONNECT", 15)
    diagnostic = _classify(outcome.stderr + outcome.stdout, "CONNECT")
    if outcome.returncode != 0 or diagnostic != "CONNECT_STATE":
        raise DiagnosticError(diagnostic)
    # ADB can exit zero and write a failure message; require an actual device state.
    state = _command(adb, ("-s", endpoint, "get-state"), "CONNECT", 10)
    if state.returncode or state.stdout.strip() != b"device":
        raise DiagnosticError(_classify(state.stderr + state.stdout, "CONNECT"))


def package_root() -> Path:
    base = Path.home().resolve()
    for candidate in (Path.cwd(), base / "tradelab23" / "TradeLab_Android_Native_CLI"):
        p = candidate.resolve()
        if p.is_relative_to(base) and (p / "cli/package-receipt.json").is_file() and (
            p / "host/quant_lab/runtime_probe/android_stage23_termux.py"
        ).is_file():
            return p
    raise DiagnosticError("CONTEXT")


def main() -> int:
    parser = argparse.ArgumentParser(description="TradeLab: تشخيص الاقتران المحلي دون عرض البيانات الحساسة")
    parser.add_argument("operation", choices=("prepare", "pair", "check", "run", "off"))
    parser.add_argument("port", nargs="?")
    args = parser.parse_args()
    try:
        root = package_root()
        sys.path.insert(0, str(root / "host/quant_lab"))
        from runtime_probe import android_stage23_termux as legacy

        try:
            local = legacy.local_android()
            adb = legacy.session_command()
        except (ValueError, OSError, subprocess.SubprocessError):
            raise DiagnosticError("CONTEXT") from None
        if args.operation in ("prepare", "off"):
            action = "start-server" if args.operation == "prepare" else "kill-server"
            result = _command(adb, (action,), "SERVER", 12)
            if result.returncode:
                raise DiagnosticError("SERVER_START")
            print("TL-ADB-SERVER-READY — خادم الاختبار المحلي جاهز." if args.operation == "prepare"
                  else "TL-ADB-OFF — أُغلق خادم الاختبار المحلي.")
            return 0
        try:
            endpoint = legacy.local_endpoint(args.port or "")
        except ValueError:
            raise DiagnosticError("PORT_INVALID") from None
        if args.operation == "pair":
            pair(adb, endpoint)
            print("TL-ADB-PAIR-OK — تم الاقتران. استخدم الآن منفذ الاتصال من الصفحة الرئيسية.")
            return 0
        connect(adb, endpoint)
        try:
            value = legacy.usb.run(adb, root / "cli", legacy.PIN,
                                   root / "guest-termux" if args.operation == "run" else None,
                                   _transport=legacy.inspect_endpoint(adb, endpoint, local))
        except (ValueError, OSError, subprocess.SubprocessError):
            raise DiagnosticError("PREFLIGHT") from None
        print(json.dumps(value, sort_keys=True, indent=2))
        return 0
    except DiagnosticError as error:
        print(f"TL-ADB-{error.code.replace('_', '-')} — {HINTS[error.code]}", file=sys.stderr)
        return 2
    except KeyboardInterrupt:
        print("TL-ADB-CANCELLED — أُلغي الاختبار، ولم تُرسل بيانات.", file=sys.stderr)
        return 130


if __name__ == "__main__":
    raise SystemExit(main())
