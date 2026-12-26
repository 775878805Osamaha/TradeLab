"""Narrow Java constant-pool inventory for reviewed AndroidX and Tink inputs."""
import hashlib
import io
import json
from pathlib import Path
import sys
from zipfile import ZipFile


def parse(raw, *, omit_bridge=False):
    stream = io.BytesIO(raw)
    def read(size=2):
        data = stream.read(size)
        if len(data) != size:
            raise ValueError("truncated class")
        return int.from_bytes(data, "big")
    if read(4) != 0xcafebabe:
        raise ValueError("invalid magic")
    read(4)
    pool = [None]
    count = read()
    while len(pool) < count:
        tag = read(1)
        if tag == 1:
            pool.append(stream.read(read()).decode("utf8", "replace"))
        elif tag in (9, 10, 11, 12):
            pool.append((tag, read(), read()))
        else:
            pool.append(read({3:4, 4:4, 5:8, 6:8, 7:2, 8:2, 15:3, 16:2,
                              17:4, 18:4, 19:2, 20:2}[tag]))
            if tag in (5, 6):
                pool.append(None)
    refs, members = set(), set()
    for item in pool:
        if isinstance(item, tuple) and item[0] in (9, 10, 11):
            tag, cls, pair = item
            owner = pool[pool[cls]]
            if owner.startswith("com/google/crypto/tink/"):
                _, name, sig = pool[pair]
                refs.add((owner, "field" if tag == 9 else "method", pool[name], pool[sig]))
    read(6)
    stream.seek(2*read(), 1)
    for kind in ("field", "method"):
        for _ in range(read()):
            access, name, sig = read(), read(), read()
            if access & 1 and not (omit_bridge and kind == "method" and access & 0x40):
                members.add((kind, pool[name], pool[sig]))
            for _ in range(read()):
                read()
                stream.seek(read(4), 1)
    return refs, members


def audit(paths):
    pins = ["976111170b3f13d2f0f9457d9f9f579347143cb65c054265906d33c7618a4c2a",
            "d49bdd9ac249e09a717d51dfa36a54ff25f09ff90e0fbc309f53879e69cb7889",
            "86ff5d879d4ac5e827ae3974c90fce1a25e7c2698538af833ed824efbfe4c06e"]
    if [hashlib.sha256(Path(p).read_bytes()).hexdigest() for p in paths] != pins:
        raise ValueError("expected security-crypto alpha06, Tink Android 1.9.0 and 1.24.0")
    refs = set()
    with ZipFile(paths[0]) as aar, ZipFile(io.BytesIO(aar.read("classes.jar"))) as jar:
        for name in jar.namelist():
            if name.endswith(".class"):
                refs.update(parse(jar.read(name))[0])
    if not refs:
        raise ValueError("no Tink references")
    result = dict(scope="Direct public member descriptors only. Excludes inheritance, reflection, semantics and data migration.",
                  inputs=pins, references=sorted(refs))
    for version, path in zip(("1.9.0", "1.24.0"), paths[1:]):
        with ZipFile(path) as jar:
            result[version] = [r for r in sorted(refs) if r[0]+".class" not in jar.namelist()
                               or r[1:] not in parse(jar.read(r[0]+".class"))[1]]
    return result


if __name__ == "__main__":
    print(json.dumps(audit(sys.argv[1:]), indent=2))
