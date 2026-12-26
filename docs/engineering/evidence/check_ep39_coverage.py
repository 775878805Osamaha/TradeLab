"""Offline consistency check for the held EP39 profile, never a release verdict."""
import csv
import json
from pathlib import Path

ROOT = Path(__file__).resolve().parent
TINK = ("Maven", "com.google.crypto.tink:tink-android", "1.9.0")


def require(value, reason):
    if not value:
        raise ValueError(reason)


def read_csv(name):
    with (ROOT / name).open(encoding="utf8", newline="") as stream:
        return list(csv.DictReader(stream))


def check(register, records, rows, shading):
    components = {(r["component group"], r["name"], r["version"]):
                  (r["sha256"], r["disposition"]) for r in register}
    require(len(components) == len(register), "duplicate registered component")
    expected = {k for k in components if k[0] in ("Maven", "Pub")}
    scan = {(r["package"]["ecosystem"], r["package"]["name"], r["version"]): r
            for r in rows}
    require(len(scan) == len(rows) == 125, "scan duplicate or missing coordinate")
    require(all(r["scope"] in {"baseline", "both", "isolated", "reference only"}
                for r in rows), "unknown scope")
    actual = {k for k in scan if scan[k]["scope"] in ("baseline", "both")}
    require(actual == expected and len(expected) == 119, "baseline coverage drift")
    reviewed = {("Maven", r["component"], r["version"]):
                (r["sha256"], r["EP39 disposition"]) for r in records}
    require(len(reviewed) == len(records) == 42 and
            all(components.get(k) == v for k, v in reviewed.items()), "binary drift")
    require(reviewed[TINK][0] == shading["pins"]["old.jar"] and
            reviewed[TINK][1].startswith("HOLD"), "missing Tink hold")
    expected_hits = {("Maven", "com.google.protobuf:protobuf-javalite", version):
                     ["GHSA-735f-pc8j-v9w8"] for version in ("3.19.6", "3.21.9")}
    require({k: r["ids"] for k, r in scan.items() if r["ids"]} == expected_hits,
            "review changed advisory evidence")
    for jar, version, count in [("old.jar", "3.21.9", 360), ("next.jar", "4.33.6", 539)]:
        matches = [c for c in shading["comparisons"]
                   if c["jar"] == jar and c["reference"] == version]
        require(len(matches) == 1 and matches[0]["classes"] == count and
                matches[0]["member_delta"] == [] and matches[0]["class_delta"] == [],
                "review relocated runtime differences")
        require(scan[("Maven", "com.google.protobuf:protobuf-javalite", version)]
                ["scope"] == "reference only", "reference confused with packaged input")


if __name__ == "__main__":
    check(read_csv("ep39-component-register.csv"), read_csv("ep39-42.csv"),
          json.loads((ROOT / "ep39-android-osv.json").read_text())["rows"],
          json.loads((ROOT / "ep39-shading.json").read_text()))
    print("119 baseline coordinates and 42 binary records matched. Tink HOLD remains.")
