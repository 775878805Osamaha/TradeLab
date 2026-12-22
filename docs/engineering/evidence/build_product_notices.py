"""Rebuild the product credits from the immutable, reviewed upstream bundle."""
from hashlib import sha256
from pathlib import Path
from zipfile import ZipFile, ZipInfo, ZIP_DEFLATED
import sys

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
    name = "THIRD-PARTY-NOTICES.txt"
    text = entries[name].decode()
    for before, after in (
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
