"""Rebuild the product credits from the immutable, reviewed upstream bundle."""
from hashlib import sha256
from pathlib import Path
from zipfile import ZipFile, ZipInfo, ZIP_DEFLATED
import sys
import csv
import io
import json

ROOT = Path(__file__).resolve().parent
BASE = "75d650b99542b71b78624301e1bf233186f377d5c3e98e2037d2227426d7dbb4"

def build(target):
    source = ROOT / "candidate-1.24/THIRD-PARTY-NOTICES.zip"
    if sha256(source.read_bytes()).hexdigest() != BASE:
        raise ValueError("upstream credit archive changed")
    with ZipFile(source) as z:
        entries = {n: z.read(n) for n in z.namelist() if n != "SHA256SUMS"}
    hacl = (ROOT / "product-592001/HACL.txt").read_bytes()
    if sha256(hacl).hexdigest() != "998ce04fb8ad9dedb0bc1b44938f8c3dcf1089780fa105ce1c8c30fb5554d78c":
        raise ValueError("unexpected CPython HACL attribution")
    entries["native/HACL.txt"] = hacl
    root = ROOT / "product-592001"
    entries["native/EXPAT.txt"] = (root / "EXPAT.txt").read_bytes()
    entries["decisions.csv"] = (root / "decisions.csv").read_bytes()
    for path, pin in {
        "native/EXPAT.txt": "9515bc6417aa6b1d28b414f57673534baee26817ac80dae6117d6a6004a4ba14",
        "decisions.csv": "4f6e860aad5104c3de3f3296426e12101ce9f5a2cd49320d77d987f8f71bc31f",
    }.items():
        if sha256(entries[path]).hexdigest() != pin:
            raise ValueError("reviewed distribution input changed")
    records = list(csv.DictReader(io.StringIO(entries["decisions.csv"].decode())))
    components = json.loads((root / "product.cdx.json").read_text())["components"]
    expected = {(c["group"], c["name"], c["hashes"][0]["content"])
                for c in components if c["group"] in ("Maven", "ARM64", "CPython extension") and c.get("hashes")}
    decisions = {(r["group"], r["component"], r["sha256"]) for r in records}
    if len(expected) != 108 or len(records) != len(decisions) or not expected <= decisions:
        raise ValueError("decision coverage drift")
    for r in records:
        if r["decision"] not in ("APPROVED", "RESTRICTED", "EXCLUDED"):
            raise ValueError("unresolved terms")
        if r["decision"] == "EXCLUDED" and not r["component"].endswith("/lint.jar"):
            raise ValueError("unexpected exclusion")
        for member in r["notice"].split(" + "):
            if not entries.get(member):
                raise ValueError("missing notice")
    name = "THIRD-PARTY-NOTICES.txt"
    text = entries[name].decode()
    for before, after in (
        ("Not cleared for redistribution. Keep this directory together.", "Private owner scope only. Keep this directory together. See decisions.csv."),
        ("Resolve remaining native attributions before use.", "Retain the additional Expat 2.11.0 MIT and CC0 credits in native/EXPAT.txt."),
        ("Isolated candidate only. Not approved for distribution.", "TradeLab EP39 · guarded input notices. This is not a release authorization."),
        ("attribution review candidate", "third-party credits"),
        ("The precise embedded version remains unconfirmed.", "Relocated Protobuf Java Lite runtime 4.33.6 was verified."),
    ):
        if text.count(before) != 1:
            raise ValueError("unexpected credit header")
        text = text.replace(before, after)
    entries[name] = (text + """

TradeLab changes · flutter_secure_storage 9.2.4
Copyright 2017 German Saprykin. Retain the full BSD terms and disclaimer in
pub/flutter_secure_storage@9.2.4/LICENSE. Android changes by TradeLab include
fail-closed key recovery, explicit error propagation, default option checks,
checked background commits, initialization tracking and the Tink Android 1.24.0 dependency update.
The upstream package does not endorse these changes.

The Flutter engine license collection is in engine/sky_engine-LICENSE.txt.
See engine/provenance.json for the pinned ARM64 engine inputs.
CPython Android 3.14.11 has been reduced to selected modules. The Python
license and notices must accompany the runtime. The SQLite shared library runpath
was normalized for the application. Keep OpenSSL, libffi, bzip2,
xz and zstd notices in terms/. See pub/jni@1.3.0/LICENSE and
pub/jni_flutter@1.1.1/LICENSE for the two Dart JNI packages.
Retain native/HACL.txt for the HACL* portions of CPython hash modules.
Source headers from https://github.com/python/cpython/tree/v3.14.11/Modules/_hacl
""").encode()
    entries["SHA256SUMS"] = "".join(sha256(entries[n]).hexdigest()+"  "+n+"\n" for n in sorted(entries)).encode()
    with ZipFile(target,"x") as out:
        for n, data in sorted(entries.items()):
            out.writestr(ZipInfo(n), data, compress_type=ZIP_DEFLATED)

if __name__ == "__main__":
    build(Path(sys.argv[1]))
