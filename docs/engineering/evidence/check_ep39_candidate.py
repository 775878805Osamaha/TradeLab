"""Generate isolated EP39 candidate documents. Does not mutate the active profile."""
import csv
import hashlib
import io
import json
from pathlib import Path
from zipfile import ZipFile, ZipInfo, ZIP_DEFLATED

ROOT = Path(__file__).resolve().parent


def dump(value):
    return (json.dumps(value, ensure_ascii=False, sort_keys=True, indent=2) + "\n").encode()


def digest(data):
    return hashlib.sha256(data).hexdigest()


def require(ok):
    if not ok:
        raise ValueError("Candidate evidence mismatch")


def generate():
    read = lambda name: json.loads((ROOT / name).read_bytes())
    bom = read("ep39-profile.cdx.json")
    graph = read("ep39-isolated.cdx.json")
    terms = read("ep39-isolated-terms.json")
    old = {x["name"]: x for x in bom["components"] if x["group"] == "Maven"}
    new = {x["group"] + ":" + x["name"]: x for x in graph["components"]}
    require(len(old) == len(new) == 52 and old.keys() == new.keys())
    changes = {n for n in old if old[n]["version"] != new[n]["version"]}
    require({new[n]["bom-ref"] for n in changes} == set(terms) and len(changes) == 3)
    for n in old.keys() - changes:
        require(old[n].get("hashes") == new[n].get("hashes"))
    with ZipFile(ROOT / "THIRD-PARTY-NOTICES.zip") as z:
        files = {n: z.read(n) for n in z.namelist() if n != "SHA256SUMS"}
    require(digest(files["native/Protobuf-LICENSE.txt"]) ==
            "6e5e117324afd944dcf67f36cf329843bc1a92229a8cd9bb573d7a83130fea7d")
    headers = json.loads(files["header-review.json"])
    rows = list(csv.reader(io.StringIO(files["42-component-review.csv"].decode())))
    require(len(rows) == 43 and changes <= {r[0] for r in rows})
    credits = ["Isolated candidate only. Not approved for distribution.",
               "The Maven graph uses resolved versions. POM requests may differ.",
               "Apache-2.0 text in terms/Apache-2.0.txt.",
               "Tink Android includes relocated Protobuf Java Lite 4.33.6.",
               "BSD-3-Clause text and attribution in native/Protobuf-LICENSE.txt."]
    for r in rows:
        n = r[0]
        if n not in changes:
            continue
        c = new[n]
        identity = c["bom-ref"]
        item = terms[identity]
        jar, src, pom = (item[k] for k in [".jar", "-sources.jar", ".pom"])
        require(c["hashes"] == [{"alg": "SHA-256", "content": jar["sha256"]}])
        files.pop(r[-2])
        headers.pop(n + ":" + r[1])
        label = "Conditional on linkage, full notices and storage review"
        licenses = [e["license"]["id"] for e in c["licenses"]]
        if n.endswith(":tink-android"):
            require(c["components"][0]["version"] == "4.33.6" and "BSD-3-Clause" in licenses)
        require("Apache-2.0" in licenses)
        target = "maven/" + identity.replace(":", "_") + "/review.json"
        files[target] = dump(dict(component=identity, distribution=label, sha256=jar["sha256"],
                                  inputs=item, licenses=licenses, embedded=c.get("components", [])))
        headers[identity] = {"source": src["url"], "copyrights": item["copyrights"],
                             "scope": "isolated source observations only"}
        credits.extend(["", identity, *item["copyrights"]])
        r[1:] = [c["version"],jar["url"],jar["sha256"],pom["url"],src["url"],src["sha256"],
                 " and ".join(licenses)," | ".join(item["copyrights"]),label,
                 "See candidate SBOM for embedded code",target,label]
        current = old[n]
        current.update(version=c["version"], hashes=c["hashes"], licenses=c["licenses"],
                       properties=[{"name":"ep39:status","value":label},
                                   {"name":"ep39:source","value":src["url"]},
                                   {"name":"ep39:source-sha256","value":src["sha256"]}])
        current["purl"] = current["purl"].split("@")[0] + "@" + c["version"]
        if "components" in c:
            current["components"] = c["components"]
            for nested in current["components"]:
                nested["scope"] = "required"
    bom["metadata"] = {"component": {"type":"application","name":"TradeLab EP39 isolated review candidate"}}
    csv_text = io.StringIO()
    csv.writer(csv_text, lineterminator="\n").writerows(rows)
    files["42-component-review.csv"] = csv_text.getvalue().encode()
    files["header-review.json"] = dump(headers)
    files["THIRD-PARTY-NOTICES.txt"] = ("\n".join(credits) + "\n\n").encode() + files["THIRD-PARTY-NOTICES.txt"]
    files["SHA256SUMS"] = "".join(digest(files[n]) + "  " + n + "\n" for n in sorted(files)).encode()
    buf = io.BytesIO()
    with ZipFile(buf, "w") as z:
        for name, content in sorted(files.items()):
            z.writestr(ZipInfo(name), content, compress_type=ZIP_DEFLATED)
    return {"profile.cdx.json": dump(bom), "THIRD-PARTY-NOTICES.zip": buf.getvalue()}


def check():
    expected = generate()
    folder = ROOT / "candidate-1.24"
    require((folder / "profile.cdx.json").read_bytes() == expected["profile.cdx.json"])
    with ZipFile(folder / "THIRD-PARTY-NOTICES.zip") as z, ZipFile(io.BytesIO(expected["THIRD-PARTY-NOTICES.zip"])) as ref:
        require(z.namelist() == ref.namelist() and len(set(z.namelist())) == len(z.namelist()))
        for n in ref.namelist():
            require(z.read(n) == ref.read(n))
    print("Candidate only: 52 Maven entries, 3 changes, 42 reviews, shaded Protobuf retained.")


if __name__ == "__main__":
    check()
