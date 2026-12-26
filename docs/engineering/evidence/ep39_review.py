"""Recheck two extracted, trusted Actions artifacts without building or executing payloads."""
import csv
from hashlib import sha256
import json
from pathlib import Path
import sys

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parents[2] / "flutter_app/tool/engineering_preview"))
import ep39_lock
import ep39_native


def read(root, name):
    return json.loads((root / name).read_text())


def verify(profile, native):
    ep39_lock.verify(profile)
    for name in ("profile.txt", "component-notices.json", "host.json"):
        if (profile / name).read_bytes() != (HERE / ("884ff862-" + name)).read_bytes():
            raise ValueError("review metadata drift: " + name)
    for mode in ("research", "replay"):
        ep39_native.verify(read(native / "evidence", mode + "-abi-evidence.json"), mode)
    if read(native, "native-origin.json") != read(HERE, "884ff862-native-origin.json"):
        raise ValueError("native provenance drift")
    binaries = profile / "binaries.json"
    if sha256(binaries.read_bytes()).hexdigest() != "8b69fcfec7e961092db5fed98fef95e3c873e0797b728e722d52389c2c8ae2ef":
        raise ValueError("binary receipt drift")
    if binaries.read_bytes() != (HERE / "5d10ac38-binaries.json").read_bytes():
        raise ValueError("stored baseline differs")
    report = read(profile, "osv.json")
    expected = {("Maven", m.rsplit(":", 1)[0], m.rsplit(":", 1)[1])
                for m in ep39_lock.expected() if not m.startswith("project ")}
    with (HERE / "ep39-component-register.csv").open() as f:
        pub = [row for row in csv.reader(f) if row[0] == "Pub"]
    expected.update(tuple(row[:3]) for row in pub)
    actual = {(r["package"]["ecosystem"], r["package"]["name"], r["version"])
              for r in report["profile"]}
    if len(expected) != 119 or actual != expected or len(report["profile"]) != 119:
        raise ValueError("incomplete advisory inputs")
    if any(r["ids"] != [] for r in report["profile"]):
        raise ValueError("advisory findings require review")
    for name in ("pubspec.lock", "profile.cdx.json"):
        if sha256((profile / name).read_bytes()).hexdigest() != report["inputs"][name]:
            raise ValueError("advisory input changed")
    print("Matched archive pins and 119 scoped advisory rows as of", report["utc"])
    print("Does not verify freshness, distribution rights, signing or APK contents.")


if __name__ == "__main__":
    verify(Path(sys.argv[1]), Path(sys.argv[2]))
