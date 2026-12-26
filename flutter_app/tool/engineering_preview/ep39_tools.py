"""Bind the generated wrapper before first execution. Disposable staging tree only."""
import hashlib
import json
from pathlib import Path
import sys

PINS = Path(__file__).resolve().parents[3]/"docs/engineering/evidence/e357e929-tools.json"
GRADLE = "a3c4ba4aca8f0075688b9c5b18939fd28e8cb4357c227da5c1d9f38343791439"


def pin(root):
    expected = json.loads(PINS.read_text())
    wrapper = root / "gradle/wrapper"
    props = wrapper / "gradle-wrapper.properties"
    for file in (wrapper/"gradle-wrapper.jar", props, root/"settings.gradle.kts"):
        if file.is_symlink() or hashlib.sha256(file.read_bytes()).hexdigest() != expected[file.name]:
            raise ValueError("generated wrapper drift: " + file.name)
    if "distributionSha256Sum" in props.read_text():
        raise ValueError("unexpected checksum setting")
    with props.open("a") as f:
        f.write("\ndistributionSha256Sum="+GRADLE+"\n")


if __name__ == "__main__":
    pin(Path(sys.argv[1]))
