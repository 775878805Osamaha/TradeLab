"""Collect pinned public inputs for human review. Never infer permission from a POM."""
from concurrent.futures import ThreadPoolExecutor
from hashlib import sha256
from io import BytesIO
import json
import os
from pathlib import Path
import re
import sys
from urllib.request import urlopen
from xml.etree import ElementTree as ET
from zipfile import ZipFile

from ep39_binaries import NOTICE

GOOGLE = "https://dl.google.com/dl/android/maven2/"
CENTRAL = "https://repo.maven.apache.org/maven2/"
ENGINE = "https://storage.googleapis.com/download.flutter.io/"
LIMIT = 32 << 20


def digest(data):
    return sha256(data).hexdigest()


def fetch(url):
    with urlopen(url, timeout=15) as response:
        if not response.url.startswith("https://"):
            raise ValueError("unexpected redirect")
        data = response.read(LIMIT + 1)
    if not data or len(data) > LIMIT:
        raise ValueError("unexpected size")
    return data


def reference(key):
    group, name, version = key.split(":")
    base = GOOGLE if group.startswith("androidx.") else ENGINE if group == "io.flutter" else CENTRAL
    return base + group.replace(".", "/") + "/" + name + "/" + version + "/" + name + "-" + version


def source_info(data):
    rights, texts = set(), {}
    with ZipFile(BytesIO(data)) as archive:
        if sum(i.file_size for i in archive.infolist()) > 128 << 20:
            raise ValueError("expanded sources too large")
        for entry in archive.infolist():
            name = entry.filename
            if entry.is_dir():
                continue
            if NOTICE.fullmatch(name.split("/")[-1]):
                texts[name] = archive.read(entry).decode("utf8")
            elif name.endswith((".java", ".kt")):
                lines = archive.read(entry).decode("utf8", "replace").splitlines()
                for line in lines[:50]:
                    if re.match(r"^\s*[/ *#]*copyright\b", line, re.I):
                        rights.add(line.strip().lstrip("/*# ").rstrip("*/ ").strip())
    return dict(source_sha256=digest(data), copyrights=sorted(rights), source_texts=texts)


def collect(out, stage):
    gradle = Path(os.environ.get("GRADLE_USER_HOME", Path.home()/".gradle"))
    cache = gradle/"caches/modules-2/files-2.1"
    inputs = json.loads((out/"binaries.json").read_text())
    cache_meta = json.loads((out/"component-notices.json").read_text())
    def row(key):
        item = inputs[key]
        base = reference(key)
        folder = cache.joinpath(*key.split(":"))
        def exact(name, pin):
            path, = [p for p in folder.glob("*/"+name) if digest(p.read_bytes()) == pin]
            return path
        pom, = [x for x in cache_meta["maven"][key] if x["name"].endswith(".pom")]
        doc = ET.parse(exact(pom["name"], pom["sha256"]))
        rec = dict(pom=base+".pom", pom_sha256=pom["sha256"],
                   declared=[{x.tag.split("}")[-1]: x.text for x in el} for el in doc.findall("./{*}licenses/{*}license")],
                   dependencies=[[el.findtext("{*}"+n) for n in ("groupId","artifactId","version","scope")]
                                 for el in doc.findall("./{*}dependencies/{*}dependency")])
        if "file" not in item:
            return key,rec
        path = exact(item["file"], item["sha256"])
        rec.update(binary=base+path.suffix, sha256=item["sha256"], embedded={}, jars=[], namespaces=[])
        packages = set()
        def scan(z, prefix=""):
            for name in z.namelist():
                if name.endswith(".class"):
                    packages.add("/".join(name.split("/")[:3]))
                if name.endswith(".jar") and not prefix:
                    blob = z.read(name)
                    rec["jars"].append([name, digest(blob)])
                    with ZipFile(BytesIO(blob)) as nested:
                        scan(nested, name+"!/")
                if prefix+name in item["notices"]:
                    raw = z.read(name)
                    if digest(raw) != item["notices"][prefix+name]:
                        raise ValueError("notice drift")
                    rec["embedded"][prefix+name] = raw.decode("utf8")
        with ZipFile(path) as z:
            scan(z)
        rec["namespaces"] = sorted(packages)
        rec["source_url"] = base+"-sources.jar"
        try:
            rec.update(source_info(fetch(rec["source_url"])))
        except Exception as e:
            rec["unresolved_source"] = getattr(e,"code",type(e).__name__)
        return key,rec

    with ThreadPoolExecutor(max_workers=5) as pool:
        records = dict(pool.map(row, sorted(inputs)))
    texts = {}
    pub = Path(os.environ.get("PUB_CACHE", Path.home()/".pub-cache"))/"hosted/pub.dev"
    for key, members in cache_meta["pub"].items():
        for name, pin in members.items():
            data = (pub/key.replace("@","-")/name).read_bytes()
            if digest(data) != pin:
                raise ValueError("pub notice drift")
            texts["pub/"+key+"/"+name] = data.decode("utf8")
    sdk = Path(os.environ["FLUTTER_ROOT"])
    for path in [sdk/"LICENSE", sdk/"bin/cache/artifacts/engine/android-arm64-profile/LICENSE",
                 sdk/"bin/cache/artifacts/engine/android-arm64-profile/NOTICE",
                 sdk/"bin/cache/artifacts/engine/android-arm64-profile/NOTICES",
                 sdk/"bin/cache/artifacts/engine/common/flutter_patched_sdk/LICENSE"]:
        if path.is_file():
            texts["flutter/"+str(path.relative_to(sdk))] = path.read_text()
    for name, url in {
        "Apache-2.0":"https://www.apache.org/licenses/LICENSE-2.0.txt",
        "CPython":"https://raw.githubusercontent.com/python/cpython/v3.14.11/LICENSE",
        "OpenSSL":"https://raw.githubusercontent.com/openssl/openssl/openssl-3.5.10/LICENSE.txt",
        "libffi":"https://raw.githubusercontent.com/libffi/libffi/v3.4.4/LICENSE",
        "bzip2":"https://raw.githubusercontent.com/libarchive/bzip2/bzip2-1.0.8/LICENSE",
        "xz":"https://raw.githubusercontent.com/tukaani-project/xz/v5.4.6/COPYING",
        "zstd":"https://raw.githubusercontent.com/facebook/zstd/v1.6.0/LICENSE",
        "Flutter-engine":"https://raw.githubusercontent.com/flutter/flutter/3.50.3/engine/src/flutter/LICENSE",
    }.items():
        try:
            texts[name+" "+url] = fetch(url).decode("utf8")
        except (OSError, ValueError):
            print("Unresolved upstream notice:", name)
    (out/"attribution.json").write_text(json.dumps(dict(maven=records,texts=texts),sort_keys=True))
    paths = [stage/"gradle/wrapper/gradle-wrapper.properties", stage/"gradle/wrapper/gradle-wrapper.jar",
             stage/"settings.gradle.kts", sdk/"bin/internal/engine.version", sdk/"bin/cache/flutter.version.json"]
    pins = {x.name:digest(x.read_bytes()) for x in paths if x.is_file()}
    pins["flutter"] = json.loads(paths[-1].read_text())["frameworkVersion"]
    pins["engine"] = paths[-2].read_text().strip()
    pins["gradle"] = paths[0].read_text().split("distributionUrl=")[1].splitlines()[0]
    pins["java"] = [line for line in (Path(os.environ["JAVA_HOME"])/"release").read_text().splitlines()
                    if line.startswith(("JAVA_VERSION=", "IMPLEMENTOR="))]
    (out/"tools.json").write_text(json.dumps(pins, indent=2, sort_keys=True))


if __name__ == "__main__":
    collect(Path(sys.argv[1]), Path.cwd())
