"""Match conditional source credits to the reviewed notice archive. No release approval."""
import csv
import json
import re
from zipfile import ZipFile

from check_ep39_notices import ROOT, check, require


def review():
    check()
    with ZipFile(ROOT / "THIRD-PARTY-NOTICES.zip") as z:
        links = json.loads(z.read("engine/provenance.json"))["links"]
        headers = json.loads(z.read("header-review.json"))
        with (ROOT / "ep39-42.csv").open(encoding="utf8") as stream:
            records = [r for r in csv.reader(stream) if r[-1].startswith("Conditional")]
        require(len(records) == 40)
        for r in records:
            name, version, binary, digest, pom, source, source_hash, terms, credits, conditions = r[:10]
            item = json.loads(z.read(r[-2]))
            key = name + ":" + version
            require(item["component"] == key and item["sha256"] == digest)
            require(item["pom"] == pom and item["binary"] == binary)
            require(re.fullmatch("[0-9a-f]{64}", item["pom_sha256"]))
            require(item["terms"] == terms and item["conditions"] == conditions and conditions)
            texts = ["terms/Apache-2.0.txt"]
            if name.startswith("io.flutter:"):
                require(source_hash in links.values() or source_hash == item["source_sha256"])
                texts = ["terms/Flutter-engine.txt", "engine/sky_engine-LICENSE.txt"]
            else:
                require(source_hash == item["source_sha256"] and source == item["source_url"])
                if key in headers:
                    require(headers[key]["source_sha256"] == source_hash)
                if name.startswith("org.jetbrains.kotlinx:kotlinx-coroutines-"):
                    texts.append("native/kotlinx-coroutines-" + version + "-LICENSE.txt")
                    require(b"JetBrains" in z.read(texts[-1]))
                else:
                    require(item["copyrights"] and credits == " | ".join(item["copyrights"]))
                if name == "com.google.code.findbugs:jsr305":
                    texts.append("native/GuardedBy-ATTRIBUTION.txt")
                if name == "org.jetbrains.kotlin:kotlin-stdlib":
                    base = "kotlin/" + version + "/"
                    texts.extend(base + n + ".txt" for n in ["NOTICE", "COPYRIGHT", "LICENSE"])
                    texts.extend(base + "third_party/" + n + "_LICENSE.txt" for n in ["boost"])
                    texts.extend(base + "third_party/" + n + "_license.txt" for n in ["guava", "gwt", "threetenbp"])
            require(all(z.read(t).strip() for t in texts))
        print(len(records), "conditional credit records checked. Final linkage and packaging remain open.")


if __name__ == "__main__":
    review()
