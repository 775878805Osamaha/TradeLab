"""Query public package coordinates only. Never submit code, paths or lockfiles."""
from datetime import datetime, timezone
import hashlib
import json
from pathlib import Path
import re
import sys
from urllib.request import Request, urlopen


def pub_packages(lock):
    blocks = re.split(r"(?m)^  ([a-z0-9_]+):$", lock)
    packages = []
    for name, block in zip(blocks[1::2], blocks[2::2]):
        if "\n    source: sdk\n" in block:
            continue
        version = re.search(r'(?m)^    version: "([a-zA-Z0-9.+-]+)"$', block)
        if (not version or "\n    source: hosted\n" not in block or
                '\n      url: "https://pub.dev"\n' not in block or
                f"\n      name: {name}\n" not in block):
            raise ValueError("unexpected hosted dependency")
        packages.append(("Pub", name, version[1]))
    if not packages or len(packages) != lock.count("\n    source: hosted\n"):
        raise ValueError("incomplete hosted inventory")
    return packages


def maven(bom):
    return [("Maven", c["group"] + ":" + c["name"], c["version"])
            for c in json.loads(bom)["components"]]


def query(queries):
    request = Request("https://api.osv.dev/v1/querybatch",
                      json.dumps({"queries": queries}).encode(),
                      {"Content-Type": "application/json"})
    with urlopen(request, timeout=60) as response:
        return json.load(response)["results"]


def scan(packages, fetch=query):
    queries = [{"package": {"ecosystem": eco, "name": name}, "version": v}
               for eco, name, v in packages]
    results = fetch(queries)
    if not queries or len(results) != len(queries):
        raise ValueError("incomplete OSV response")
    records = []
    for request, result in zip(queries, results):
        if not isinstance(result, dict) or set(result) - {"vulns", "next_page_token"} or result.get("next_page_token"):
            raise ValueError("unexpected or paginated OSV response")
        records.append({**request, "ids": [v["id"] for v in result.get("vulns", [])]})
    return records


if __name__ == "__main__":
    output, previous = map(Path, sys.argv[1:])
    files = [output / "profile.cdx.json", output / "pubspec.lock", previous]
    current = maven(files[0].read_text()) + pub_packages(files[1].read_text())
    prior = sorted(set(maven(previous.read_text())) - set(current))
    rows = scan(current + prior)
    report = {"utc": datetime.now(timezone.utc).isoformat(),
              "inputs": {p.name: hashlib.sha256(p.read_bytes()).hexdigest() for p in files},
              "profile": rows[:len(current)], "previous_only": rows[len(current):]}
    (output / "osv.json").write_text(json.dumps(report, indent=2) + "\n")
    if any(r["ids"] for r in report["profile"]):
        raise SystemExit("profile advisory requires review, see osv.json")
