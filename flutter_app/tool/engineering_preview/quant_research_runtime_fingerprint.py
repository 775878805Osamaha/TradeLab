"""Research-only fingerprint of the APK-provisioned project source inventory.

The historical engine calls the legacy AHV10 fingerprint name on Linux. The
opt-in Android worker resolves that same import to this audited source-only
adapter, never to a private acceptance strategy or a synthetic Replay scope.
"""
from functools import cache
from hashlib import sha256
from pathlib import Path


@cache
def runtime_fingerprint():
    root = Path(__file__).resolve().parent
    digest = sha256(b"TradeLab Android research package runtime v1\0")
    for path in sorted(root.rglob("*.py")):
        if not path.is_file() or path.is_symlink():
            raise ValueError("invalid packaged research source")
        rel = path.relative_to(root).as_posix().encode("utf8")
        payload = path.read_bytes()
        digest.update(len(rel).to_bytes(4, "big"))
        digest.update(rel)
        digest.update(sha256(payload).digest())
    return digest.hexdigest()
