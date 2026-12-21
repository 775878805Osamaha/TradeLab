"""Hash exact public metadata in the CI cache. No upload of binary packages."""
from hashlib import sha256
import json
from pathlib import Path
import re
import sys
from xml.etree import ElementTree as ET

from ep39_advisories import pub_packages
from ep39_lock import expected


def metadata(cache, module):
    group, name, version = module.split(":")
    files = []
    for p in sorted((cache / group / name / version).glob("*/*")):
        if p.suffix not in {".pom", ".module", ".aar", ".jar"} or not p.is_file():
            continue
        data = p.read_bytes()
        item = {"name": p.name, "sha256": sha256(data).hexdigest(), "bytes": len(data)}
        if p.suffix == ".pom":
            if len(data) > 2_000_000 or b"<!DOCTYPE" in data:
                raise ValueError("unsafe POM")
            doc = ET.fromstring(data)
            item["license_names"] = [(x.text or "").strip()[:160]
                for x in doc.findall("./{*}licenses/{*}license/{*}name")]
        files.append(item)
    return files


def collect(folder, gradle, pub):
    modules = {name: metadata(gradle, name) for name in expected() if not name.startswith("project ")}
    packages = {}
    for _, name, version in pub_packages((folder / "pubspec.lock").read_text()):
        root = pub / f"{name}-{version}"
        packages[name + "@" + version] = {p.name: sha256(p.read_bytes()).hexdigest()
            for p in sorted(root.iterdir()) if p.is_file() and not p.is_symlink()
            and re.match(r"(?i)^(licen[cs]e|copying|notice|copyright)([._-]|$)", p.name)}
    return {"scope":"Resolved cache metadata only. Missing files remain open.",
            "maven":modules, "pub":packages}


def upstream(prefix):
    found = {}
    for library in ("libcrypto_python.so", "libssl_python.so", "libsqlite3_python.so"):
        data = (prefix / "lib" / library).read_bytes()
        found[library] = {
            "upstream_sha256":sha256(data).hexdigest(),
            "version_strings":sorted(set(match.decode("ascii") for match in
                re.findall(rb"(?:OpenSSL [0-9]+\.[0-9]+\.[0-9]+[a-z]?|(?<=\x00)3\.[0-9]{2}\.[0-9]+(?=\x00))", data)))[:24]}
    return found


if __name__ == "__main__":
    mode, path, output = sys.argv[1:]
    if mode == "android":
        import os
        gradle = Path(os.environ.get("GRADLE_USER_HOME", Path.home()/".gradle"))
        pub = Path(os.environ.get("PUB_CACHE", Path.home()/".pub-cache"))
        report = collect(Path(path), gradle/"caches/modules-2/files-2.1", pub/"hosted/pub.dev")
    elif mode == "native":
        report = upstream(Path(path))
    else:
        raise ValueError("unknown scope")
    Path(output).write_text(json.dumps(report, indent=2, sort_keys=True)+"\n")
