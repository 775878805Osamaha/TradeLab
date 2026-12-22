"""Guarded product profile staging only. Never sign, assemble, or edit the shared plugin."""
import json
import os
from pathlib import Path
import sys

from ep39_lock import LOCKS, EVIDENCE, check_lock, digest, expected
from ep39_binaries import inspect

CHANGES = {
    "com.google.crypto.tink:tink-android:1.9.0": ("1.24.0", "86ff5d879d4ac5e827ae3974c90fce1a25e7c2698538af833ed824efbfe4c06e"),
    "com.google.code.gson:gson:2.10.1": ("2.13.2", "dd0ce1b55a3ed2080cb70f9c655850cda86c206862310009dcb5e5c95265a5e0"),
    "com.google.errorprone:error_prone_annotations:2.18.0": ("2.41.0", "a56e782b5b50811ac204073a355a21d915a2107fce13ec711331ad036f660fcc"),
}


def candidate(name):
    return name.rsplit(":", 1)[0] + ":" + CHANGES[name][0] if name in CHANGES else name


def stage(app):
    guarded = app.parent.parent / "guarded-storage/android"
    if not (guarded / "build.gradle").is_file() or guarded.resolve() != guarded:
        raise ValueError("missing staged plugin")
    with (app.parent / "settings.gradle.kts").open("a") as settings:
        settings.write('\nproject(":flutter_secure_storage").projectDir = file("../guarded-storage/android")\n')
    source = LOCKS / "gradle.lockfile"
    check_lock(source)
    lines = source.read_text()
    for key in CHANGES:
        if lines.count(key + "=") != 1:
            raise ValueError(key)
        lines = lines.replace(key + "=", candidate(key) + "=")
    with (app / "gradle.lockfile").open("x") as f:
        f.write(lines)
    with (app / "build.gradle.kts").open("a") as f:
        f.write('\ndependencies { constraints { add("implementation", "com.google.crypto.tink:tink-android:1.24.0") } }\n')
        f.write('\ncheck(project(":flutter_secure_storage").projectDir.canonicalFile == rootProject.file("../guarded-storage/android").canonicalFile)\n')
        for name in ("profile.gradle.kts", "binaries.gradle.kts"):
            f.write((LOCKS / name).read_text() + "\n")


def verify(app):
    if sorted((app/"ep39-resolved.txt").read_text().splitlines()) != sorted(map(candidate, expected())):
        raise ValueError("unexpected graph delta")
    base = EVIDENCE / "5d10ac38-binaries.json"
    if digest(base) != "8b69fcfec7e961092db5fed98fef95e3c873e0797b728e722d52389c2c8ae2ef":
        raise ValueError("binary baseline drift")
    pins = {candidate(k): CHANGES[k][1] if k in CHANGES else v["sha256"]
            for k, v in json.loads(base.read_text()).items() if "sha256" in v}
    cache = Path(os.environ.get("GRADLE_USER_HOME", Path.home()/".gradle"))/"caches/modules-2/files-2.1"
    seen, changed = {}, {}
    for line in (app/"ep39-files.tsv").read_text().splitlines():
        key, path = line.split("\t")
        file = Path(path).resolve(strict=True)
        if key not in pins or not file.is_relative_to(cache.resolve().joinpath(*key.split(":"))):
            raise ValueError("unexpected input")
        if seen.setdefault(key, file) != file or digest(file) != pins[key]:
            raise ValueError(key)
        if key in map(candidate, CHANGES):
            notices, info = inspect(file)
            changed[key] = dict(sha256=pins[key], notices=notices, **info)
    if seen.keys() != pins.keys() or len(changed) != 3:
        raise ValueError("incomplete files")
    print(json.dumps(dict(scope="quarantined resolution only", files=len(seen), changed=changed,
                          graph_sha256=digest(app/"ep39-resolved.txt")), sort_keys=True, indent=2))


if __name__ == "__main__":
    app = Path(os.environ["RUNNER_TEMP"]).resolve()/"ep39-candidate/android/app"
    if Path.cwd() != app.parent or app.resolve() != app:
        raise ValueError("isolated staging required")
    {"stage": stage, "verify": verify}[sys.argv[1]](app)
