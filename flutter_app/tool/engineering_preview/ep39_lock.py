"""Bind the generated profile to reviewed inputs before signing or packaging."""
import hashlib
import json
from pathlib import Path
import sys

ROOT = Path(__file__).resolve().parent
LOCKS = ROOT / "ep39"
EVIDENCE = ROOT.parents[2] / "docs/engineering/evidence"
PROJECTS = {"app_links", "flutter_secure_storage", "jni", "jni_flutter", "sqflite_android", "url_launcher_android"}
PUBSPEC = "bfce7ac7130dc74923ae863f6569e3863d5c340510becb9fb074f1410ae61d60"
PUBLOCK = "169f975d4a7c95e56d2972e2f9e71dbb0a602b1e9ed80b55ff6e2417aa731926"
BOM = "f377b6100be86363a0a89b20133b64b52152f297157418924254bb881877c8ea"


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def expected():
    bom = EVIDENCE / "ep39-product-maven.cdx.json"
    if digest(bom) != BOM:
        raise ValueError("reviewed SBOM changed")
    modules = sorted(c['group'] + ':' + c['name'] + ':' + c['version']
                     for c in json.loads(bom.read_text())['components'])
    return modules + sorted("project :" + p for p in PROJECTS)


def check_lock(path):
    lines = [line for line in path.read_text().splitlines() if not line.startswith("#")]
    if lines != [m + "=profileRuntimeClasspath" for m in expected() if not m.startswith("project ")] + ["empty="]:
        raise ValueError("Gradle lock differs from reviewed profile")


def verify(folder):
    check_lock(folder / "gradle.lockfile")
    for name, sha in [("pubspec.yaml", PUBSPEC), ("pubspec.lock", PUBLOCK), ("profile.cdx.json", BOM)]:
        if digest(folder / name) != sha:
            raise ValueError("profile changed: " + name)
    for name in ("online.txt", "offline.txt"):
        if sorted((folder / name).read_text().splitlines()) != sorted(expected()):
            raise ValueError("unreviewed graph: " + name)
    if digest(folder / "online.txt") != digest(folder / "offline.txt"):
        raise ValueError("non-reproducible resolution")


if __name__ == "__main__":
    verify(Path(sys.argv[1]))
    print("Locked online and offline graphs match 52 Maven modules and six projects")
