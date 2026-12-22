"""Cross-check source inventories only. Does not grant permission to ship."""
import csv
from hashlib import sha256
import json
from pathlib import Path
from zipfile import ZipFile

ROOT = Path(__file__).resolve().parent


def require(value):
    if not value:
        raise ValueError("EP39 source notice inventory mismatch")


def check():
    with ZipFile(ROOT/"THIRD-PARTY-NOTICES.zip") as z:
        names = z.namelist()
        require(len(names) == len(set(names)) and z.testzip() is None)
        pins = {}
        for line in z.read("SHA256SUMS").decode().splitlines():
            pin, name = line.split("  ", 1)
            require(name not in pins and not name.startswith("/") and ".." not in name.split("/"))
            require(sha256(z.read(name)).hexdigest() == pin)
            pins[name] = pin
        require(set(pins) == set(names) - {"SHA256SUMS"})
        require(z.read("42-component-review.csv") == (ROOT/"ep39-42.csv").read_bytes())
        require(pins["engine/sky_engine-LICENSE.txt"] ==
                "0d5050142d6b4605704d8844fcd5656ac23e718cf8f7d1e41149950da5edb4ef")
        credit = z.read("native/GuardedBy-ATTRIBUTION.txt").decode()
        for title in ("GuardedBy", "NotThreadSafe", "Immutable", "ThreadSafe"):
            require("javax/annotation/concurrent/" + title + ".java" in credit.splitlines())
        require("Copyright (c) 2005 Brian Goetz" in credit and
                "https://creativecommons.org/licenses/by/2.5/legalcode.en" in credit)
        rows = list(csv.reader((ROOT/"ep39-42.csv").open(encoding="utf8")))[1:]
        reg = {r[1]:r for r in csv.reader((ROOT/"ep39-component-register.csv").open(encoding="utf8")) if r[0]=="Maven"}
        bom = {c["name"]:c for c in json.loads((ROOT/"ep39-profile.cdx.json").read_text())["components"]
               if c["group"] == "Maven"}
        baseline = json.loads((ROOT/"5d10ac38-binaries.json").read_text())
        require(len(rows) == len({r[0] for r in rows}) == 42)
        for r in rows:
            name, version = r[:2]
            entry = json.loads(z.read(r[-2]))
            c = bom[name]
            props = {item["name"]: item["value"] for item in c["properties"]}
            binary = baseline[name+":"+version]
            require(binary["sha256"] == r[3] == entry["sha256"] == reg[name][3])
            require(not binary["notices"] and version == c["version"] == reg[name][2])
            require({"alg":"SHA-256", "content": r[3]} in c["hashes"])
            require(props["ep39:status"] == r[-1] == entry["distribution"])
        print(len(pins), "notice records and", len(rows), "binary identities matched")


if __name__ == "__main__":
    check()
