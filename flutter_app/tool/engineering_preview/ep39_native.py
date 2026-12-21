"""Match reviewed native file identities and CPython notice, without packaging."""
import json
from pathlib import Path
import sys

EVIDENCE = Path(__file__).resolve().parents[3] / "docs/engineering/evidence"
REMOVED = {"_ctypes_test", "_remote_debugging"}


def verify(receipt, mode):
    baseline = json.loads((EVIDENCE / f"3078181d-{mode}.json").read_text())
    notice = json.loads((EVIDENCE / "3078181d-notices.json").read_text())
    extensions = {name: sha for name, sha in baseline["extension_sha256"].items()
                  if Path(name).name.split(".")[0] not in REMOVED}
    if receipt.get("extension_sha256") != extensions:
        raise ValueError("changed Python extensions")
    if receipt.get("arm64_library_sha256") != baseline["arm64_library_sha256"]:
        raise ValueError("changed ARM64 library")
    if receipt.get("python_license_sha256") != notice["notices"]["./prefix/lib/python3.14/LICENSE.txt"]["sha256"]:
        raise ValueError("missing or changed CPython notice")
    if not receipt.get("runtime_crc_verified") or receipt["apk_built"] or receipt["android_runtime_tested"]:
        raise ValueError("wrong verification scope")
    if mode == "research":
        if (receipt.get("integrated_application_id") != "com.tradelab.integratedpreview.ctrader"
                or receipt.get("integrated_broker_scope") != "accounts"
                or receipt.get("verified_jni_exports") != baseline["verified_jni_exports"]
                or receipt.get("sqlite_extension_sha256") != baseline["sqlite_extension_sha256"]):
            raise ValueError("incorrect research contract")


if __name__ == "__main__":
    for mode in ("replay", "research"):
        verify(json.loads((Path(sys.argv[1]) / f"{mode}-abi-evidence.json").read_text()), mode)
        print(mode, "matches reviewed native payload and includes CPython LICENSE.txt")
