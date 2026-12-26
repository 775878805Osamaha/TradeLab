"""Stage the product manifest and inspect Gradle output without building an APK."""
import json
from pathlib import Path
import re
import sys


def product_manifest(source):
    # Only accept the repository's block-style manifest. Never edit the test project.
    marker = "dev_dependencies:\n"
    if source.count(marker) != 1 or source.count("\nflutter:\n") != 1:
        raise ValueError("unexpected pubspec structure")
    before, rest = source.split(marker)
    dev, sep, assets = rest.partition("\nflutter:\n")
    if (not sep or "\ndependencies:\n" not in before or
            any(line and not line.startswith("  ") for line in dev.splitlines()) or
            "  integration_test:\n    sdk: flutter\n" not in dev):
        raise ValueError("unexpected developer block")
    result = before + sep + assets
    if re.search(r"(?m)^\s*(integration_test|flutter_test|sqflite_common_ffi)\s*:", result):
        raise ValueError("test dependency outside developer block")
    return result


def inventory(report):
    if (not report.startswith("profileRuntimeClasspath ") or
            "A web-based, searchable dependency report" not in report or
            re.search(r"FAILED|unresolved|\(n\)", report, re.I)):
        raise ValueError("incomplete profile")
    modules, projects = set(), set()
    for line in report.splitlines():
        match = re.match(r"^[ |]*[+\\]--- (.+)$", line)
        if not match:
            continue
        entry = match[1].removesuffix(" (*)").removesuffix(" (c)")
        if entry.startswith("project :"):
            projects.add(entry[9:])
            continue
        requested, arrow, selected = entry.partition(" -> ")
        parts = requested.split(":")
        if arrow:
            parts = selected.split(":") if ":" in selected else parts[:2] + [selected]
        if len(parts) != 3 or not all(re.fullmatch(r"[\w.+-]+", part) for part in parts):
            raise ValueError("unexpected Gradle coordinate " + entry)
        modules.add(":".join(parts))
    if not {"sqflite_android", "flutter_secure_storage", "app_links"} <= projects or not any(
            name.startswith("io.flutter:arm64_v8a_profile:") for name in modules):
        raise ValueError("missing profile components")
    return sorted(modules), sorted(projects)


def audit(report, lock, output):
    modules, projects = inventory(report)
    components = []
    for module in modules:
        group, name, version = module.split(":")
        components.append(dict(type="library", group=group, name=name, version=version,
                               purl=f"pkg:maven/{group}/{name}@{version}"))
    output.write_text(json.dumps(dict(bomFormat="CycloneDX", specVersion="1.5",
                                      version=1, components=components), indent=2) + "\n")
    rejected = [m for m in modules if m.startswith(("androidx.test:", "androidx.test.",
                "junit:", "org.hamcrest:", "com.google.guava:guava:"))]
    if ("integration_test" in projects or rejected or
            re.search(r"(?m)^  (integration_test|flutter_test|sqflite_common_ffi):", lock)):
        raise ValueError(f"test dependency or unreviewed Guava in product profile {rejected}")
    print(f"Product profile: {len(modules)} Maven coordinates, {len(projects)} projects")


if __name__ == "__main__":
    if sys.argv[1:] == ["stage"]:
        print(product_manifest(sys.stdin.read()), end="")
    elif len(sys.argv) == 3 and sys.argv[1] == "audit":
        folder = Path(sys.argv[2])
        audit((folder / "profile.txt").read_text(), (folder / "pubspec.lock").read_text(),
              folder / "profile.cdx.json")
    else:
        raise SystemExit("expected stage or audit DIRECTORY")
