"""Match reviewed native file identities and CPython notice, without packaging."""
from hashlib import sha256
import json
from pathlib import Path
import sys

EVIDENCE = Path(__file__).resolve().parents[3] / "docs/engineering/evidence"
REMOVED = {"_ctypes_test", "_remote_debugging"}


APPROVED = {
    "replay": "13eede8c9bc70a150dc95a2cf14becf06406a78ffa7c34b6d3bee26d572a4f56",
    "research": "3e7a1fbd5d8db0a557432555710a159cb3746769d42e5b569000cc1720ecb75f",
}


def verify(receipt, mode):
    if mode not in APPROVED:
        raise ValueError("unknown archive")
    reference = (EVIDENCE / f"55e067d5-{mode}.json").read_bytes()
    if sha256(reference).hexdigest() != APPROVED[mode]:
        raise ValueError("reviewed receipt changed")
    approved = json.loads(reference)
    for field in ("abi", "scope", "runtime_sha256", "runtime_members",
                  "inspected_member_count", "project_hashes", "verified_jni_exports"):
        if field in approved and receipt.get(field) != approved[field]:
            raise ValueError("unreviewed archive content: " + field)
    if receipt["runtime_members"] != receipt["inspected_member_count"]:
        raise ValueError("incomplete inspection")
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
