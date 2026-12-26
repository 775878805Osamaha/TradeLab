"""Record resolved Maven binaries without loading code or exporting cache paths."""
from hashlib import sha256
from io import BytesIO
import json
from pathlib import Path
import re
import sys
from zipfile import ZipFile

from ep39_lock import expected

NOTICE = re.compile(r"(?i)^(?:license|licence|notice|copyright|copying)s?(?:[._-].*)?$")
TEST = ("org/junit/", "junit/", "androidx/test/", "org/hamcrest/", "dev/flutter/plugins/integration_test/")


def inspect(archive, label="", inner=False):
    hashes = {}
    counts = {"classes": 0, "native": 0}
    with ZipFile(archive) as z:
        members = z.infolist()
        if not members or len(members) > 80000 or sum(i.file_size for i in members) > 512 << 20:
            raise ValueError("unexpected binary size")
        if len(set(z.namelist())) != len(members):
            raise ValueError("duplicate member")
        if z.testzip() is not None:
            raise ValueError("invalid binary CRC")
        for member in members:
            name = member.filename
            if member.is_dir():
                continue
            if name.endswith(".class"):
                if name.startswith(TEST):
                    raise ValueError("test class found in product input")
                counts["classes"] += 1
            if name.endswith(".so"):
                if member.file_size > 256 << 20:
                    raise ValueError("unexpected native size")
                with z.open(member) as stream:
                    head = stream.read(20)
                if head[:6] != b"\x7fELF\x02\x01" or head[18:] != b"\xb7\x00":
                    raise ValueError("unexpected native ABI")
                counts["native"] += 1
            if NOTICE.fullmatch(name.split("/")[-1]):
                hashes[label + name] = sha256(z.read(member)).hexdigest()
            if name.endswith(".jar"):
                if inner or member.file_size > 64 << 20:
                    raise ValueError("unsupported nesting")
                extra, nested = inspect(BytesIO(z.read(member)), name + "!/", True)
                hashes.update(extra)
                for key in counts:
                    counts[key] += nested[key]
    return hashes, counts


def review(tsv, cache):
    approved = {key for key in expected() if not key.startswith("project ")}
    rows = {}
    inputs = tsv.read_text().splitlines()
    for line in inputs:
        key, path = line.split("\t")
        # Gradle can surface the same physical file through multiple variants.
        # Never merge distinct files or accept unknown components.
        print("External input", key, Path(path).name, flush=True)
    sources = {}
    for line in inputs:
        key, path = line.split("\t")
        if key not in approved:
            raise ValueError("unreviewed coordinate: " + key)
        if key in sources:
            if sources[key] != path:
                raise ValueError("different files for same coordinate: " + key)
            rows[key]["references"] += 1
            continue
        sources[key] = path
        path = Path(path).resolve(strict=True)
        folder = cache.resolve(strict=True).joinpath(*key.split(":"))
        if not path.is_relative_to(folder) or path.suffix not in (".aar", ".jar"):
            raise ValueError("not a published cache file")
        notices, counts = inspect(path)
        with path.open("rb") as stream:
            digest = sha256()
            for chunk in iter(lambda: stream.read(1 << 20), b""):
                digest.update(chunk)
        rows[key] = dict(references=1, file=path.name, sha256=digest.hexdigest(), bytes=path.stat().st_size,
                         notices=notices, **counts)
    # Kotlin multiplatform selectors delegate to the platform module.
    selectors = {
        "androidx.annotation:annotation:1.10.0": "androidx.annotation:annotation-jvm:1.10.0",
        "androidx.collection:collection:1.4.2": "androidx.collection:collection-jvm:1.4.2",
        "org.jetbrains.kotlinx:kotlinx-coroutines-core:1.8.1": "org.jetbrains.kotlinx:kotlinx-coroutines-core-jvm:1.8.1",
        "org.jetbrains.kotlinx:kotlinx-coroutines-bom:1.8.1": "platform",
    }
    for key in sorted(approved - rows.keys()):
        delegate = selectors.get(key)
        if delegate == "platform" or delegate in rows:
            rows[key] = {"metadata_only": delegate}
    if rows.keys() != approved:
        raise ValueError("incomplete binary inventory: " + str(sorted(approved - rows.keys())))
    return rows


if __name__ == "__main__":
    import os
    gradle = Path(os.environ.get("GRADLE_USER_HOME", Path.home()/".gradle"))
    rows = review(Path(sys.argv[1]), gradle/"caches/modules-2/files-2.1")
    Path(sys.argv[2]).write_text(json.dumps(rows, indent=2, sort_keys=True)+"\n")
