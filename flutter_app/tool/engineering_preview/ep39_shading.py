"""Compare public descriptors after relocation. No parser input, keys or product changes."""
from hashlib import sha256
import json
from pathlib import Path
import sys
from zipfile import ZipFile

from ep39_storage_refs import parse

PINS = {
    "old.jar": "d49bdd9ac249e09a717d51dfa36a54ff25f09ff90e0fbc309f53879e69cb7889",
    "next.jar": "86ff5d879d4ac5e827ae3974c90fce1a25e7c2698538af833ed824efbfe4c06e",
    "3.19.6.jar": "2343df3930e987ff937f0ed58f51d07b5f40b0397f5ae00d30d8ab3af48ec4cc",
    "3.21.9.jar": "70e3f2b78c3ac41d93dec0433aec4c005b327c502861b8ecec4973a7f80b197d",
    "4.33.6.jar": "eb6c82249573b12e2029ca0a9c25c6220cd3d243cb030882027b5f8ef8640b8a",
}
ORIGINAL = "com/google/protobuf/"
SHADED = "com/google/crypto/tink/shaded/protobuf/"


def inventory(path, prefix):
    if sha256(path.read_bytes()).hexdigest() != PINS[path.name]:
        raise ValueError("unexpected Maven bytes")
    with ZipFile(path) as z:
        if len(z.namelist()) != len(set(z.namelist())) or z.testzip():
            raise ValueError("invalid JAR")
        return {n[len(prefix):]: sorted((kind, name, sig.replace(SHADED, ORIGINAL))
                for kind, name, sig in parse(z.read(n), omit_bridge=True)[1])
                for n in z.namelist() if n.startswith(prefix) and n.endswith(".class")}


def compare(folder):
    results = []
    for jar, version, size, expected in [
            ("old.jar", "3.19.6", 360, (2, 3)), ("old.jar", "3.21.9", 360, (0, 0)),
            ("next.jar", "4.33.6", 539, (0, 0))]:
        embedded = inventory(folder/jar, SHADED)
        reference = inventory(folder/(version+".jar"), ORIGINAL)
        delta = sorted(embedded.keys() ^ reference.keys())
        different = sorted(k for k in embedded.keys() & reference.keys() if embedded[k] != reference[k])
        if len(embedded) != size or (len(delta), len(different)) != expected:
            raise ValueError("unexpected shaded surface")
        results.append(dict(jar=jar, reference=version, classes=len(embedded), class_delta=delta,
                            member_delta=different, normalized_api_sha256=sha256(
                                json.dumps(embedded, sort_keys=True).encode()).hexdigest()))
    return dict(scope="Public declarations excluding compiler bridges. Not method bodies or unique provenance.",
                pins=PINS, comparisons=results)


if __name__ == "__main__":
    print(json.dumps(compare(Path(sys.argv[1])), indent=2))
