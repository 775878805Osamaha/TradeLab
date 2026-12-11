"""Worker-only packaged module; never import a private acceptance runner.

The existing checkpoint API imports a legacy symbol from an AHV10 receipt
module. Android resolves that symbol from this dedicated synthetic scope,
while Linux/other callers keep their original module and provenance.
"""
from functools import cache
from hashlib import sha256
from pathlib import Path


@cache
def runtime_fingerprint():
    base = Path(__file__).resolve().parent.parent
    result = sha256(b"TradeLab Android synthetic Replay package runtime v1\0")
    for path in sorted(base.rglob("*.py")):
        if not path.is_file() or path.is_symlink():
            raise ValueError("invalid packaged Replay source")
        name = path.relative_to(base).as_posix().encode()
        payload = path.read_bytes()
        result.update(len(name).to_bytes(4, "big"))
        result.update(name)
        result.update(len(payload).to_bytes(8, "big"))
        result.update(sha256(payload).digest())
    for name in ("_tradelab_replay_tape.so", "_tl_checkpoint_bind.so"):
        path = base / name
        if path.is_file():
            with path.open("rb") as stream:
                from hashlib import file_digest
                result.update(name.encode() + b"\0" + file_digest(stream, "sha256").digest())
    return result.hexdigest()
